import {instruction,modelRequest} from "./catalog-replies.js";
const model="gemini-3.1-flash-lite";
const endpoint=account=>"https://api.cloudflare.com/client/v4/accounts/"+account+"/ai/v1/chat/completions";
const google="https://generativelanguage.googleapis.com/v1beta/models/"+model+":generateContent";

// Keys are isolated to their intended origins. Never forward a key on a redirect.
// Only a compact catalog, safe text and anonymous role labels are sent.
async function ask(token,query,viaCF,timeout){
 try{
   const account=viaCF?globalThis.Deno?.env?.get("QZ_CF_AIG_ACCOUNT")?.trim():"";
   if(viaCF&&!/^[a-f0-9]{32}$/.test(account||""))return {code:"ACCOUNT_NOT_CONFIGURED"};
   const headers=viaCF?{Authorization:"Bearer "+token,"cf-aig-gateway-id":"quizard-gemini",
    "cf-aig-collect-log":"false","cf-aig-skip-cache":"true"}:{"x-goog-api-key":token};
   const body=viaCF?{
     model:"google/"+model,messages:[{role:"system",content:instruction},{role:"user",content:query}],
     temperature:0.1,max_tokens:400,response_format:{type:"json_object"}
   }:{
     systemInstruction:{parts:[{text:instruction}]},contents:[{role:"user",parts:[{text:query}]}],
     generationConfig:{temperature:0.1,maxOutputTokens:400,candidateCount:1,responseMimeType:"application/json"}
   };
   const r=await fetch(viaCF?endpoint(account):google,{method:"POST",headers:{...headers,"Content-Type":"application/json"},
     body:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(timeout)});
   if(!r.ok)return {code:"HTTP_"+r.status};
   const j=await r.json();
   const c=viaCF?j?.choices?.[0]:j?.candidates?.[0];
   if(viaCF?c?.finish_reason!=="stop":c?.finishReason!=="STOP")return {code:"INCOMPLETE"};
   const raw=viaCF?c.message?.content:c.content?.parts?.filter(x=>!x.thought&&typeof x.text==="string").map(x=>x.text).join("");
   if(typeof raw!=="string"||raw.length>3200)return {code:"INVALID_RESPONSE"};
   const obj=JSON.parse(raw.trim().replace(/^```(?:json)?\s*/i,"").replace(/\s*```$/,""));
   const usage=viaCF?j.usage:j.usageMetadata;
   return {code:viaCF?"CF_GEMINI":"GEMINI",obj,input:usage?.prompt_tokens??usage?.promptTokenCount??0,
     output:usage?.completion_tokens??((usage?.candidatesTokenCount||0)+(usage?.thoughtsTokenCount||0))};
 }catch(e){return {code:e?.name==="TimeoutError"?"TIMEOUT":e?.name==="SyntaxError"?"FORMAT":"UNAVAILABLE"};}
}
export async function understand({catalogs,facts,history,latest,key,gateway}){
 const {query,resolve}=modelRequest(catalogs,facts,history,latest);
 if(query.length>80000)return {code:"CATALOG_TOO_LARGE"};
 let code="NO_KEY";
 for(const [token,viaCF] of [[gateway,true],[key,false]]){
   if(!token)continue;
   const start=Date.now();
   const res=await ask(token,query,viaCF,viaCF?4200:gateway?3700:6800);
   let reply=null;
   if(res.obj){
     reply=resolve(res.obj);
     // A site referral from older response schemas has no customer-provided text.
     if(!reply&&!res.obj.action&&res.obj.refs?.length===1&&res.obj.refs[0]==="SITE")reply=facts.SITE;
   }
   code=reply&&reply.length<=2000?res.code:res.obj?"UNSUPPORTED":res.code;
   console.log("QZ_INTENT",viaCF?"gateway":"direct",code,Date.now()-start,res.input||0,res.output||0);
   if(reply&&reply.length<=2000)return {reply,code,input:res.input,output:res.output};
 }
 return {code};
}
