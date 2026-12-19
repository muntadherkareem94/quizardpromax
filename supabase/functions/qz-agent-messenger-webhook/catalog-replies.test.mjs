import test from "node:test";
import assert from "node:assert/strict";
import {makeDraft,makeFacts} from "./live.js";
import {modelRequest,publicCatalogs} from "./catalog-replies.js";
const rate=(plan_slug,months,amount_iqd)=>({plan_slug,months,amount_iqd});
const book=(title,questions,tier=null,opts={})=>({title,questions,tier,free_access:false,...opts});
const pharm={
 speciality:"Clinical Pharmacy",
 rates:[rate("premium",3,25000),rate("premium",6,45000),rate("premium",12,85000),rate("platinum",6,75000)],
 books:[book("Free Intro",14,null,{free_access:true}),book("Common",32,"premium"),book("Extra",11,"platinum"),
  ...Array.from({length:18},(_,i)=>book("Reference "+(i+1),50,null,{standalone_duration_months:3,standalone_price_iqd:3300})),
  book("ACCP 2025",532,null,{standalone_duration_months:3,standalone_price_iqd:4500,standalone_price_6m_iqd:8250}),
  book("Catalog only",5),book("Private import TEST",1),book("Internal",1,null,{mode:"test"})]
};
const med={speciality:"Internal Medicine - General",rates:[rate("premium",6,12000)],books:[book("Medicine",99,"premium")]};
const catalogs=publicCatalogs([pharm,med]);
const history=[{role:"assistant",text:"اشتراكات الصيدلة السريرية\nPremium\n3 أشهر — 25,000 د.ع\n6 أشهر — 45,000 د.ع\nسنة — 85,000 د.ع"}];
const facts=makeFacts(catalogs);
const query=(latest,h=history)=>modelRequest(catalogs,facts,h,latest);
globalThis.Deno={env:{get:k=>k==="QZ_CF_AIG_ACCOUNT"?"0".repeat(32):undefined}};
const rpc=async n=>n==="qz_agent_live_catalog"?{catalogs,knowledge:[]}:{eligible:false};
const run=(latest,h=history)=>makeDraft(rpc,{latest,history:h},null,null);
test("Iraqi outside-list request handles more than fifteen titles, missing prices and exclusions",async()=>{
 const x=await run("عاشت ايدك زين شنو الكتب المتوفرة خارج اشتراك بلاتينيوم وبريميم");
 assert.equal(x.rule_key,"live_outside");
 assert.match(x.reply,/20 عنوان/);assert.match(x.reply,/19 عنوان/);
 assert.match(x.reply,/بدون سعر.*\n• Catalog only/);
 assert.doesNotMatch(x.reply,/Extra|Common|Free Intro|import TEST|Internal/);
 assert.ok(x.reply.length<=2000);
});
test("semantic exclusions have the same coverage even with a different spelling",()=>{
 const r=query("أخذت البلاتينيوم، هم يبقى شي مقفول؟").resolve({action:"extra",tier:"platinum",specialty:"Clinical Pharmacy"});
 assert.match(r,/خارج باقتي/);assert.doesNotMatch(r,/• Extra/);
});
test("differentiate an upgrade from individual books and from the free title",()=>{
 const q=query("أكدر أطوّر اشتراكي؟");
 assert.match(q.resolve({action:"extra"}),/• Extra/);
 assert.doesNotMatch(q.resolve({action:"extra"}),/Common|ACCP/);
 assert.match(q.resolve({action:"free"}),/Free Intro/);
 assert.doesNotMatch(q.resolve({action:"free"}),/Extra|Common/);
});
test("safe local half-year follow-up, explicit specialty change and an unsupported period",async()=>{
 const half=await run("واذا اخذ نص سنه شگد تطلع علية؟");
 assert.match(half.reply,/45,000/);assert.doesNotMatch(half.reply,/85,000/);
 const other=await run("والباطنية شكد مال الستة اشهر؟");
 assert.match(other.reply,/12,000/);assert.doesNotMatch(other.reply,/45,000/);
 const invalid=await run("شكد بلاتينيوم ٩ اشهر");
 assert.match(invalid.reply,/ماكو سعر/);assert.doesNotMatch(invalid.reply,/75,000/);
});
test("quotes respect updated prices and never substitute a conflicting rate",()=>{
 const price=(v,conflict=[])=>{
   const live=[{...pharm,rates:[rate("premium",6,v),...conflict]}];
   return modelRequest(live,makeFacts(live),[],"سعر بريميم صيدلة").resolve({action:"price",months:6,text:"سعر مزور 1 دينار"});
 };
 assert.match(price(42111),/42,111/);assert.match(price(53222),/53,222/);
 assert.doesNotMatch(price(42111,[rate("premium",6,12345)]),/42,111|12,345|مزور/);
});
test("a book price uses actual question count and selected duration, never substitutes a year",()=>{
 const r=query("سعر ACCP 2025 نص سنة").resolve({action:"books",bookIds:["B22"],prices:true});
 assert.match(r,/532 سؤال/);assert.match(r,/8,250/);assert.doesNotMatch(r,/4,500/);
 const no=query("ACCP 2027").resolve({action:"books",bookIds:["B22"]});
 assert.doesNotMatch(no,/2025|8,250/);assert.match(no,/ما لگيت/);
});
test("no invented credentials, amounts, book references or unsupported specialties in a free reply",()=>{
 assert.doesNotMatch(query("hi").resolve({action:"chat",text:"دزلي رقم بطاقتك"}),/بطاق/);
 assert.doesNotMatch(query("hi").resolve({action:"chat",text:"اشتراكك مجاني"}),/مجاني/);
 assert.doesNotMatch(query("hi").resolve({action:"clarify",text:"كلمة المرور؟"}),/مرور/);
 assert.doesNotMatch(query("بيش اشتراككم؟",[]).resolve({action:"price",specialty:"Clinical Pharmacy"}),/25,000/);
 assert.match(query("كتاب").resolve({action:"books",bookIds:["no"]}),/اسم الكتاب/);
});
test("a manual test row is never offered even on an exact title match",async()=>{
 const a=await makeDraft(rpc,{latest:"سعر كتاب Private import TEST",history:[],direct:{rule:"book_price",eligible:true,context_scope:"book",context_subject:"Private import TEST",context_speciality:pharm.speciality,reply:"سعر اختبار خاطئ"}},null);
 assert.doesNotMatch(a.reply,/اختبار خاطئ/);
});
test("Cloudflare is the first choice, no IDs or private history, opaque model text ignored",async t=>{
 let requests=0;
 t.mock.method(globalThis,"fetch",async(url,config)=>{
   requests++;assert.equal(new URL(url).hostname,"api.cloudflare.com");
   assert.equal(config.headers.Authorization,"Bearer only-test");
   assert.equal(config.headers["cf-aig-gateway-id"],"quizard-gemini");
   assert.equal(config.headers["cf-aig-collect-log"],"false");
   assert.equal(config.headers["cf-aig-skip-cache"],"true");
   assert.equal(config.redirect,"error");
   const body=JSON.parse(config.body);
   assert.equal(body.model,"google/gemini-3.1-flash-lite");
   assert.doesNotMatch(config.body,/private-id|test@example.com|07801234567|secret-key/);
   return Response.json({choices:[{finish_reason:"stop",message:{content:JSON.stringify({action:"price",tier:"premium",months:6,text:"أسعار مزورة"})}}]});
 });
 const a=await makeDraft(rpc,{latest:"كم تدوم هذه الباقة وشلون سعرها؟",sender:"private-id",history:[...history,{role:"user",text:"test@example.com"},{role:"user",text:"07801234567"}]},"secret-key","only-test");
 assert.equal(requests,1);assert.equal(a.rule_key,"live_cf_gemini");
 assert.match(a.reply,/45,000/);assert.doesNotMatch(a.reply,/مزورة/);
});
test("a gateway outage fails over once to direct Gemini without sharing the Cloudflare token",async t=>{
 const hosts=[];
 t.mock.method(globalThis,"fetch",async(url,config)=>{
  hosts.push(new URL(url).hostname);
  if(hosts.length===1)return Response.json({},429);
  assert.equal(config.headers["x-goog-api-key"],"direct-test");assert.ok(!config.headers.Authorization);
  return Response.json({candidates:[{finishReason:"STOP",content:{parts:[{text:'{"action":"free"}'}]}}]});
 });
 const a=await makeDraft(rpc,{latest:"اكو شي بلاش؟",history},"direct-test","gateway-test");
 assert.deepEqual(hosts,["api.cloudflare.com","generativelanguage.googleapis.com"]);assert.match(a.reply,/Free Intro/);
});
