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
test("signup and subscription include verified navigation even if the catalog scope is absent",async()=>{
 const a=await run("اريد اشترك شون ؟",[]);
 assert.match(a.reply,/مكتبتي واشتراكاتي/);assert.match(a.reply,/شراء الاشتراك/);
 assert.match(a.reply,/https:\/\/quizardiq\.com/);
 const register=await makeDraft(rpc,{latest:"شلون اسجل",direct:{rule:"register",eligible:true,reply:"old"}});
 assert.match(register.reply,/إنشاء حساب/);assert.doesNotMatch(register.reply,/old/);
 assert.match(query("دلني وين ابدأ بالاشتراك",[]).resolve({action:"subscribe"}),/تصفّح خطط الاشتراك/);
});
test("payment method, charged card and private details never produce the same instruction",async()=>{
 const a=await run("زين شنو يعني ادفع بالماستر كارد",[]);
 assert.match(a.reply,/المصرف/);assert.match(a.reply,/لا تدز/);
 const b=await run("دفعت بالماستر كارد وانخصم بس ما تفعل",[]);
 assert.match(b.reply,/لا تعيد الدفع/);assert.doesNotMatch(b.reply,/شراء الاشتراك/);
 const x=await makeDraft(async()=>{throw Error("sensitive input should stop before RPC")},{latest:"ماستر كارد ٤١١١ ١١١١ ١١١١ ١١١١"});
 assert.equal(x.rule_key,"live_privacy");
});
test("distinguish plan availability from visible books without active plans",async()=>{
 const all=[...catalogs,{speciality:"Radiology",books:[book("Atlas",80)],rates:[]},{speciality:"Nephrology",books:[],rates:[]}];
 const a=await makeDraft(async()=>({catalogs:all}),{latest:"زين عدكم اختصاصات ثانية غير الصيدلة السريرية حاليا مفتوحة"});
 assert.match(a.reply,/الصيدلة السريرية\n• الباطنية/);assert.match(a.reply,/الأشعة.*ماكو باقات/);assert.doesNotMatch(a.reply,/الكلى/);
});
test("spoken edition, wrong edition and unclear edition resolve from the current catalog",async()=>{
 const data=[{...pharm,books:[...pharm.books,book("ACCP 2026",531,"platinum")]}];
 const edition=latest=>makeDraft(async()=>({catalogs:data}),{latest,history});
 const a=await edition("الـ accp مال الفين وستة وعشرين مفتوح ويا الاشتراك الاعتيادي لو لازم اخذ الاقوى؟");
 assert.match(a.reply,/ACCP 2026[\s\S]*531 سؤال[\s\S]*مشمول بـPlatinum/);
 assert.doesNotMatch(a.reply,/Premium|2025/);
 assert.match((await edition("ACCP ٢٠٢٧")).reply,/ما لگيت/);
 assert.match((await edition("اكو ACCP")).reply,/أي إصدار/);
});
test("compare the two plans for a requested year and resolve an implicit exclusion",async()=>{
 const both=[{role:"assistant",text:"الصيدلة السريرية\n• Premium\n• Platinum"}];
 const a=await run("شنو يميز هاي عن الثانية بالسنوي؟",both);
 assert.match(a.reply,/Platinum يشمل/);assert.match(a.reply,/85,000/);assert.doesNotMatch(a.reply,/45,000/);
 const extra=await run("الصيدلة شنو بيها عدا الاشتراكين؟",[]);
 assert.equal(extra.rule_key,"live_outside");assert.doesNotMatch(extra.reply,/• Extra/);
});
test("ordinal references honor answer order, including a reversed presentation",async()=>{
 const shown=["Premium\nPlatinum","Platinum\nPremium"].map(text=>[{role:"assistant",text:"الصيدلة السريرية\n"+text}]);
 const question="اني اقصد هاي الباقة اللي بالبداية مال صيدلة، شكم سوال يصير متاح الي وياها؟";
 const a=await run(question,shown[0]);
 assert.match(a.reply,/Premium.*\n.*46 سؤال/);assert.doesNotMatch(a.reply,/Platinum/);
 const b=await run(question,shown[1]);assert.match(b.reply,/Platinum.*\n.*57 سؤال/);
 const half=query("الثانية بكم نص سنة؟",shown[1]).resolve({action:"price",tier:"platinum"});
 assert.match(half,/45,000/);assert.doesNotMatch(half,/75,000/);
 const c=await run("إذا اكتفيت بالثانية كل كتاب يصير إلي لو بعد اكو ما يشمله اشتراكي؟",shown[0]);
 assert.match(c.reply,/يبقى 20 عنوان خارج/);
 assert.doesNotMatch(c.reply,/الزيادة على/);
});
