// Manual, super-admin-only Messenger test. Never sends to customer accounts.
const PAGE_ID = "1325251320681332";
const TEST_ANCHOR = "2026-12-18T08:46:42.774957Z";
const TEST_MESSAGE = "Quizard AI Agent final webhook test — 2026-12-18";
const TEST_REPLY = "أهلاً دكتور! هذه رسالة اختبار من Quizard AI Agent. تم ربط نظام الماسنجر بنجاح. (رد تجريبي فقط)";
const GRAPH = "https://graph.facebook.com/v26.0";
const ALLOWED_ORIGINS = new Set(["https://quizardiq.com", "https://www.quizardiq.com"]);
Deno.serve(async (req:Request) => {
  const origin=req.headers.get("origin");
  const cors:Record<string,string>={"Content-Type":"application/json; charset=utf-8","Cache-Control":"no-store","Vary":"Origin"};
  if(origin && ALLOWED_ORIGINS.has(origin)){cors["Access-Control-Allow-Origin"]=origin;cors["Access-Control-Allow-Headers"]="authorization, apikey, x-client-info, content-type, x-supabase-client-platform, x-supabase-client-version, x-supabase-client-runtime, x-supabase-client-runtime-version";cors["Access-Control-Allow-Methods"]="POST, OPTIONS";}
  const respond=(status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers:cors});
  if(origin&&!ALLOWED_ORIGINS.has(origin))return respond(403,{ok:false,code:"ORIGIN_DENIED"});
  if(req.method==="OPTIONS")return new Response(null,{status:204,headers:cors});
  if(req.method!=="POST")return respond(405,{ok:false,code:"METHOD_NOT_ALLOWED"});
  const base=Deno.env.get("SUPABASE_URL"), anon=Deno.env.get("SUPABASE_ANON_KEY"), service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const auth=req.headers.get("Authorization");
  if(!base||!anon||!service)return respond(503,{ok:false,code:"SERVER_NOT_CONFIGURED"});
  if(!auth?.startsWith("Bearer "))return respond(401,{ok:false,code:"LOGIN_REQUIRED"});
  const userHeaders={apikey:anon,Authorization:auth,"Content-Type":"application/json"};
  const dbHeaders={apikey:service,Authorization:"Bearer "+service};
  try {
    const identity=await fetch(base+"/auth/v1/user",{headers:userHeaders,signal:AbortSignal.timeout(8000)});
    if(!identity.ok)return respond(401,{ok:false,code:"LOGIN_REQUIRED"});
    const check=await fetch(base+"/rest/v1/rpc/qz_is_super_admin",{method:"POST",headers:userHeaders,body:"{}",signal:AbortSignal.timeout(8000)});
    if(!check.ok||await check.json()!==true)return respond(403,{ok:false,code:"SUPER_ADMIN_REQUIRED"});
    const raw=await req.text(); if(raw.length>1024)return respond(400,{ok:false,code:"INVALID_ACTION"});
    let input;try{input=JSON.parse(raw);}catch{return respond(400,{ok:false,code:"INVALID_ACTION"});}
    if(!["status","send"].includes(input?.action)||Object.keys(input).some(k=>k!=="action"))return respond(400,{ok:false,code:"INVALID_ACTION"});
    const token=Deno.env.get("QZ_META_PAGE_ACCESS_TOKEN")?.trim();
    if(!token)return respond(200,{ok:false,code:"TOKEN_NOT_CONFIGURED"});
    const metaHeaders={Authorization:"Bearer "+token};
    // Meta's token debugger validates the app, page, validity and send scope.
    const appSecret=Deno.env.get("QZ_META_APP_SECRET")?.trim();
    if(!appSecret)return respond(200,{ok:false,code:"SERVER_NOT_CONFIGURED"});
    const appId="1415501157117352";
    const debugUrl=new URL(GRAPH+"/debug_token");
    debugUrl.searchParams.set("input_token",token);
    debugUrl.searchParams.set("access_token",appId+"|"+appSecret);
    const debug=await fetch(debugUrl,{signal:AbortSignal.timeout(10000)});
    const envelope=await debug.json().catch(()=>({}));const d=envelope?.data;
    const valid=d?.is_valid===true, appMatch=String(d?.app_id)===appId, pageMatch=String(d?.profile_id)===PAGE_ID, typePage=d?.type==="PAGE", hasMessaging=Array.isArray(d?.scopes)&&d.scopes.includes("pages_messaging");
    const granular=Array.isArray(d?.granular_scopes)?d.granular_scopes.find((x:any)=>x?.scope==="pages_messaging"):null;
    const scopePageMatch=!granular||!Array.isArray(granular.target_ids)||granular.target_ids.map(String).includes(PAGE_ID);
    console.info(JSON.stringify({event:"QZ_META_DEBUG_RESULT",http:debug.status,valid,appMatch,pageMatch,typePage,hasMessaging,scopePageMatch,metaCode:typeof (envelope?.error?.code??d?.error?.code)==="number"?(envelope?.error?.code??d?.error?.code):null}));
    if(!debug.ok||!valid||!appMatch)return respond(200,{ok:false,code:"TOKEN_INVALID"});
    if(!pageMatch||!typePage)return respond(200,{ok:false,code:"WRONG_PAGE"});
    if(!hasMessaging||!scopePageMatch)return respond(200,{ok:false,code:"TOKEN_INVALID"});
    const url=new URL(base+"/rest/v1/qz_agent_messenger_inbox");
    url.searchParams.set("select","sender_id");
    url.searchParams.set("page_id","eq."+PAGE_ID);url.searchParams.set("received_at","eq."+TEST_ANCHOR);url.searchParams.set("message_text","eq."+TEST_MESSAGE);url.searchParams.set("limit","2");
    const anchor=await fetch(url,{headers:dbHeaders,signal:AbortSignal.timeout(8000)});
    if(!anchor.ok)return respond(503,{ok:false,code:"INBOX_UNAVAILABLE"});
    const test=await anchor.json();
    if(!Array.isArray(test)||test.length!==1||typeof test[0].sender_id!=="string"||!/^\d+$/.test(test[0].sender_id))return respond(200,{ok:false,code:"TEST_ACCOUNT_NOT_FOUND"});
    const psid=test[0].sender_id;
    const recent=new URL(base+"/rest/v1/qz_agent_messenger_inbox");recent.searchParams.set("select","message_at");recent.searchParams.set("page_id","eq."+PAGE_ID);recent.searchParams.set("sender_id","eq."+psid);recent.searchParams.set("order","message_at.desc");recent.searchParams.set("limit","1");
    const mr=await fetch(recent,{headers:dbHeaders,signal:AbortSignal.timeout(8000)});
    if(!mr.ok)return respond(503,{ok:false,code:"INBOX_UNAVAILABLE"});
    const events=await mr.json(), t=Date.parse(events?.[0]?.message_at||"");
    const windowOpen=Number.isFinite(t)&&Date.now()-t>=0&&Date.now()-t<24*3600*1000;
    if(input.action==="status")return respond(200,{ok:true,code:windowOpen?"READY":"WINDOW_CLOSED",testWindowOpen:windowOpen});
    if(!windowOpen)return respond(200,{ok:false,code:"WINDOW_CLOSED"});
    const sent=await fetch(GRAPH+"/"+PAGE_ID+"/messages",{method:"POST",headers:{...metaHeaders,"Content-Type":"application/json"},body:JSON.stringify({recipient:{id:psid},messaging_type:"RESPONSE",message:{text:TEST_REPLY}}),signal:AbortSignal.timeout(15000)});
    const result=await sent.json().catch(()=>({}));
    if(!sent.ok||!result?.message_id)return respond(200,{ok:false,code:"META_SEND_FAILED",metaCode:typeof result?.error?.code==="number"?result.error.code:null});
    return respond(200,{ok:true,code:"SENT"});
  }catch{return respond(503,{ok:false,code:"SERVICE_UNAVAILABLE"});}
});