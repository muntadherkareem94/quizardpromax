// Manual approved reply only. No automation, no arbitrary message content from client.
const PAGE_ID="1325251320681332",APP_ID="1415501157117352",GRAPH="https://graph.facebook.com/v26.0";
const ORIGINS=new Set(["https://quizardiq.com","https://www.quizardiq.com"]);
const isUuid=(v:unknown)=>typeof v==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
Deno.serve(async(req:Request)=>{
 const origin=req.headers.get("origin");const headers:Record<string,string>={"Content-Type":"application/json; charset=utf-8","Cache-Control":"no-store","Vary":"Origin"};
 if(origin&&ORIGINS.has(origin)){headers["Access-Control-Allow-Origin"]=origin;headers["Access-Control-Allow-Methods"]="POST, OPTIONS";headers["Access-Control-Allow-Headers"]="authorization, apikey, x-client-info, content-type, x-supabase-client-platform, x-supabase-client-version, x-supabase-client-runtime, x-supabase-client-runtime-version";}
 const out=(status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers});
 if(origin&&!ORIGINS.has(origin))return out(403,{ok:false,code:"ORIGIN_DENIED"});
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
 if(req.method!=="POST")return out(405,{ok:false,code:"METHOD_NOT_ALLOWED"});
 const base=Deno.env.get("SUPABASE_URL"),anon=Deno.env.get("SUPABASE_ANON_KEY"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),token=Deno.env.get("QZ_META_PAGE_ACCESS_TOKEN")?.trim(),appSecret=Deno.env.get("QZ_META_APP_SECRET")?.trim();
 const auth=req.headers.get("Authorization");
 if(!base||!anon||!service)return out(503,{ok:false,code:"SERVER_NOT_CONFIGURED"});
 if(!auth?.startsWith("Bearer "))return out(401,{ok:false,code:"LOGIN_REQUIRED"});
 const userHeaders={apikey:anon,Authorization:auth,"Content-Type":"application/json"};
 const serviceHeaders={apikey:service,Authorization:"Bearer "+service,"Content-Type":"application/json"};
 let claimAttempt=false, claimId:string|null=null;
 async function record(status:string,id:string|null,metaCode:number|null){
   if(!claimId)return false;
   try{const r=await fetch(base+"/rest/v1/rpc/qz_agent_finish_send",{method:"POST",headers:serviceHeaders,body:JSON.stringify({p_id:claimId,p_status:status,p_meta_message_id:id,p_meta_code:metaCode}),signal:AbortSignal.timeout(8000)});
    if(!r.ok)return false;const d=await r.json();return d?.code==="RECORDED"&&d?.status===status;
   }catch{return false;}
 }
 try{
   const identity=await fetch(base+"/auth/v1/user",{headers:userHeaders,signal:AbortSignal.timeout(8000)});
   if(!identity.ok)return out(401,{ok:false,code:"LOGIN_REQUIRED"});
   const actor=await identity.json();if(!isUuid(actor?.id))return out(401,{ok:false,code:"LOGIN_REQUIRED"});
   const check=await fetch(base+"/rest/v1/rpc/qz_is_super_admin",{method:"POST",headers:userHeaders,body:"{}",signal:AbortSignal.timeout(8000)});
   if(!check.ok||await check.json()!==true)return out(403,{ok:false,code:"SUPER_ADMIN_REQUIRED"});
   const raw=await req.text();if(raw.length>1024)return out(400,{ok:false,code:"INVALID_INPUT"});
   let input;try{input=JSON.parse(raw)}catch{return out(400,{ok:false,code:"INVALID_INPUT"})}
   if(!input||typeof input!=="object"||Object.keys(input).some(k=>!["sender","revision","action"].includes(k))||input.action!=="send"||typeof input.sender!=="string"||!/^\d{1,40}$/.test(input.sender)||!isUuid(input.revision))return out(400,{ok:false,code:"INVALID_INPUT"});
   if(!token||!appSecret)return out(200,{ok:false,code:"TOKEN_NOT_CONFIGURED"});
   const debugUrl=new URL(GRAPH+"/debug_token");debugUrl.searchParams.set("input_token",token);debugUrl.searchParams.set("access_token",APP_ID+"|"+appSecret);
   const debug=await fetch(debugUrl,{signal:AbortSignal.timeout(10000)});const envelope=await debug.json().catch(()=>({}));const d=envelope?.data;
   const granular=Array.isArray(d?.granular_scopes)?d.granular_scopes.find((x:any)=>x?.scope==="pages_messaging"):null;
   const scopePageMatch=!granular||!Array.isArray(granular.target_ids)||granular.target_ids.map(String).includes(PAGE_ID);
   if(!debug.ok||d?.is_valid!==true||String(d?.app_id)!==APP_ID||String(d?.profile_id)!==PAGE_ID||d?.type!=="PAGE"||!Array.isArray(d?.scopes)||!d.scopes.includes("pages_messaging")||!scopePageMatch)return out(200,{ok:false,code:"TOKEN_INVALID"});
   claimAttempt=true;
   const claimed=await fetch(base+"/rest/v1/rpc/qz_agent_claim_send",{method:"POST",headers:serviceHeaders,body:JSON.stringify({p_sender:input.sender,p_revision:input.revision,p_admin_id:actor.id}),signal:AbortSignal.timeout(10000)});
   if(!claimed.ok)return out(200,{ok:false,code:"SEND_UNCERTAIN"});
   const c=await claimed.json();
   if(c?.code!=="CLAIMED")return out(200,{ok:c?.code==="ALREADY_SENT",code:c?.code||"SEND_UNCERTAIN"});
   if(!isUuid(c.id)||typeof c.body!=="string"||!c.body.trim()||c.body.length>4000)return out(200,{ok:false,code:"SEND_UNCERTAIN"});
   claimId=c.id;
   // One provider attempt only. Never retry automatically on an ambiguous outcome.
   let sent:Response, result:any;
   try{sent=await fetch(GRAPH+"/"+PAGE_ID+"/messages",{method:"POST",headers:{Authorization:"Bearer "+token,"Content-Type":"application/json"},body:JSON.stringify({recipient:{id:input.sender},messaging_type:"RESPONSE",message:{text:c.body}}),signal:AbortSignal.timeout(15000)});result=await sent.json().catch(()=>({}));}
   catch{await record("unknown",null,null);return out(200,{ok:false,code:"SEND_UNCERTAIN"});}
   const metaCode=typeof result?.error?.code==="number"?result.error.code:null;
   if(sent.ok&&typeof result?.message_id==="string"&&result.message_id.length>0&&result.message_id.length<=500&&(!result.recipient_id||String(result.recipient_id)===input.sender)){
     if(!await record("sent",result.message_id,null))return out(200,{ok:false,code:"SEND_UNCERTAIN"});
     return out(200,{ok:true,code:"SENT"});
   }
   if(sent.status>=400&&sent.status<500&&metaCode!==null){
     if(!await record("rejected",null,metaCode))return out(200,{ok:false,code:"SEND_UNCERTAIN"});
     return out(200,{ok:false,code:"META_REJECTED",metaCode});
   }
   await record("unknown",null,metaCode);return out(200,{ok:false,code:"SEND_UNCERTAIN"});
 }catch{if(claimId)await record("unknown",null,null);return out(200,{ok:false,code:claimAttempt?"SEND_UNCERTAIN":"SERVICE_UNAVAILABLE"});}
});