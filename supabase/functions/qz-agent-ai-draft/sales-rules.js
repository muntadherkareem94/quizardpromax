// Shared human-reviewed sales knowledge. All numbers are computed from the current catalog.
// No messages sent, no account lookup, no discounts, no payment or enrollment side effects.
export function draftReply(message,catalog) {
 const norm=s=>String(s||'').toLowerCase().normalize('NFKC').replace(/[٠-٩۰-۹]/g,c=>String(c.charCodeAt(0)-(c.charCodeAt(0)>=1776?1776:1632))).replace(/[\u064B-\u065F\u0670]/g,'').replace(/[أإآ]/g,'ا').replace(/ى/g,'ي').replace(/ة/g,'ه').replace(/\s+/g,' ').trim();
 const m=norm(message), books=Array.isArray(catalog?.books)?catalog.books:[], rates=Array.isArray(catalog?.rates)?catalog.rates:[], link='https://quizardiq.com';
 const fmt=n=>Number(n).toLocaleString('en-US');
 const valid=n=>Number.isSafeInteger(n)&&n>0;
 const planName=p=>p==='premium'?'Premium':'Platinum';
 const planRx={premium:/\bpremium\b|بريميوم|بريم[يى]م/i,platinum:/\bplatinum\b|بلاتين/i};
 const selectedPlans=Object.keys(planRx).filter(p=>planRx[p].test(m));
 const months=m.match(/\b(3|6|9|12)\s*(?:اشهر|شهر|months?\b|mos?\b)|(?:ثلاث(?:ه)? اشهر|ثلاث شهور|نص سنه|سته اشهر|ست اشهر|ست شهور|تسع اشهر|تسعه اشهر|سنه|عام كامل)/i);
 const term=months?(months[1]?Number(months[1]):/ثلاث/.test(months[0])?3:/نص|ست/.test(months[0])?6:/تسع/.test(months[0])?9:12):null;
 const priceRows=(p,period)=>rates.filter(r=>(!p||r.plan_slug===p)&&(!period||r.months===period)&&['premium','platinum'].includes(r.plan_slug)&&valid(r.months)&&valid(r.amount_iqd)).sort((a,b)=>a.plan_slug.localeCompare(b.plan_slug)||a.months-b.months);
 const prices=(p,period)=>priceRows(p,period).map(r=>planName(r.plan_slug)+' — '+r.months+' أشهر: '+fmt(r.amount_iqd)+' د.ع').join('\n');
 const count=p=>books.filter(b=>b.free_access===true||b.tier==='premium'||(p==='platinum'&&b.tier==='platinum'));
 const sum=bs=>bs.reduce((n,b)=>n+(Number.isSafeInteger(b.questions)&&b.questions>=0?b.questions:0),0);
 const result=(intent,text,review=false,facts=[])=>({intent,text,review,facts});
 const bookPrices=b=>{
    const candidates=[[b.standalone_duration_months,b.standalone_price_iqd],[6,b.standalone_price_6m_iqd],[9,b.standalone_price_9m_iqd],[12,b.standalone_price_12m_iqd]];
    const map=new Map(), conflicts=new Set();
    for(const [duration,price] of candidates){if(!valid(duration)||!valid(price))continue;if(map.has(duration)&&map.get(duration)!==price)conflicts.add(duration);else map.set(duration,price);}
    return Array.from(map).filter(([duration])=>!conflicts.has(duration)).sort((a,b)=>a[0]-b[0]);
 };
 const availablePlan=p=>priceRows(p,null).length>0;
 const access=b=>b.free_access===true?'مجاني':b.tier==='premium'?'مشمول حسب الكتالوك بـ Premium وPlatinum':b.tier==='platinum'?'مشمول حسب الكتالوك بـ Platinum، مو Premium':'غير مشمول بالباقات حسب الكتالوك';
 const safeSupport='هلا بيك، هالموضوع يحتاج مراجعة فريق الدعم حتى نتأكد من حسابك. لا ترسل كلمة المرور أو رمز التحقق أو بيانات البطاقة بالمحادثة.';
 if(!m)return result('empty','اكتب رسالة حتى نختبر الرد.',true);
 // Escalate sensitive or account-specific requests. Never make commercial promises.
 if(/(?:باسورد|password|\botp\b|رمز التحقق|بطاقتي|انخصم|خصموا|دفع مرتين|مو مفعل|ما تفعل|ما تشتغل|ما تفتح|ما انفتح|refund|charged|payment failed|مشكله|استرجاع|احتيال|اختراق|خطا|error|نسيت|حسابي|تفعيل حساب|اريد استرجع|فلوسي|refund|cancel)/i.test(m))return result('support',safeSupport,true);
 if(/(?:تجديد تلقائي|تجدد تلقائي|auto.?renew|recurring)/i.test(m))return result('renewal','التجديد وطريقة احتساب المدّة نحتاج نتأكد منها من صفحة اشتراكك أو فريق الدعم؛ ما أگدر أوعدك بتجديد تلقائي.',true);
 if(/(?:ترقيه|ترقيتي|upgrade|تحويل الباقه|احول من|فرق السعر اذا)/i.test(m))return result('upgrade','تكدر تراجع خيارات الترقية داخل حسابك. سعر الترقية يعتمد على وضع اشتراكك الحالي؛ خل فريق الدعم يتأكد منه قبل ما تدفع.',true);
 if(/(?:خصم|تخفيض|مجانا كلها|عرض خاص|discount|coupon|كوبون)/i.test(m))return result('offer','ما أگدر أؤكد خصم غير معتمد. نكدر نشوف الباقات والأسعار الحالية أو تتأكد من فريق الدعم، بدون وعد بخصم.',true);
 if(/(?:فيديو|video|محاضر|كورس|دوره|دورات|lecture)/i.test(m))return result('video','المحتوى اللي أگدر أؤكده حالياً هو كتب وبنوك أسئلة كويزارد. بالنسبة للكورس الفيديوي المحدد خل نتأكد من الإدارة قبل ما نوعدك بتوفره.',true);
 const aliases=[[/\baccp\b|اي سي سي بي|اي سي سي پي/,/accp/],[/pediatr|اطفال|بدياترك|بيدياترك/,/pediatr/],[/endocrin|غدد|اندوكرين/,/endocrin/],[/infectious|انتاني|انتانيه|انفكشن/,/infectious/],[/cardiol|قلبيه|القلب/,/cardio/],[/nephro|كلي|كلى/,/nephro/],[/pharmacotherapy|فارماكوثيرابي/,/pharmacotherapy/],[/lippincott|ليبنكوت/,/lippincott/],[/pulmonary|respiratory|تنفسي/,/pulmonary|respiratory/],[/oncology|اورام/,/oncology/]];
 let hits=books.filter(b=>norm(b.title).length>5&&m.includes(norm(b.title)));
 const alias=aliases.find(([rx])=>rx.test(m));
 if(!hits.length&&alias)hits=books.filter(b=>alias[1].test(norm(b.title)));
 const year=m.match(/\b20\d{2}\b/);
 if(year&&hits.length)hits=hits.filter(b=>norm(b.title).includes(year[0]));
 if((alias||year)&&!hits.length)return result('book_missing','ما لكيت هذا العنوان أو الإصدار بالكتالوك الحالي للاختصاص المختار. ممكن تكتب اسم الكتاب كامل حتى نراجع توفره؟',true);
 if(hits.length){
   // Ambiguous titles are clarified instead of choosing an edition or one of several books.
   if(hits.length>1)return result('book_clarify','متوفر أكثر من عنوان مطابق، تقصد أي واحد؟\n'+hits.slice(0,8).map(b=>'• '+b.title.trim()).join('\n')+(hits.length>8?'\nأو عنوان آخر؟':''),true,hits.slice(0,8).map(b=>b.title.trim()));
   const b=hits[0],items=bookPrices(b), matched=items.filter(([n])=>!term||n===term);
   const detail=b.title.trim()+' — '+fmt(b.questions)+' سؤال، '+access(b)+'.';
   const pp=matched.map(([n,v])=>n+' أشهر: '+fmt(v)+' د.ع');
   const lines=[detail];
   if(b.free_access!==true&&pp.length)lines.push('شراء منفصل:\n'+pp.join('\n'));
   if(b.free_access!==true&&term&&items.length&&!pp.length)lines.push('ماكو سعر منفصل مؤكد لهالمدة بالكتالوك.');
   if(b.free_access!==true&&!items.length)lines.push('ماكو سعر شراء منفصل ظاهر بالكتالوك.');
   if(b.tier==='platinum'&&selectedPlans.includes('premium'))lines.push('إذا تحتاج هذا الكتاب تحديداً، الخيارات المؤكدة هي Platinum إذا متاحة أو شراء الكتاب منفرد إذا له سعر.');
   if(/(?:اشترك|اشتري|اشتراك|شراء|سجل|ادفع|register|buy)/.test(m))lines.push('شوف الخيارات داخل '+link);
   return result('book','هلا بيك، '+lines.join('\n'),false,[detail,...pp]);
 }
 const cmp=/(?:فرق|مقارنه|شنو افضل|شنو الاحسن|difference|compare|which plan|افضل باقه)/i.test(m);
 if(cmp||(selectedPlans.length===2)){
   const p=count('premium'),q=count('platinum'), f=books.filter(b=>b.free_access);
   const lines=[f.length?'Free: '+f.length+' كتاب، '+fmt(sum(f))+' سؤال حسب الكتالوك.':'Free: ماكو كتب مجانية ظاهرة لهذا الاختصاص.'];
   for(const [key,bs] of [['premium',p],['platinum',q]])lines.push(availablePlan(key)?planName(key)+': '+bs.length+' كتاب، '+fmt(sum(bs))+' سؤال (تشمل المجاني).\n'+prices(key,term):planName(key)+': ماكو سعر اشتراك مؤكد لهذا الاختصاص.');
   lines.push('الكتب غير المشمولة تنشرى منفصلة إذا سعرها متوفر. إذا تكلي أي كتاب تحتاجه، أساعدك تختار الباقة المناسبة بدل ما تدفع أكثر من حاجتك.');
   return result('compare',lines.join('\n'),false,lines.slice(0,3));
 }
 if(/(?:شلون|كيف|how to|طريقة|طريقه)/i.test(m)&&/(?:تسجيل|اسجل|سجل|اشترك|اشتراك|ادفع|دفع|شراء|register|signup|pay|subscribe)/i.test(m))return result('signup','افتح '+link+' وسجل حسابك واختار اختصاصك. إذا متوفر محتوى مجاني تكدر تجربه، أو تختار باقتك أو الكتاب وتكمل الخطوات اللي تظهر داخل الموقع. إذا صادفت مشكلة بالدفع نراجعها ويا الدعم.',false,[link]);
 if(/(?:مجاني|بلاش|\bfree\b|تجرب|اجرب)/i.test(m)&&!selectedPlans.length){
   const f=books.filter(b=>b.free_access===true);
   return result('free',f.length?'إي متوفر محتوى مجاني:\n'+f.slice(0,12).map(b=>'• '+b.title.trim()+' ('+fmt(b.questions)+' سؤال)').join('\n')+(f.length>12?'\nوبقية العناوين بالموقع.':'')+'\nتگدر تسجل من '+link:'ما عندي كتاب مجاني مؤكد لهالاختصاص حالياً. خل نتأكد من الإدارة.',!f.length,f.map(b=>b.title.trim()));
 }
 if(/(?:اختصاصات|تخصصات|specialties|specialities)/i.test(m)&&Array.isArray(catalog.specialties))return result('specialties','الاختصاصات المتوفرة حسب الكتالوك:\n'+catalog.specialties.map(s=>'• '+s).join('\n'),false,catalog.specialties);
 if(/(?:كم سؤال|عدد الاسئله|عدد الكتب|كم كتاب|questions|books)/i.test(m)){
   const p=selectedPlans[0],bs=p?count(p):books;
   return result('catalog',(p?planName(p)+' حسب الكتب المشمولة حالياً':'الكتالوك الحالي للاختصاص')+': '+bs.length+' كتاب و'+fmt(sum(bs))+' سؤال.'+(p?'':' مو كلها ضمن اشتراك واحد.'),false,[bs.length+' كتاب، '+fmt(sum(bs))+' سؤال']);
 }
 if(/(?:شكد|اشكد|سعر|اسعار|اشتراك|باقه|باقات|premium|platinum|price|cost|plan|subscription)/i.test(m)||selectedPlans.length){
   const p=selectedPlans[0],r=prices(p,term);
   return result('price',r?'هاي أسعار '+catalog.speciality+' الحالية:\n'+r+'\nتگدر تشوف الباقات من '+link:'ماكو سعر معتمد ظاهر لهالباقة أو المدة. خل نتأكد من الإدارة.',!r,r?r.split('\n'):[]);
 }
 if(/(?:تسجيل|اسجل|سجل|ادفع|دفع|register|signup|pay)/i.test(m))return result('signup','افتح '+link+' وسجل حسابك واختار اختصاصك، ثم اختار الباقة أو الكتاب وراجع خيارات الدفع اللي يعرضها الموقع. إذا عندك مشكلة بالدفع نراجعها ويا الدعم.',false,[link]);
 if(/(?:محتوى|شنو موجود|شنو متوفر|نوع المحتوى|what content)/i.test(m))return result('content','متوفر بقسم '+catalog.speciality+' كتب وبنوك أسئلة؛ مجموع الكتالوك الحالي '+books.length+' كتاب و'+fmt(sum(books))+' سؤال. إذا تبحث عن عنوان محدد أو باقة، أگدر أوضحلك المتوفر بالضبط.',false,[books.length+' كتاب، '+fmt(sum(books))+' سؤال']);
 if(/^(هلا|سلام|السلام عليكم|مرحبا|hello|hi|هاي)[!.؟\s]*$/i.test(m))return result('greeting','هلا بيك 🌹 أني المساعد الآلي لكويزارد. تحب تعرف الأسعار، الكتب المتوفرة، لو شلون تسجل؟');
 return result('unknown','حتى أجاوبك بدقة، ممكن توضحلي شنو تحتاج: سعر اشتراك، اسم كتاب، لو مشكلة بالحساب؟ إذا ما لكيت جواب مؤكد نحولها للدعم البشري.',true);
}
