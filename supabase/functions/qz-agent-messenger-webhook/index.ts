import { processBatch } from "./live.js";
import { handleSync } from "./reconcile.js";
import { processShadow } from "./pilot.js";
import { processSemantic } from "./semantic-shadow.js";
// Signed intake. Global live rules and the designated test account use separate gates.

const QZ_GRAPH="https://graph.facebook.com/v26.0", QZ_APP="1415501157117352", QZ_PAGE="1325251320681332";
const uuid=(x:unknown)=>typeof x==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
async function processAuto(base:string,role:string,messageIds:string[]){
 const headers={apikey:role,Authorization:"Bearer "+role,"Content-Type":"application/json"};
 const rpc=async(name:string,args:Record<string,unknown>)=>{
   const r=await fetch(base+"/rest/v1/rpc/"+name,{method:"POST",headers,body:JSON.stringify(args),signal:AbortSignal.timeout(8000)});
   if(!r.ok)throw Error("rpc:"+name);return await r.json();
 };
 try{
 const cfg=await fetch(base+"/rest/v1/qz_agent_auto_settings?select=mode,daily_limit&page_id=eq."+QZ_PAGE,{headers,signal:AbortSignal.timeout(5000)});
 if(!cfg.ok)return;const s=await cfg.json();if(s?.[0]?.mode==="shadow")return processShadow(base,role,QZ_PAGE,messageIds,processSemantic);
 if(s?.[0]?.mode!=="live")return;
 if(s[0].daily_limit===null)return processBatch(rpc,QZ_PAGE,messageIds);
 // Token validation happens before claiming a delivery. Never retry a provider attempt.
 const token=Deno.env.get("QZ_META_PAGE_ACCESS_TOKEN")?.trim(),secret=Deno.env.get("QZ_META_APP_SECRET")?.trim();
 if(!token||!secret)return;
 const debugUrl=new URL(QZ_GRAPH+"/debug_token");debugUrl.searchParams.set("input_token",token);debugUrl.searchParams.set("access_token",QZ_APP+"|"+secret);
 const dbg=await fetch(debugUrl,{signal:AbortSignal.timeout(8000)}),d=(await dbg.json().catch(()=>({})))?.data;
 const granular=Array.isArray(d?.granular_scopes)?d.granular_scopes.find((x:any)=>x?.scope==="pages_messaging"):null;
 const scopePageMatch=!granular||!Array.isArray(granular.target_ids)||granular.target_ids.map(String).includes(QZ_PAGE);
 if(!dbg.ok||d?.is_valid!==true||String(d?.app_id)!==QZ_APP||String(d?.profile_id)!==QZ_PAGE||d?.type!=="PAGE"||!Array.isArray(d?.scopes)||!d.scopes.includes("pages_messaging")||!scopePageMatch)return;
 for(const mid of messageIds.slice(0,5)){
   let claimed:any;try{claimed=await rpc("qz_agent_auto_claim",{p_message_id:mid});}catch{break;}
   if(claimed?.code!=="CLAIMED")continue;
   if(!uuid(claimed.id)||typeof claimed.sender!=="string"||!/^\d{1,40}$/.test(claimed.sender)||typeof claimed.body!=="string"||!claimed.body.trim()||claimed.body.length>2000)break;
   const finish=async(status:string,id:string|null=null,code:number|null=null)=>{
     try{const x=await rpc("qz_agent_finish_send",{p_id:claimed.id,p_status:status,p_meta_message_id:id,p_meta_code:code});return x?.code==="RECORDED"&&x?.status===status;}catch{return false;}
   };
   let allow=false;try{allow=await rpc("qz_agent_auto_preflight",{p_id:claimed.id})===true;}catch{}
   if(!allow){if(!await finish("rejected"))break;continue;}
   let sent:Response,result:any;
   try{sent=await fetch(QZ_GRAPH+"/"+QZ_PAGE+"/messages",{method:"POST",headers:{Authorization:"Bearer "+token,"Content-Type":"application/json"},body:JSON.stringify({recipient:{id:claimed.sender},messaging_type:"RESPONSE",message:{text:claimed.body}}),signal:AbortSignal.timeout(15000)});result=await sent.json().catch(()=>({}));}
   catch{await finish("unknown");break;}
   const metaCode=typeof result?.error?.code==="number"?result.error.code:null;
   if(sent.ok&&typeof result?.message_id==="string"&&result.message_id.length>0&&result.message_id.length<=500&&(!result.recipient_id||String(result.recipient_id)===claimed.sender)){
     if(!await finish("sent",result.message_id))break;
   }else if(sent.status>=400&&sent.status<500&&metaCode!==null){
     if(!await finish("rejected",null,metaCode))break;
   }else{await finish("unknown",null,metaCode);break;}
 }
 }catch{console.warn("Quizard auto pilot background paused");}
}

const enc = new TextEncoder();
const reply = (s: string, status = 200) => new Response(s, {status, headers:{"Content-Type":"text/plain; charset=utf-8","Cache-Control":"no-store"}});
function equal(a: string, b: string) { const x=enc.encode(a), y=enc.encode(b); if(x.length!==y.length) return false; let v=0; for(let i=0;i<x.length;i++) v|=x[i]^y[i]; return v===0; }
Deno.serve(async (req: Request) => {
  const token=Deno.env.get("QZ_META_VERIFY_TOKEN"), secret=Deno.env.get("QZ_META_APP_SECRET"), page="1325251320681332";
  if(!token || !secret) return reply("Not configured",503);
  const url=new URL(req.url);
  if(req.method==="GET"){
    const provided=url.searchParams.get("hub.verify_token")||"";
    const challenge=url.searchParams.get("hub.challenge");
    return url.searchParams.get("hub.mode")==="subscribe" && challenge!==null && equal(provided,token) ? reply(challenge) : reply("Forbidden",403);
  }
  if(req.method!=="POST") return reply("Method not allowed",405);
  if(url.pathname.endsWith("/reconcile")){
    const runtime=(globalThis as any).EdgeRuntime;
    return handleSync(req,Deno.env.get("SUPABASE_URL"),Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),page,
      runtime?.waitUntil?.bind(runtime));
  }
  const sig=req.headers.get("x-hub-signature-256")||"";
  if(!/^sha256=[a-f0-9]{64}$/i.test(sig)) return reply("Forbidden",403);
  const length=Number(req.headers.get("content-length")||0);
  if(length>1048576) return reply("Too large",413);
  const raw=await req.arrayBuffer();
  if(raw.byteLength>1048576) return reply("Too large",413);
  const key=await crypto.subtle.importKey("raw",enc.encode(secret),{name:"HMAC",hash:"SHA-256"},false,["verify"]);
  const bytes=new Uint8Array(sig.slice(7).match(/.{2}/g)!.map(x=>parseInt(x,16)));
  if(!await crypto.subtle.verify("HMAC",key,bytes,raw)) return reply("Forbidden",403);
  let body: any; try{body=JSON.parse(new TextDecoder().decode(raw));}catch{return reply("Invalid JSON",400);}
  if(body?.object!=="page" || !Array.isArray(body.entry)) return reply("EVENT_RECEIVED");
  const rows=new Map<string,any>();
  for(const entry of body.entry){
    if(String(entry?.id)!==page || !Array.isArray(entry.messaging)) continue;
    for(const ev of entry.messaging){
      if(String(ev?.recipient?.id)!==page || ev?.message?.is_echo || !ev?.message?.mid || !ev?.sender?.id || String(ev.sender.id)===page) continue;
      const text=typeof ev.message.text==="string"&&ev.message.text.trim()?ev.message.text:
        Array.isArray(ev.message.attachments)&&ev.message.attachments.length?"[attachment]":null;
      if(!text)continue;
      const t=Number(ev.timestamp);
      if(!Number.isFinite(t)||t<0||t>8640000000000000) continue;
      const row={page_id:page,message_id:String(ev.message.mid),sender_id:String(ev.sender.id),message_text:Array.from(text).slice(0,10000).join(""),message_at:new Date(t).toISOString()};
      rows.set(row.message_id,row);
    }
  }
  if(!rows.size) return reply("EVENT_RECEIVED");
  const base=Deno.env.get("SUPABASE_URL"), role=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!base||!role) return reply("Storage not configured",503);
  try{
    const r=await fetch(base+"/rest/v1/qz_agent_messenger_inbox?on_conflict=page_id,message_id&select=message_id",{method:"POST",headers:{apikey:role,Authorization:"Bearer "+role,"Content-Type":"application/json",Prefer:"resolution=ignore-duplicates,return=representation"},body:JSON.stringify([...rows.values()])});
    if(!r.ok){console.error("Quizard inbox write failed",r.status);return reply("Retry",503);}
    // Only IDs newly inserted by the signed webhook can be considered. Duplicate delivery has no send side effect.
    const inserted=await r.json().catch(()=>[]);
    const mids=Array.isArray(inserted)?inserted.map((x:any)=>x?.message_id).filter((x:any)=>typeof x==="string"):[];
    if(mids.length){
      try{const runtime=(globalThis as any).EdgeRuntime;if(runtime&&typeof runtime.waitUntil==="function")runtime.waitUntil(processAuto(base,role,mids));}catch{console.warn("Quizard auto pilot not scheduled");}
    }
    return reply("EVENT_RECEIVED");
  }catch{ return reply("Retry",503); }
});
