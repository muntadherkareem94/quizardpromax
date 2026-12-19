// Server-scheduled recovery. Callers cannot choose the page, sender, text, or message ID.
import {pilotRpc} from "./pilot.js";
import {processLive} from "./live.js";

const graph="https://graph.facebook.com/v26.0";
async function get(path,token){
  const res=await fetch(graph+"/"+path,{headers:{Authorization:"Bearer "+token},signal:AbortSignal.timeout(7000)});
  const data=await res.json();
  if(!res.ok||!Array.isArray(data?.data)){
    console.warn("QZ_SYNC_GRAPH",res.status,Number(data?.error?.code)||0);
    throw Error("graph");
  }
  return data.data;
}
async function messages(thread,token){
  const fields="id,from,to,message,created_time";
  return get(encodeURIComponent(thread)+"/messages?fields="+fields+"&limit=12",token);
}
export function candidate(rows,job,now=Date.now()){
  const ordered=[...rows].sort((a,b)=>Date.parse(b.created_time)-Date.parse(a.created_time));
  const m=ordered[0];
  if(!m)return {code:"IDLE"};
  if(m.from?.id===job.page)return {code:"ANSWERED"};
  const time=Date.parse(m.created_time);
  if(!Number.isFinite(time)||!Number.isFinite(Date.parse(job.since))||time<Date.parse(job.since)||
      now-time>=600000||time>now)return {code:"STALE"};
  if(job.last_send&&time<=Date.parse(job.last_send))return {code:"ANSWERED"};
  // Give the signed webhook time to finish. Never choose between conflicting timestamps.
  if(now-time<30000)return {code:"FRESH"};
  if(ordered[1]&&time===Date.parse(ordered[1].created_time))return {code:"INELIGIBLE"};
  const rowsToSave=[];
  for(const record of ordered){
    const t=Date.parse(record.created_time);
    if(!Number.isFinite(t)||t<Date.parse(job.since)||now-t>=600000||(job.last_send&&t<=Date.parse(job.last_send)))break;
    if(record.from?.id!==job.sender||!record.to?.data?.some(x=>x.id===job.page)||
       typeof record.id!=="string"||record.id.length>500||!record.id||
       typeof record.message!=="string"||!record.message.trim())break;
    rowsToSave.push({page_id:job.page,message_id:record.id,sender_id:job.sender,
      message_text:Array.from(record.message).slice(0,10000).join(""),message_at:new Date(t).toISOString()});
  }
  return rowsToSave.length?{code:"CANDIDATE",mid:m.id,rows:rowsToSave.reverse()}:{code:"INELIGIBLE"};
}
export function target(thread,job,now=Date.now()){
 const members=thread.participants?.data;
 const t=Date.parse(thread.updated_time);
 if(!thread.id||!Array.isArray(members)||members.length!==2||!members.some(p=>p.id===job.page)||
    !Number.isFinite(t)||!Number.isFinite(Date.parse(job.since))||t<Date.parse(job.since)||now-t>=600000||t>now)return null;
 const sender=members.find(p=>p.id!==job.page)?.id;
 return /^\d{1,40}$/.test(sender)?{...job,sender}:null;
}
async function recover(thread,job,token,base,role,rpc){
 const action=candidate(await messages(thread,token),job);
 if(action.code!=="CANDIDATE")return action.code;
 const headers={apikey:role,Authorization:"Bearer "+role,"Content-Type":"application/json"};
 const inbox=await fetch(base+"/rest/v1/qz_agent_messenger_inbox?on_conflict=page_id,message_id",{
   method:"POST",headers:{...headers,Prefer:"resolution=ignore-duplicates,return=minimal"},
   body:JSON.stringify(action.rows),signal:AbortSignal.timeout(6000)
 });
 if(!inbox.ok)return "INBOX_FAILED";
 return processLive(rpc,job.page,action.mid,async()=>{
   const fresh=candidate(await messages(thread,token),job);
   return fresh.code==="CANDIDATE"&&fresh.mid===action.mid;
 });
}
export async function reconcile(job,base,role,rpc){
 const token=Deno.env.get("QZ_META_PAGE_ACCESS_TOKEN")?.trim();
 if(!token)return "PAGE_NOT_VERIFIED";
 const threads=await get(job.page+"/conversations?platform=messenger&fields=id,updated_time,participants&limit=30",token);
 const active=threads.map(thread=>({id:thread.id,job:target(thread,job)})).filter(t=>t.job);
 const status=[];
 for(let i=0;i<active.length;i+=4){
   status.push(...await Promise.all(active.slice(i,i+4).map(t=>recover(t.id,t.job,token,base,role,rpc).catch(()=>"ERROR"))));
 }
 const error=status.find(s=>!["CLOSED","SENT","IDLE","ANSWERED","FRESH","STALE","INELIGIBLE","NO_RESERVATION"].includes(s));
 return error??(status.includes("SENT")?"SENT":status[0]??"IDLE");
}

export async function handleSync(req,base,role,page,waitUntil){
  if(!base||!role||!waitUntil)return new Response("Unavailable",{status:503});
  if(Number(req.headers.get("content-length")||0)>100)return new Response("Too large",{status:413});
  const body=await req.json().catch(()=>null);
  if(typeof body?.ticket!=="string"||!/^([a-f0-9]{8}-)([a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(body.ticket)){
    return new Response("Forbidden",{status:403});
  }
  const rpc=pilotRpc(base,role);
  const job=await rpc("qz_agent_accept_sync",{p_ticket:body.ticket}).catch(()=>null);
  if(!job?.run||job.page!==page||!Number.isFinite(Date.parse(job.since)))return new Response("Forbidden",{status:403});
  waitUntil((async()=>{
    let code="ERROR";
    try{code=await reconcile(job,base,role,rpc);}
    catch{console.warn("QZ_SYNC_FAILED");}
    try{await rpc("qz_agent_end_sync",{p_run:job.run,p_result:code});}
    catch{console.warn("QZ_SYNC_RECORD_FAILED");}
  })());
  return new Response("Accepted",{status:202});
}
