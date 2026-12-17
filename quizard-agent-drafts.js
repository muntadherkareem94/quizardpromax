export function draftReply(message,catalog) {
 const norm=s=>String(s||'').toLowerCase().normalize('NFKC').replace(/[\u064B-\u065F\u0670]/g,'').replace(/[أإآ]/g,'ا').replace(/ى/g,'ي').replace(/ة/g,'ه').replace(/\s+/g,' ').trim();
 const m=norm(message), books=catalog.books||[], rates=catalog.rates||[], link=catalog.speciality==='Clinical Pharmacy'?'https://quizardiq.com/clinical-pharmacy':'https://quizardiq.com/';
 const fmt=n=>Number(n).toLocaleString('en-US');
 const prices=(p)=>rates.filter(r=>!p||r.plan_slug===p).map(r=>`${r.plan_slug==='premium'?'Premium':'Platinum'} — ${r.months} أشهر: ${fmt(r.amount_iqd)} د.ع`).join('\n');
 const count=p=>books.filter(b=>b.free_access||b.tier==='premium'||(p==='platinum'&&b.tier==='platinum'));
 const sum=bs=>bs.reduce((n,b)=>n+Number(b.questions||0),0);
 const result=(intent,text,review=false)=>({intent,text,review});
 if(!m)return result('empty','اكتب رسالة حتى نختبر الرد.',true);
 if(/(باسورد|password|otp|رمز التحقق|بطاقتي|انخصم|خصموا|دفع مرتين|ما تفعل|ما تفعّل|refund|charged|payment failed|مشكله|مشكلة|استرجاع|احتيال|اختراق|خطا|error)/i.test(m))return result('support','هلا بيك دكتور، حتى نراجع المشكلة بدقة نحتاج نحولك للدعم البشري. لا ترسل كلمة المرور أو رمز التحقق أو بيانات البطاقة بالمحادثة.',true);
 if(/(خصم|تخفيض|مجانا كلها|عرض خاص|discount|coupon|كوبون)/i.test(m))return result('offer','هلا بيك دكتور، ما أگدر أؤكد خصم غير معتمد. هاي الأسعار الحالية:\n'+(prices()||'تحتاج تأكيد من الإدارة.')+'\nوتگدر تراجع الباقات من '+link,true);
 if(/(تجديد تلقائي|تجدد تلقائي|auto.?renew|recurring)/i.test(m))return result('renewal','التجديد التلقائي مو مفعّل حالياً. تگدر تجدد اشتراكك يدوياً بعد انتهاء المدة.');
 if(/(فيديو|video|محاضر|كورس|دوره|دورات|lecture)/i.test(m))return result('video','هسه أگدر أؤكدلك بنوك الأسئلة والاشتراكات المتوفرة. بالنسبة للمحاضرات الفيديوية خل نتأكد من الإدارة قبل ما نوعدك بتوفر كورس محدد.',true);
 const aliases=[[/\baccp\b|اي سي سي بي/,/accp/],[/pediatr|اطفال|بدياترك|بيدياترك/,/pediatr/],[/endocrin|غدد|اندوكرين/,/endocrin/],[/infectious|انتاني|انتانيه|انفكشن/,/infectious/],[/cardiol|قلبيه|القلب/,/cardio/],[/nephro|كلي|كلى/,/nephro/],[/pharmacotherapy|فارماكوثيرابي/,/pharmacotherapy/],[/lippincott|ليبنكوت/,/lippincott/],[/pulmonary|respiratory|تنفسي/,/pulmonary|respiratory/],[/oncology|اورام/,/oncology/]];
 let hits=books.filter(b=>norm(b.title).length>5&&m.includes(norm(b.title)));
 if(!hits.length){const a=aliases.find(([rx])=>rx.test(m));if(a)hits=books.filter(b=>a[1].test(norm(b.title)));}
 const year=m.match(/\b20\d{2}\b/);if(year&&hits.length)hits=hits.filter(b=>norm(b.title).includes(year[0]));
 if(hits.length){
 const lines=hits.map(b=>{const access=b.free_access?'مجاني':b.tier==='premium'?'ضمن Premium وPlatinum':b.tier==='platinum'?'ضمن Platinum':'غير مشمول بالباقات حسب الكتالوك';
 const single=[b.standalone_price_iqd>0&&b.standalone_duration_months>0?`${b.standalone_duration_months} أشهر ${fmt(b.standalone_price_iqd)} د.ع`:null,b.standalone_price_6m_iqd>0?`6 أشهر ${fmt(b.standalone_price_6m_iqd)} د.ع`:null,b.standalone_price_9m_iqd>0?`9 أشهر ${fmt(b.standalone_price_9m_iqd)} د.ع`:null].filter(Boolean);
 return `• ${b.title.trim()} — ${fmt(b.questions)} سؤال، ${access}${single.length?'؛ شراء منفصل: '+single.join(' / '):''}`;});
 return result('book','هلا بيك دكتور، هاي النتائج المتوفرة ضمن '+catalog.speciality+':\n'+lines.join('\n')+'\n'+link);
 }
 if(/(مجاني|بلاش|free|تجرب|اجرب)/i.test(m)){const free=books.filter(b=>b.free_access);return result('free',free.length?'أكيد دكتور، عدنا '+free.map(b=>`${b.title.trim()} (${fmt(b.questions)} سؤال)`).join('، ')+' مجاني. سجل من '+link:'ما عندي كتاب مجاني مؤكد لهالاختصاص حالياً. نراجع الإدارة.',!free.length);}
 if(/(فرق|مقارنه|مقارنة|شنو افضل|difference|compare)/i.test(m)){const p=count('premium'),q=count('platinum');return result('compare',`الفرق حسب الكتب المفتوحة حالياً:\nPremium: ${p.length} كتاب، ${fmt(sum(p))} سؤال (تشمل المجاني).\nPlatinum: ${q.length} كتاب، ${fmt(sum(q))} سؤال (تشمل المجاني).\nالكتب المنفصلة غير المشمولة تنشرى بشكل مستقل.\n${prices()}\n${link}`);}
 if(/(شكد|اشكد|سعر|اسعار|اشتراك|باقه|باقات|premium|platinum|price|cost|plan|subscription)/i.test(m)){const p=/platinum|بلاتين/.test(m)?'platinum':/premium|بريميوم/.test(m)?'premium':null;const r=prices(p);return result('price',r?'هلا بيك دكتور 🌹 هاي أسعار '+catalog.speciality+' الحالية:\n'+r+'\nتگدر تشترك من '+link:'ماكو سعر معتمد ظاهر لهالباقة، نراجع الإدارة.',!r);}
 if(/(شلون|كيف|تسجيل|اسجل|سجل|ادفع|دفع|register|signup|pay)/i.test(m))return result('signup','افتح '+link+' وسجل حسابك واختار اختصاصك. تگدر تجرب المحتوى المجاني إذا متوفر، أو تختار باقتك وتكمل الدفع من خلال بوابة القاصح داخل الموقع.');
 if(/(كم سؤال|عدد الاسئله|عدد الكتب|كم كتاب|questions|books)/i.test(m))return result('catalog',`الكتالوك الحالي للاختصاص يحتوي ${books.length} كتاب و${fmt(sum(books))} سؤال إجمالاً، مو كلها ضمن اشتراك واحد. تحب أوضحلك الفرق بين الباقات؟\n${link}`);
 if(/^(هلا|سلام|السلام عليكم|مرحبا|hello|hi|هاي)[!.؟\s]*$/i.test(m))return result('greeting','هلا بيك دكتور 🌹 أني المساعد الآلي لكويزارد. تحب تعرف الأسعار، الكتب المتوفرة، لو شلون تسجل؟');
 return result('unknown','حتى أجاوبك بدقة، ممكن توضحلي شنو تحتاج: سعر اشتراك، اسم كتاب، لو مشكلة بالحساب؟ إذا ما لكيت جواب مؤكد نحولها للدعم البشري.',true);
}
