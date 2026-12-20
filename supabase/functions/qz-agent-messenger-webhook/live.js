// Production replies. Customer IDs never enter the prompt or choose a destination.
import {buildFacts,bookList,canonicalQuery,safe} from "./semantic-shadow.js";
import {catalogAnswer,publicCatalogs,contextOf} from "./catalog-replies.js";
import {understand} from "./gateway.js";
import {deliverPilot} from "./pilot.js";

const privateText=/\b(?:otp|password|passcode|cvv|iban|pin|phone|mobile|diagnosis)\b|كلم[ةه]\s*(?:المرور|السر)|رمز\s*(?:التحقق|التفعيل|الدخول)|اسمي\s|عنواني|رقم(?:ي| هاتفي| بطاقتي)|رقم البطاق|بيانات الدفع|تقرير طبي|تشخيصي|عندي (?:مرض|الم|ألم)|مريض[ةه]?\s|[\p{L}0-9-]+\.[a-z]{2,}\b|(?:[0-9٠-٩۰-۹][\s().+-]*){7,}/iu;
const shareable=s=>safe(s)&&!privateText.test(s);
const review={rule_key:"live_review",reply:"ما گدرت أتأكد من التفاصيل هسه. سؤالك محفوظ للمراجعة حتى ما أنطيك معلومة غلط."};
const draft=(rule,reply)=>({rule_key:"live_"+rule,reply});
const norm=s=>s.toLowerCase().normalize("NFKC").replace(/[ً-ٟـٰ]/g,"").replace(/[إأآ]/g,"ا").replace(/ة/g,"ه").replace(/ى/g,"ي");
export function localAnswer(catalogs,facts,history,latest,direct=null){
 const q=norm(canonicalQuery(latest,[])??latest).trim().replace(/[؟?!،.,]+$/g,"");
 const group=catalogAnswer(catalogs,facts,history,latest,direct);
 if(group)return group;
 if(!/(?:كتب|عناوين|books|محتويات)/iu.test(q))return null;
 const {scope:c,plan,explicit}=contextOf(catalogs,history,latest);
 if(!c||!plan||explicit.length>1)return null;
 const rest=q.replace(norm(c.speciality)," ").replace(/\b(premium|platinum)\b/gu," ").replace(/(?:ال)?صيدله(?:\s+(?:ال)?سريريه)?/gu," ")
   .replace(/[\s؟?!،.,]+/g," ").trim().split(/\s+/);
 if(rest.some(s=>! /^(?:و?زين|و?شنو|شني|شنهي|ايش|ممكن|اكو|اعرف|تگلي|تكلي|اريد|شو|اسماء|اسامي|الاسماء|كل|هي|هيه|ما|مال|مالت|اللي|الي|اشوف|دزلي|شنوهي|اي|و?(?:ب|ل|بال|لل|ال)?(?:كتب|عناوين|محتويات|موجوده|مشموله|متوفره|متاحه|اشتراك|باقه|ضمن|تجي|تشمل|يشمل)|في|ويا|وياه|بيها|بيه|ب|على|من|list|what|the|of|included|in|are|books|titles|for|subscription|plan)$/i.test(s)))return null;
 const names=bookList(c,plan);
 return names?draft("books",names):null;
}
function exact(d){
 if(d?.eligible!==true||!d.reply?.trim()||d.reply.length>2000||!/^[a-z_]{1,48}$/.test(d.rule))return null;
 return draft(d.rule,d.reply);
}
export function makeFacts(catalogs,knowledge=[]){
 const facts=buildFacts(catalogs);
 for(const [index,k] of knowledge.entries()){
   if(shareable(k?.question)&&shareable(k?.answer))facts["FAQ"+index]=k.question+" — "+k.answer;
 }
 facts.REGISTER="للتسجيل افتح https://quizardiq.com وسجّل حسابك واختار اختصاصك.";
 return facts;
}
export async function makeDraft(rpc,turn,key,gateway=null){
 const latest=turn.latest;
 if(latest==="[attachment]")return draft("attachment","وصلني المرفق. تگدر تكتبلي شنو تحتاج برسالة نصية حتى أجاوبك؟");
 if(!shareable(latest))return draft("privacy","حتى نحافظ على خصوصيتك، اكتبلي سؤالك باختصار بدون روابط أو أرقام شخصية أو بيانات الدفع. تفاصيل الحساب يراجعها الفريق.");
 const direct=exact(turn.direct);
 if(direct&&turn.direct.rule!=="register"&&!["plan","book"].includes(turn.direct.context_scope))return direct;
 const history=(turn.history||[]).filter(t=>["assistant","user"].includes(t.role)).map(t=>({
   role:t.role,text:t.role==="assistant"?t.text.replaceAll("https://quizardiq.com","[موقع كويزارد]"):t.text
 })).filter(t=>shareable(t.text));
 const {catalogs:all,knowledge}=await rpc("qz_agent_live_catalog",{});
 const catalogs=publicCatalogs(all);
 const normalized=canonicalQuery(latest,catalogs);
 const facts=makeFacts(catalogs,knowledge);
 const local=localAnswer(catalogs,facts,history,latest,turn.direct);
 if(local)return local;
 if(normalized&&normalized!==latest&&!direct){
   const resolved=await rpc("qz_agent_auto_rule",{p_message:normalized}).catch(()=>null);
   const match=exact(resolved);
   if(match&&["plan","book"].includes(resolved.context_scope)){
     const structured=catalogAnswer(catalogs,facts,history,latest,resolved);
     if(structured)return structured;
   }
   if(match&&!["plan","book"].includes(resolved.context_scope))return match;
 }
 const result=await understand({catalogs,facts,history,latest,key,gateway});
 if(!result.reply)return direct??review;
 return draft(result.code==="CF_GEMINI"?"cf_gemini":"gemini",result.reply);
}
// Check the public home page only when a response would include its link.
// Never send authentication or customer data. A paused host may return HTML.
export async function availableLink(answer){
 if(!/quizardiq\.com/i.test(answer.reply))return answer;
 let online=false;
 try{
   const res=await fetch("https://quizardiq.com/",{redirect:"error",signal:AbortSignal.timeout(1800)});
   if(res.ok&&res.headers.get("content-type")?.includes("text/html")){
     const html=await res.text();
     online=/<title[^>]*>[^<]*(?:quizard|كويزارد)/i.test(html)&&!/site was paused|site not available/i.test(html);
   }
 }catch{}
 if(online)return answer;
 const notice="حالياً ما گدرت أتأكد إن الموقع يفتح. أگدر أجاوبك هنا عن الكتب والاشتراكات.";
 const retained=answer.reply.split("\n").filter(line=>!/quizardiq\.com/i.test(line)).join("\n").trim();
 const body=retained?retained+"\n"+notice:notice;
 return {...answer,reply:body.length<=2000?body:retained};
}
export async function processLive(rpc,page,mid,stillLatest=null){
 const start=Date.now();
 try{
   const turn=await rpc("qz_agent_live_gate",{p_action:"prepare",p_mid:mid});
   if(turn?.code!=="READY")return "CLOSED";
   const key=Deno.env.get("GEMINI_API_KEY")?.trim();
   const gateway=Deno.env.get("QZ_CF_AIG_TOKEN")?.trim();
   const answer=await availableLink(await makeDraft(rpc,turn,key,gateway).catch(()=>review));
   if(stillLatest&&!await stillLatest())return "CLOSED";
   const status=await deliverPilot(rpc,page,mid,answer);
   console.log("QZ_LIVE",answer.rule_key,status,Date.now()-start);
   return status.toUpperCase();
 }catch{console.warn("QZ_LIVE_FAILED");return "ERROR";}
}
export async function processBatch(rpc,page,mids){
 for(let i=0;i<mids.length;i+=6)
   await Promise.all(mids.slice(i,i+6).map(mid=>processLive(rpc,page,mid)));
}
