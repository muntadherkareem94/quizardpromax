// Quizard sales coach: browser-local analysis, authoritative live catalog, no outbound messages.
import {draftReply} from './quizard-agent-drafts.js';
import {suggestSales} from './quizard-agent-sales-crm.js';

const LINK='https://quizardiq.com';
const norm=v=>String(v||'').normalize('NFKC').toLowerCase().replace(/[٠-٩۰-۹]/g,c=>String(c.charCodeAt(0)-(c.charCodeAt(0)>=1776?1776:1632))).replace(/[\u064B-\u065F\u0670\u0640]/g,'').replace(/[أإآ]/g,'ا').replace(/[ى]/g,'ي').replace(/ة/g,'ه').replace(/\s+/g,' ').trim();
const fmt=n=>Number(n).toLocaleString('en-US');
const good=n=>Number.isSafeInteger(n)&&n>0;
const planLabel=p=>({free:'Free',premium:'Premium',platinum:'Platinum',standalone:'شراء منفرد'}[p]||'غير محددة');
const planTerms=[['premium',/\bpremium\b|بريميوم|بريمم/],['platinum',/\bplatinum\b|بلاتين/],['free',/\bfree\b|مجاني|بلاش/],['standalone',/منفرد|كتاب واحد|بس الكتاب|الكتاب وحده|standalone/]];
const plansIn=s=>planTerms.filter(([,r])=>r.test(s)).map(([p])=>p);
const words={
 support:/انخصم|خصموا|دفع مرتين|ما تفعل|مو مفعل|ما تشتغل|ما تفتح|حسابي|نسيت|refund|charged|payment failed|استرجاع|احتيال|اختراق|خطا|error|مشكله|password|باسورد|رمز التحقق|بطاقتي|otp/,
 reject:/ما اريد|ما راح اشترك|مو مهتم|الغ الاشتراك|لا اريد|not interested|no thanks|لا تراسل|لا تدز/,
 paymentClaim:/دفعت|سددت|حولت المبلغ|كملت الدفع|وصل الدفع|تم الدفع|\bi paid\b|payment sent/,
 noPay:/ما دفعت|لم ادفع|ما سددت|بعدني ما دفعت|ما حولت|ما كملت الدفع|did not pay|haven.t paid/,
 price:/شكد|اشكد|سعر|اسعار|تكلفه|بكم|price|cost/,
 objection:/غالي|غاليه|غاليين|ما اكدر ادفع|ميزانيتي|ميزانيه|ارخص|اقل سعر|discount|خصم|تخفيض|كوبون|عرض خاص|too expensive|cheaper|budget/,
 coverage:/يشمل|موجود|ضمن|يفتح|مشمول|يدخل|cover|include/,
 recommendation:/شنو افضل|شنو الاحسن|شنو الانسب|شنو تنصح|اي باقه|اشترك ب|اختار|انسب|افضل باقه|best plan|recommend|which plan|ارخص|اقل سعر|بس اريد|احتاج بس|اريد فقط|فقط/,
 buy:/شلون اشترك|شلون ادفع|اريد اشترك|اريد اشتري|اريد اسجل|راح اشترك|شلون اسجل|كيف اسجل|how to pay|how to subscribe|ready to buy/,
 continuation:/^(و?شكد(?: سعره[ام]?)?|و?اشكد|بكم|سعره[ام]?|بيش|لل[سش]نه|سنه|عام كامل|نص سنه|[369]|12\s*شهر|و?ي[شس]مل(?:ه[ام]?)?|و?هو يشمل|غالي(?:ه)?|ارخص|اكو ارخص|اكو خصم|خصم|تمام|زين|اي|اوكي|شلون اشترك|شلون ادفع|اريد اشترك|اريد اشتري|اريد هذا|اريدها|اريد هذي|بس هذا|بس هاي)(?:[؟?!.,\s]*)$/,
 otherTopic:/فيديو|video|محاضر|كورس|دوره|دورات|lecture|ترقيه|upgrade|تجديد|renew|طريقه تسجيل|اختصاصات|تخصصات/
};
const stageLabels={new:'غير مصنّف',inquiry:'استفسار',interested:'مهتم',objection:'اعتراض',ready_to_buy:'يريد الاشتراك',payment_review:'مراجعة الدفع',won:'شراء مؤكّد إدارياً',closed_lost:'مغلق بدون شراء',support:'دعم'};
function termIn(s){
 const m=s.match(/(?:^|\s)(3|6|9|12)\s*(?:اشهر|شهر|شهور|months?\b|mos?\b)/);
 if(m)return +m[1];if(/ثلاث(?:ه)? اشهر|ثلاث شهور/.test(s))return 3;
 if(/نص سنه|سته اشهر|ست اشهر|ست شهور/.test(s))return 6;
 if(/تسع اشهر|تسعه اشهر|تسع شهور/.test(s))return 9;
 if(/سنه|عام كامل|12 شهر|one year/.test(s))return 12;return null;
}
function budgetIn(s){
 let m=s.match(/(\d{1,4}(?:[.,]\d{1,2})?)\s*(?:الف|آلاف|الاف|k\b)/);if(m){let n=Math.round(Number(m[1].replace(',','.'))*1000);return good(n)&&n<=100000000?n:null;}
 m=s.match(/(\d[\d, ]{2,11})\s*(?:دينار|د\.?\s?ع|iqd)/i);
 if(m){let n=Number(m[1].replace(/[, ]/g,''));return good(n)&&n<=100000000?n:null;}
 m=s.match(/ميزاني(?:تي|ه)\s+(?:بس\s+)?(\d{4,8})\b/);return m&&good(+m[1])?+m[1]:null;
}
function bookHits(s,books){
 const exact=books.filter(b=>norm(b.title).length>=5&&s.includes(norm(b.title)));
 // The user can abbreviate a repeated ACCP title as years in the same message.
 if(/\baccp\b|اي سي سي بي|اي سي سي پي/.test(s)){const years=[...new Set(s.match(/\b20\d{2}\b/g)||[])];if(years.length>1){const multi=years.map(y=>books.filter(b=>/accp/.test(norm(b.title))&&norm(b.title).includes(y)));if(multi.every(x=>x.length===1))return {books:[...new Set([...exact,...multi.flat()])],ambiguous:false,mentioned:true};return {books:[],ambiguous:false,mentioned:true};}}
 if(exact.length)return {books:exact,ambiguous:false,mentioned:true};
 const alias=[[/\baccp\b|اي سي سي بي|اي سي سي پي/,/accp/],[/lippincott|ليبنكوت/,/lippincott/],[/pharmacotherapy|فارماكوثيرابي/,/pharmacotherapy/],[/pediatr|اطفال|بدياترك|بيدياترك/,/pediatr/],[/endocrin|غدد|اندوكرين/,/endocrin/],[/infectious|انتاني|انفكشن/,/infectious/],[/cardiol|قلبيه|القلب/,/cardio/],[/nephro|كلى|كلي/,/nephro/],[/pulmonary|respiratory|تنفسي/,/pulmon|respiratory/],[/oncology|اورام/,/oncology/]].find(([r])=>r.test(s));
 if(!alias)return {books:[],ambiguous:false,mentioned:false};
 let hits=books.filter(b=>alias[1].test(norm(b.title)));const year=s.match(/\b20\d{2}\b/);if(year)hits=hits.filter(b=>norm(b.title).includes(year[0]));
 return {books:hits,ambiguous:hits.length>1,mentioned:true};
}
function standalone(b){
 const pairs=[[b.standalone_duration_months,b.standalone_price_iqd],[6,b.standalone_price_6m_iqd],[9,b.standalone_price_9m_iqd],[12,b.standalone_price_12m_iqd]];
 const map=new Map(),conflicts=new Set();for(const [n,p] of pairs){if(!good(n)||!good(p))continue;if(map.has(n)&&map.get(n)!==p)conflicts.add(n);else map.set(n,p);}for(const n of conflicts)map.delete(n);return map;
}
const included=(b,p)=>b.free_access===true||b.tier==='premium'||(p==='platinum'&&b.tier==='platinum');
function rates(c,p,term){
 const all=c.rates.filter(r=>(!p||r.plan_slug===p)&&(!term||r.months===term)&&['premium','platinum'].includes(r.plan_slug)&&good(r.months)&&good(r.amount_iqd));
 return all.filter(r=>!all.some(x=>x.plan_slug===r.plan_slug&&x.months===r.months&&x.amount_iqd!==r.amount_iqd));
}
function offers(c,books,term){
 if(!books.length)return [];
 if(books.every(b=>b.free_access===true))return [{plan:'free',months:null,amount:0}];
 let terms=term?[term]:Array.from(new Set([...rates(c,null,null).map(r=>r.months),...books.flatMap(b=>Array.from(standalone(b).keys()))])).sort((a,b)=>a-b);
 const result=[];
 for(const n of terms){
  for(const p of ['premium','platinum']){
   if(books.every(b=>included(b,p))){const r=rates(c,p,n)[0];if(r)result.push({plan:p,months:n,amount:r.amount_iqd});}
  }
  let cost=0,ok=true;
  for(const b of books){if(b.free_access===true)continue;const x=standalone(b).get(n);if(!good(x)){ok=false;break;}cost+=x;}
  if(ok&&good(cost))result.push({plan:'standalone',months:n,amount:cost});
 }
 return result.sort((a,b)=>a.months-b.months||a.amount-b.amount);
}
const offerText=o=>o.plan==='free'?'Free — مجاني':planLabel(o.plan)+'، '+o.months+' أشهر: '+fmt(o.amount)+' د.ع';
function priority(stage,lead,now){
 if(['won','closed_lost'].includes(lead?.stage)||['closed_lost','support'].includes(stage))return stage==='support'?'دعم بشري':'لا متابعة بيعية';
 if(stage==='payment_review'||lead?.stage==='payment_review')return 'عالية — راجع الدفع';
 if(lead?.follow_up_at&&Date.parse(lead.follow_up_at)<=now)return 'عالية — متابعة مستحقة';
 if(stage==='ready_to_buy'||lead?.stage==='ready_to_buy')return 'عالية — جاهز للاشتراك';
 if(['objection','interested'].includes(stage))return 'متوسطة — وضّح الاحتياج أو الاعتراض';
 return 'اعتيادية';
}
function followUp(stage,lead,windowOpen,now,isTest){
 if(isTest||lead?.is_test)return {allowed:false,reason:'هذه محادثة اختبار؛ المتابعة ليست لزبون حقيقي.'};
 if(['won','closed_lost','support','payment_review'].includes(lead?.stage)||['closed_lost','support','payment_review'].includes(stage))return {allowed:false,reason:'توقفت المتابعة البيعية: شراء مؤكّد أو رفض أو دعم/مراجعة دفع.'};
 if(windowOpen!==true)return {allowed:false,reason:'نافذة Messenger مغلقة أو غير مؤكدة. انتظر رسالة جديدة؛ لا ترسل متابعة.'};
 if(!lead?.follow_up_at||!Number.isFinite(Date.parse(lead.follow_up_at))||Date.parse(lead.follow_up_at)>now)return {allowed:false,reason:'لا يوجد موعد متابعة مستحق مسجّل. حدد موعداً داخلياً أولاً.'};
 const body=stage==='objection'||lead.stage==='objection'?'هلا بيك، إذا بعدك محتار بالسعر أو الباقة، نكدر نراجع الخيارات حسب الكتب اللي تحتاجها وميزانيتك. إذا ما تحتاج متابعة، عادي كلي.':stage==='ready_to_buy'||lead.stage==='ready_to_buy'?'هلا بيك، حبيت أتأكد إذا تحتاج مساعدة بخطوات الاشتراك أو اختيار الكتاب. إذا قررت تأجل، ماكو مشكلة.':'هلا بيك، إذا بعدك تحتاج تعرف شنو يشمل الاشتراك أو تختار كتاب، أني حاضر أساعدك. إذا ما تحتاج متابعة، ماكو مشكلة.';
 return {allowed:true,body,reason:'موعد داخلي مستحق ونافذة المراسلة مفتوحة حسب آخر تحميل؛ راجع الرسائل قبل الاعتماد.'};
}
export function analyzeConversation({history=[],catalog,lead=null,windowOpen=false,now=Date.now(),isTest=false}){
 const c=catalog&&Array.isArray(catalog.books)&&Array.isArray(catalog.rates)?catalog:null;
 if(!c)throw Error('catalog unavailable');
 const inbound=history.map(x=>typeof x==='string'?x:x?.message_text).filter(x=>typeof x==='string'&&x.trim()).slice(-60);
 const latest=inbound.at(-1)||'',m=norm(latest);
 const signal=suggestSales(latest,c.specialties||[]);
 const out=(reply,stage=signal.stage,more={})=>({reply,stage,stageLabel:stageLabels[stage]||stageLabels.new,priority:priority(stage,lead,now),followUp:followUp(stage,lead,windowOpen,now,isTest),latest,contextUsed:false,contextNote:'آخر رسالة',plan:signal.plan_interest||'unknown',speciality:signal.speciality||null,offers:[],...more});
 const resp=(intent,text,review=false,facts=[])=>({intent,text,review,facts});
 if(!m)return out(resp('empty','اكتب رسالة افتراضية حتى تختبر الموظف.',true));
 if(/quizard ai agent final webhook test/.test(m))return out(resp('test','هذه رسالة اختبار للربط، مو استفسار من زبون.',true),'new',{priority:'اختبار',followUp:{allowed:false,reason:'محادثة اختبار.'}});
 if(words.support.test(m))return out(resp('support','هلا بيك، الموضوع يحتاج مراجعة فريق الدعم حتى نتأكد من الحساب أو الدفع. لا ترسل كلمة مرور أو رمز تحقق أو بيانات بطاقة هنا.',true),'support');
 if(words.reject.test(m)&&!/ما اريد (?:ادفع|الباقه|باقه|اشتراك كامل|كل الكتب|بلاتين|البلاتين|بريميوم|البريميوم|premium|platinum|كتاب)/.test(m))return out(resp('refusal','تمام، نحترم قرارك. إذا احتجت شي بعدين تگدر ترجع تسألنا. بالتوفيق 🌹',true),'closed_lost');
 if(words.paymentClaim.test(m)&&!words.noPay.test(m))return out(resp('payment_review','شكراً إلك. نحتاج نتأكد من الدفع والاشتراك داخل النظام قبل تأكيد التفعيل. لا ترسل بيانات البطاقة أو رمز التحقق بالمحادثة.',true),'payment_review');
 if(words.otherTopic.test(m))return out(draftReply(latest,c));
 // A specialty explicitly mentioned on the latest message takes precedence over the selected catalog.
 if(signal.speciality&&signal.speciality!==c.speciality&&/اختصاص|تخصص|طالب|ادرس|قسم|specialty|speciality/.test(m))return out(resp('switch_specialty','أهلاً بيك! حتى نعطيك الأسعار والمحتوى الصحيح، نراجع كتالوك '+signal.speciality+' أولاً.',true),'inquiry',{speciality:signal.speciality});
 let hit=bookHits(m,c.books),p=plansIn(m),term=termIn(m),budget=budgetIn(m),contextUsed=false,contextNote='آخر رسالة';
 // Only inherit recent inbound topic on an elliptical continuation, never provider text or old price promises.
 const ellipsis=words.continuation.test(m)||/^(?:20\d{2}|(?:3|6|9|12)\s*(?:اشهر|شهر|شهور)|\d+\s*(?:الف|دينار))[؟?!\s]*$/.test(m)||(!hit.mentioned&&(!p.length||words.coverage.test(m))&&m.length<=85&&(words.objection.test(m)||words.coverage.test(m)||words.recommendation.test(m)||words.price.test(m)||words.buy.test(m)));
 if(ellipsis&&!hit.mentioned&&(p.length===0||words.coverage.test(m))){
   for(const prev of inbound.slice(-13,-1).reverse()){
     const n=norm(prev);if(words.reject.test(n)||words.support.test(n)||words.paymentClaim.test(n)||words.otherTopic.test(n)||/^(?:هلا|سلام|السلام عليكم|مرحبا|hello|hi)[!.؟\s]*$/.test(n))break;
     const sh=suggestSales(prev,c.specialties||[]);if(sh.speciality&&sh.speciality!==c.speciality&&/اختصاص|تخصص|طالب|ادرس|قسم|specialty|speciality/.test(n))break;
     const h=bookHits(n,c.books),pp=plansIn(n),t=termIn(n),bd=budgetIn(n);
     if(!term&&t)term=t;if(!budget&&bd)budget=bd;
     if(h.mentioned||pp.length){hit=h;if(!p.length)p=pp;contextUsed=true;contextNote='استمرار على طلب سابق من الزبون';break;}
   }
 }
 // A year or duration-only continuation can narrow a previously ambiguous title.
 const year=m.match(/\b20\d{2}\b/);if(year&&contextUsed&&hit.books.length){const priorAccp=hit.books.every(b=>/accp/.test(norm(b.title)));hit.books=(priorAccp?c.books.filter(b=>/accp/.test(norm(b.title))):hit.books).filter(b=>norm(b.title).includes(year[0]));hit.ambiguous=hit.books.length>1;}
 let stage=signal.stage;if(words.objection.test(m))stage='objection';else if(words.buy.test(m))stage='ready_to_buy';else if(words.price.test(m)||words.coverage.test(m)||hit.mentioned||p.length)stage='inquiry';
 const info={contextUsed,contextNote,plan:p.length===1?p[0]:signal.plan_interest||'unknown',term,budget};
 if(hit.mentioned&&hit.books.length===0)return out(resp('book_missing','ما عندي عنوان أو إصدار مطابق مؤكد بالكتالوك لهذا الاختصاص. تگدر تكتب الاسم الكامل أو تحدد الإصدار؟',true),stage,info);
 if(hit.ambiguous)return out(resp('book_clarify','تقصد أي واحد من هذني العناوين؟\n'+hit.books.slice(0,8).map(b=>'• '+b.title.trim()).join('\n'),true,hit.books.slice(0,8).map(b=>b.title.trim())),stage,info);
 if(hit.books.length){
   const os=offers(c,hit.books,term),facts=hit.books.map(b=>b.title.trim()+' — '+fmt(b.questions||0)+' سؤال — '+(b.free_access?'مجاني':b.tier==='premium'?'Premium وPlatinum':b.tier==='platinum'?'ضمن Platinum (مو Premium)':'خارج الباقات'));
   const only=hit.books.every(b=>b.free_access===true);
   const relevant=term?os:os.filter(o=>o.months===os.find(x=>x.months)?.months||o.months===null);
   const affordable=budget===null?relevant:relevant.filter(o=>o.amount<=budget);
   const best=affordable[0];
   let lines=['هلا بيك، بالنسبة لطلبك:',...facts.map(f=>'• '+f+'.')];
   if(only)lines.push('تگدر تجربها مجاناً من '+LINK+'، ما تحتاج تشتري باقة لهذني العناوين.');
   else if(words.objection.test(m)||words.recommendation.test(m)||words.price.test(m)||words.buy.test(m)||words.coverage.test(m)||contextUsed){
     if(p.includes('premium')&&hit.books.some(b=>!included(b,'premium')))lines.push('Premium ما يغطي كل العناوين اللي طلبتها.');
     if(p.includes('platinum')&&hit.books.some(b=>!included(b,'platinum')))lines.push('حتى Platinum ما يغطي كل العناوين اللي طلبتها.');
     if(os.length){
       lines.push('الخيارات المؤكدة'+(term?' لنفس المدّة:':' حسب المدّة:')+'\n'+os.slice(0,12).map(o=>'• '+offerText(o)).join('\n'));
       if(best)lines.push((budget!==null?'ضمن ميزانيتك، ':'')+'إذا تحتاج هذني العناوين فقط'+(term?'':' لأقصر مدّة ظاهرة')+'، الخيار الأقل كلفة: '+offerText(best)+'.');
       else if(budget!==null)lines.push('ماكو خيار مؤكد ضمن الميزانية لهالمدّة. ممكن نراجع مدة ثانية أو المحتوى المجاني بدون وعد بخصم.');
     }else lines.push('ماكو سعر مؤكد يغطي كل الطلب لهالمدة. خل نتأكد من الإدارة قبل الشراء.');
     if(words.objection.test(m)&&/خصم|discount|تخفيض|كوبون|عرض خاص/.test(m))lines.push('ما أگدر أوعدك بخصم غير معتمد.');
     if(!term&&!only)lines.push('تحب تحدد المدّة اللي تحتاجها؟');
     if(words.buy.test(m))lines.push('شوف خياراتك داخل '+LINK+' قبل الدفع.');
   }else lines.push('تحب تعرف سعر شراء الكتاب منفرد أو الباقة المناسبة، ولأي مدة؟');
   return out(resp('book_sales',lines.join('\n'),!os.length&&!only,[...facts,...os.map(offerText)]),stage,{...info,offers:os});
 }
 if(words.objection.test(m)){
   if(p.length===1&&['premium','platinum'].includes(p[0])){
    const choices=rates(c,null,term).sort((a,b)=>a.months-b.months||a.amount_iqd-b.amount_iqd);
    const lines=['أتفهمك، خل نختار حسب احتياجك بدل ما تدفع أكثر من اللازم.'];
    if(choices.length)lines.push('الأسعار المعتمدة'+(term?' لنفس المدة':' حسب المدّة')+':\n'+choices.slice(0,12).map(r=>'• '+offerText({plan:r.plan_slug,months:r.months,amount:r.amount_iqd})).join('\n'));
    if(budget!==null&&!choices.some(r=>r.amount_iqd<=budget))lines.push('ماكو اشتراك مؤكد ضمن الميزانية المذكورة لهالخيارات.');
    lines.push('أي كتب تحتاجها؟ إذا Premium أو شراء منفرد يكفي، نختار الأنسب. ما أگدر أوعدك بخصم غير معتمد.');
    return out(resp('price_objection',lines.join('\n'),false,choices.map(r=>offerText({plan:r.plan_slug,months:r.months,amount:r.amount_iqd}))),stage,info);
   }
   return out(resp('price_objection','أتفهمك، وما نريد تدفع أكثر من حاجتك. شنو الكتب المطلوبة وشنو المدّة أو الميزانية التقريبية؟ أقارن لك الخيارات المؤكدة، وما أوعد بخصم غير معتمد.'),stage,info);
 }
 if(words.recommendation.test(m)&&!p.length)return out(resp('needs_clarify','حتى أختار لك الأنسب مو الأغلى، شنو اختصاصك والكتب اللي تحتاجها؟ تحتاج كتاب واحد لو مجموعة كتب، ولأي مدّة؟'),stage,info);
 if(words.buy.test(m))return out(resp('signup','هلا بيك، افتح '+LINK+' وسجل دخولك، اختار اختصاصك والباقة أو الكتاب اللي تريده وراجع خيارات الدفع داخل الموقع. إذا صادفت مشكلة نراجعها ويا الدعم.',false,[LINK]),'ready_to_buy',info);
 const contextual= contextUsed&&p.length===1&&['premium','platinum'].includes(p[0])?latest+' '+p[0]+(term?' '+term+' أشهر':''):latest;
 return out(draftReply(contextual,c),stage,info);
}
