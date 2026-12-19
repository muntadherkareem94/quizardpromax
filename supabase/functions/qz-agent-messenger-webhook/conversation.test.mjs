// Run with node --test on Node 24+. All network access is replaced with local doubles.
import test from "node:test";
import assert from "node:assert/strict";
import {createHmac} from "node:crypto";
import {canonicalQuery,buildFacts,propose,renderDraft,recentTurns,processSemantic} from "./semantic-shadow.js";
import {processShadow,deliverPilot} from "./pilot.js";
const cat={speciality:"Clinical Pharmacy",books:[],rates:[
  {plan_slug:"premium",months:3,amount_iqd:25000},
  {plan_slug:"premium",months:6,amount_iqd:45000},
  {plan_slug:"premium",months:12,amount_iqd:85000},
  {plan_slug:"platinum",months:6,amount_iqd:75000}
]};
const facts=buildFacts([cat]);
const six=Object.keys(facts).find(k=>facts[k].includes("45,000"));
const page="1325251320681332",app="1415501157117352",base="https://test.invalid";
const past=n=>new Date(Date.now()-n).toISOString();
const response=(obj,status=200)=>Response.json(obj,{status});
const generated=obj=>response({candidates:[{finishReason:"STOP",content:{parts:[{text:JSON.stringify(obj)}]}}]});
function mock(t,fetcher){
 const saved={fetch:globalThis.fetch,Deno:globalThis.Deno,EdgeRuntime:globalThis.EdgeRuntime};
 globalThis.Deno={env:{get:()=> "test-only"}};
 globalThis.fetch=fetcher;
 t.after(()=>Object.assign(globalThis,saved));
}

test("catalog fallback normalizes variants and leaves ambiguous specialties alone",()=>{
 for(const term of ["البريميم","بريميوم","بريميووم","preimum","premium"]){
  for(const s of ["صيدلة","الصيدلة السريرية","صيدله سريريه"]){
   assert.equal(canonicalQuery("شكد سعر "+term+" "+s,[cat]),"شكد سعر premium Clinical Pharmacy");
  }
 }
 assert.equal(canonicalQuery("شكد سعر البريميم صيدلة",[cat,{speciality:"Hospital Pharmacy"}]),"شكد سعر premium صيدلة");
 assert.equal(canonicalQuery("price platinum Radiology",[cat]),"price platinum radiology");
});
test("no conflicting prices, unsourced numbers, invented facts or external links",()=>{
 const conflicting=buildFacts([{...cat,rates:cat.rates.concat({...cat.rates[1],amount_iqd:100})}]);
 assert.ok(!Object.values(conflicting).some(x=>x.startsWith("Clinical Pharmacy، Premium، 6 أشهر")));
 for(const x of ["بـ٣٣ ألف","بـ100","[[F999]]","[[SITE]][[SITE]]","https://bad.invalid"])assert.equal(renderDraft(x,facts),null);
 assert.match(renderDraft("[["+six+"]]",facts).reply,/45,000/);
});
test("context contains only recent, non-sensitive turns and confirmed auto replies",()=>{
 const m=(message_text,n)=>({message_text,message_at:past(n)});
 const o=(status,source="auto")=>({body:"الجواب",status,source,finished_at:past(1000)});
 const turns=recentTurns([m("مرحبا",4000),m("07700000000",3000),m("old",1900000),m("future",-5000)],
    [o("pending"),o("sent","manual"),o("unknown"),o("sent")],past(0));
 assert.deepEqual(turns,[{role:"user",text:"مرحبا"},{role:"assistant",text:"الجواب"}]);
});
test("model text cannot inject a price or a reference",async t=>{
 let answer={intro:"بـ ١٠٠ دينار",refs:[six]};
 mock(t,async()=>generated(answer));
 const run=()=>propose("test",facts,[],"كم السعر");
 const result=await run();
 assert.equal(result.reply,facts[six]);
 answer={intro:"جرب",refs:["F9999"]};
 assert.equal((await run()).code,"BAD_REFS");
 answer={intro:"[[SITE]]",refs:[]};
 assert.equal((await run()).code,"NO_VALID_TEXT");
});
test("unrecognized follow-up reaches model with both roles and renders only a selected rate",async t=>{
 let sentToModel,write,attempts=0;
 mock(t,async(url,args)=>{
   const u=new URL(url),p=u.pathname.split("/").pop();
   if(u.hostname==="generativelanguage.googleapis.com"){
    sentToModel=JSON.parse(JSON.parse(args.body).contents[0].parts[0].text);
    return generated({intro:"أكيد، هذا سعرها",refs:[six]});
   }
   if(p==="qz_agent_auto_settings")return response([{mode:"shadow"}]);
   if(p==="qz_agent_auto_decisions"){
    if(args.method==="PATCH"){
      assert.equal(u.searchParams.get("outbox_id"),"is.null");
      assert.equal(u.searchParams.get("sender_id"),"eq.123");
      write=JSON.parse(args.body);
      return response([{rule_key:write.rule_key}]);
    }
    return response([{sender_id:"123",reason:"context_unresolved",rule_key:null,reply:null}]);
   }
   if(p==="qz_agent_sales_leads")return response([{is_test:true}]);
   if(p==="qz_agent_messenger_inbox")return response(u.searchParams.has("message_id")
     ?[{message_text:"زين ونص سنة؟",message_at:past(1000)}]
     :[{message_text:"شكد سعر البريميم صيدلة",message_at:past(9000)}]);
   if(p==="qz_agent_messenger_outbox")return response([{body:"Premium للصيدلة السريرية",status:"sent",source:"auto",finished_at:past(7000)}]);
   if(p==="qz_subscription_specialties")return response([{speciality:cat.speciality}]);
   if(p==="qz_agent_knowledge")return response([]);
   if(p==="qz_agent_conversation_catalog")return response(cat);
   if(p==="qz_agent_pilot_reserve_model"){attempts++;return response(1);}
   throw Error("Unexpected RPC: "+p);
 });
 const r=await processSemantic(base,"test",page,["mid"],true);
 assert.equal(r.ready,true);
 assert.equal(attempts,1);
 assert.equal(sentToModel.latest,"زين ونص سنة؟");
 assert.deepEqual(sentToModel.history.map(x=>x.role),["user","assistant"]);
 assert.match(write.reply,/45,000/);
 assert.doesNotMatch(write.reply,/75,000/);
});
test("model outage and malformed output are distinguishable",async t=>{
 let run=()=>response({error:"busy"},429);
 mock(t,async()=>run());
 const ask=()=>propose("test",facts,[],"سؤال");
 assert.equal((await ask()).code,"PROVIDER_429");
 run=()=>{throw new Error("offline")};
 assert.equal((await ask()).code,"PROVIDER_UNAVAILABLE");
 run=()=>response({candidates:[{finishReason:"MAX_TOKENS"}]});
 assert.equal((await ask()).code,"INCOMPLETE");
});
test("closed gate, anchor replay and unsaved proposal never reach Meta",async t=>{
 let requests=0;
 mock(t,async(url,args)=>{
  requests++;
  assert.equal(new URL(url).pathname,"/rest/v1/rpc/qz_agent_pilot_gate");
  const {p_mid}=JSON.parse(args.body);
  return response(p_mid==="other"?{code:"CLOSED"}:{code:"OPEN",anchor:p_mid==="anchor"});
 });
 const observed=[];
 await processShadow(base,"test",page,["other","anchor","no-draft"],async(_b,_r,_p,ids,open)=>{
  observed.push(open);return {ready:ids[0]!=="no-draft"};
 });
 assert.deepEqual(observed,[false,false,true]);
 assert.equal(requests,3);
});
test("only server-selected recipient, one send, and no retry of uncertain result",async t=>{
 let posts=0,reserved=false,finish;
 mock(t,async(url,args)=>{
  if(new URL(url).pathname.endsWith("/debug_token")){
    return response({data:{is_valid:true,app_id:app,profile_id:page,type:"PAGE",scopes:["pages_messaging"]}});
  }
  posts++;
  assert.equal(JSON.parse(args.body).recipient.id,"123");
  throw Error("timeout after send");
 });
 const rpc=async(name,args)=>{
  if(name==="qz_agent_finish_send"){finish=args.p_status;return {code:"RECORDED",status:finish};}
  if(args.p_action==="reserve"){
    if(reserved)return {code:"CLOSED"};
    reserved=true;return {code:"RESERVED",id:"reservation"};
  }
  if(args.p_action==="preflight")return {code:"READY",sender:"123",body:"test"};
  throw Error("Unexpected RPC");
 };
 assert.equal(await deliverPilot(rpc,page,"mid"),"unknown");
 assert.equal(await deliverPilot(rpc,page,"mid"),"NO_RESERVATION");
 assert.equal(finish,"unknown");
 assert.equal(posts,1);
});
test("unsigned requests, wrong signatures, echoes and duplicates cannot schedule a reply",async t=>{
 let handler,writes=0,jobs=0;
 mock(t,async()=>{writes++;return response([])});
 globalThis.Deno.serve=fn=>{handler=fn;};
 globalThis.EdgeRuntime={waitUntil:()=>{jobs++;}};
 await import("./index.ts");
 const call=(is_echo,secret)=>{
   const body=JSON.stringify({object:"page",entry:[{id:page,messaging:[
     {recipient:{id:page},sender:{id:"123"},timestamp:Date.now(),message:{mid:"dup",text:"test",is_echo}}
   ]}]});
   const headers=secret?{"x-hub-signature-256":"sha256="+createHmac("sha256",secret).update(body).digest("hex")}:{};
   return handler(new Request(base,{method:"POST",body,headers}));
 };
 assert.equal((await call(false,null)).status,403);
 assert.equal((await call(false,"wrong")).status,403);
 assert.equal((await call(true,"test-only")).status,200);
 assert.equal(writes,0);
 assert.equal((await call(false,"test-only")).status,200);
 assert.equal(writes,1);
 assert.equal(jobs,0);
});
test("an outage still permits a grounded quote through the verified catalog RPC",async t=>{
 let saved,query,providerCalls=0;
 mock(t,async(url,args)=>{
  const u=new URL(url),p=u.pathname.split("/").pop();
  if(p==="qz_agent_auto_settings")return response([{mode:"shadow"}]);
  if(p==="qz_agent_auto_decisions"){
    if(args.method==="PATCH"){
      saved=JSON.parse(args.body);
      return response([{rule_key:saved.rule_key}]);
    }
    return response([{sender_id:"123",reason:"context_unresolved",rule_key:null,reply:null}]);
  }
  if(p==="qz_agent_sales_leads")return response([{is_test:true}]);
  if(p==="qz_agent_messenger_inbox")return response(u.searchParams.has("message_id")
     ?[{message_text:"شكد سعر البريميم صيدلة",message_at:past(1000)}]:[]);
  if(p==="qz_agent_messenger_outbox"||p==="qz_agent_knowledge")return response([]);
  if(p==="qz_subscription_specialties")return response([{speciality:cat.speciality}]);
  if(p==="qz_agent_conversation_catalog")return response(cat);
  if(p==="qz_agent_pilot_reserve_model")return response(1);
  if(u.hostname==="generativelanguage.googleapis.com"){providerCalls++;return response({},503);}
  if(p==="qz_agent_auto_rule"){
   query=JSON.parse(args.body).p_message;
   return response({eligible:true,reply:"Premium، 6 أشهر: 45,000 د.ع",rule:"plan_price"});
  }
  throw Error("Unexpected RPC: "+p);
 });
 const r=await processSemantic(base,"test",page,["mid"],true);
 assert.equal(providerCalls,1);
 assert.equal(r.ready,true);
 assert.equal(r.code,"PROVIDER_503");
 assert.equal(query,"شكد سعر premium Clinical Pharmacy");
 assert.equal(saved.rule_key,"pilot_catalog_plan_price");
 assert.match(saved.reply,/45,000/);
});
import {chooseRefs,lastOffer} from "./semantic-shadow.js";
const offerCatalog=buildFacts([{...cat,rates:cat.rates.concat({plan_slug:"platinum",months:3,amount_iqd:40000})}]);
const offered=[{role:"assistant",text:"اشتراك Premium للصيدلة السريرية 3 أشهر بـ25,000 دينار، 6 أشهر بـ45,000 دينار وسنة بـ85,000 دينار"}];
const previous=lastOffer(offerCatalog,offered);
test("remember a confirmed quote after a long gap, exclude stale, failed and future turns",()=>{
 const msg=(ms,status="sent")=>({finished_at:past(ms),source:"auto",status,body:offered[0].text});
 const turns=recentTurns([], [msg(13*3600000),msg(8*86400000),msg(1000,"unknown"),msg(-10000)],past(0),7*86400000);
 assert.deepEqual(turns,offered);
 assert.equal(lastOffer(offerCatalog,turns).plan,"Premium");
 assert.equal(lastOffer(offerCatalog,[{role:"user",text:offered[0].text}]),null);
});
test("a comparison of the last offer cannot introduce a different tier",async t=>{
 mock(t,async()=>generated({useLastOffer:"compare",intro:"Platinum أفضل",refs:[previous.ref]}));
 const answer=await propose("test",offerCatalog,offered,"زين شنو الفرق بيناتهن");
 assert.match(answer.reply,/Premium/);
 assert.doesNotMatch(answer.reply,/Platinum/);
 assert.match(answer.reply,/توفر 5,000/);
 assert.match(answer.reply,/توفر 15,000/);
});
test("an explicit tier and duration override stale model references",()=>{
 for(const q of ["والبلاتينيوم بشكد للست شهور؟","شكد سعر بلاتينيوم ٦ أشهر","how much is platinum for 6 months"]){
   const out=chooseRefs({intro:"قديم",useLastOffer:"compare",refs:[previous.ref]},offerCatalog,offered,q);
   assert.deepEqual(out.ids.map(k=>offerCatalog[k]),["Clinical Pharmacy، Platinum، 6 أشهر: 75,000 د.ع"]);
 }
});
test("unsupported dates or a changed specialty never receive the old tier quote",()=>{
 for(const q of ["والبلاتينيوم شكد للتسعة اشهر؟","شكد سعر بلاتينيوم باطنية ٦ أشهر"]){
  const out=chooseRefs({intro:"بريميوم",useLastOffer:"compare",refs:[previous.ref]},offerCatalog,offered,q);
  assert.equal(out.ids.length,0);
 }
});
test("a rejected app token blocks the message before reserving any delivery",async t=>{
 let requests=0;
 mock(t,async()=>{requests++;return response({error:{code:200,error_subcode:5258005}},400)});
 const outcome=await deliverPilot(async()=>{throw Error("reservation not allowed")},page,"mid");
 assert.equal(outcome,"PAGE_NOT_VERIFIED");
 assert.equal(requests,1);
});
