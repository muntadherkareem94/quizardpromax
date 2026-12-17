// Receive-only, isolated Quizard Messenger webhook. No Send API calls.
const enc = new TextEncoder();
const reply = (s: string, status = 200) => new Response(s, {status, headers:{"Content-Type":"text/plain; charset=utf-8","Cache-Control":"no-store"}});
function equal(a: string, b: string) { const x=enc.encode(a), y=enc.encode(b); if(x.length!==y.length) return false; let v=0; for(let i=0;i<x.length;i++) v|=x[i]^y[i]; return v===0; }
Deno.serve(async (req: Request) => {
  const token=Deno.env.get("QZ_META_VERIFY_TOKEN"), secret=Deno.env.get("QZ_META_APP_SECRET"), page=Deno.env.get("QZ_META_PAGE_ID");
  if(!token || !secret || !page) return reply("Not configured",503);
  const url=new URL(req.url);
  if(req.method==="GET"){
    const provided=url.searchParams.get("hub.verify_token")||"";
    const challenge=url.searchParams.get("hub.challenge");
    return url.searchParams.get("hub.mode")==="subscribe" && challenge!==null && equal(provided,token) ? reply(challenge) : reply("Forbidden",403);
  }
  if(req.method!=="POST") return reply("Method not allowed",405);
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
      if(String(ev?.recipient?.id)!==page || ev?.message?.is_echo || !ev?.message?.mid || !ev?.sender?.id || typeof ev?.message?.text!=="string" || !ev.message.text.trim()) continue;
      const t=Number(ev.timestamp);
      if(!Number.isFinite(t)||t<0||t>8640000000000000) continue;
      const row={page_id:page,message_id:String(ev.message.mid),sender_id:String(ev.sender.id),message_text:Array.from(ev.message.text).slice(0,10000).join(""),message_at:new Date(t).toISOString()};
      rows.set(row.message_id,row);
    }
  }
  if(!rows.size) return reply("EVENT_RECEIVED");
  const base=Deno.env.get("SUPABASE_URL"), role=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!base||!role) return reply("Storage not configured",503);
  try{
    const r=await fetch(base+"/rest/v1/qz_agent_messenger_inbox?on_conflict=page_id,message_id",{method:"POST",headers:{apikey:role,Authorization:"Bearer "+role,"Content-Type":"application/json",Prefer:"resolution=ignore-duplicates,return=minimal"},body:JSON.stringify([...rows.values()])});
    if(!r.ok){console.error("Quizard inbox write failed",r.status);return reply("Retry",503);}
    return reply("EVENT_RECEIVED");
  }catch{ return reply("Retry",503); }
});