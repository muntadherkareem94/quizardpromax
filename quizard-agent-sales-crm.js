// Sales conversation workflow. Classification is a local suggestion only, based on explicit commercial words.
export const STAGES=Object.freeze({new:'غير مصنّفة',inquiry:'استفسار',interested:'مهتم',objection:'متردد / اعتراض',ready_to_buy:'يريد الاشتراك',payment_review:'مراجعة الدفع',won:'شراء مؤكّد إدارياً',closed_lost:'مغلقة بدون شراء',support:'دعم'});
export const PLANS=Object.freeze({unknown:'غير محددة',free:'Free',premium:'Premium',platinum:'Platinum',standalone:'كتاب منفرد'});
export const OBJECTIONS=Object.freeze({none:'لا يوجد',price:'السعر',coverage:'المحتوى أو شمول الكتب',payment:'طريقة الدفع',timing:'التوقيت',other:'أخرى'});
const norm=s=>String(s||'').normalize('NFKC').toLowerCase().replace(/[\u064B-\u065F\u0670\u0640]/g,'').replace(/[أإآ]/g,'ا').replace(/ى/g,'ي').replace(/ة/g,'ه').replace(/\s+/g,' ').trim();
const specialtyAliases=[
 ['Clinical Pharmacy',/صيدله سريريه|صيدله|فارما|pharmac|\baccp\b/],
 ['Anesthesiology',/تخدير|anesth/],['Cardiology',/قلب|قلبيه|cardiol/],
 ['General Surgery',/جراحه عامه|general surgery/],['Internal Medicine - General',/باطنيه|طب باطني|internal medicine/],
 ['Nephrology',/كلي|كلى|nephro/],['Neurosurgery',/جراحه اعصاب|neurosurg/],['Plastic Surgery',/جراحه تجميل|plastic surgery/],
 ['Psychiatry',/طب نفسي|نفسيه|psychiatr/],['Radiology',/اشعه|اشعاع|radiolog/],['Rheumatology',/روماتيزم|روماتولوج|rheumat/]
];
export function suggestSales(message,specialties=[]){
 const m=norm(message), result={stage:'new',plan_interest:'unknown',speciality:null,objection:'none',reason:'ماكو إشارة تجارية واضحة بآخر رسالة.'};
 if(!m||/quizard ai agent final webhook test/.test(m))return result;
 const plans=[['premium',/\bpremium\b|بريميوم|بريمم/],['platinum',/\bplatinum\b|بلاتين/],['free',/\bfree\b|مجاني|بلاش/],['standalone',/كتاب منفرد|كتاب واحد|اشتري الكتاب وحده|standalone/]].filter(([,rx])=>rx.test(m));
 if(plans.length===1)result.plan_interest=plans[0][0];
 const matched=specialties.filter(s=>norm(s).length>3&&(m.includes(norm(s))||specialtyAliases.some(([name,rx])=>s===name&&rx.test(m))));
 // "Neurosurgery" is more specific than general surgery, but ambiguous multiple matches are left for admin.
 if(matched.length===1)result.speciality=matched[0];
 const choose=(stage,reason,objection='none')=>({...result,stage,reason,objection});
 if(/(?:انخصم|خصموا|دفع مرتين|ما تفعل|ما تشتغل|ما تفتح|حسابي|نسيت|refund|payment failed|استرجاع|احتيال|اختراق|خطا|error|مشكله)/i.test(m))return choose('support','مشكلة في الحساب أو الدفع؛ تحتاج دعم بشري.',/دفع|انخصم|خصموا/.test(m)?'payment':'other');
 if(/(?:ما اريد|ما راح اشترك|مو مهتم|الغ الاشتراك|لا اريد|not interested|no thanks)/i.test(m))return choose('closed_lost','عبارة رفض واضحة؛ راجعها قبل إغلاق البيع.');
 if(/(?:دفعت|سددت|حولت المبلغ|كملت الدفع|وصل الدفع|تم الدفع|\bi paid\b|payment sent)/i.test(m)&&!/(?:ما دفعت|لم ادفع|ما حولت|ما سددت|ما كملت الدفع|not paid)/i.test(m))return choose('payment_review','يذكر أنه دفع؛ ليس إثبات شراء. لازم تتحقق من الدفع.','payment');
 if(/(?:غالي|غاليه|غاليين|ميزانيتي|خصم|تخفيض|ارخص|ما عندي فلوس|too expensive|discount)/i.test(m))return choose('objection','اعتراض واضح على السعر؛ وضّح البدائل المؤكدة بدون وعد بخصم.','price');
 if(/(?:يشمل لو|ما يشمل|شنو يشمل|هل يشمل|وشنو بيها|يحتوي على|محتويات الباقه)/i.test(m))return choose('inquiry','يسأل عن شمول المحتوى أو الكتب.','coverage');
 if(/(?:بعدين|بعد الامتحان|بعد الراتب|هسه ما اكدر|later|next month)/i.test(m))return choose('objection','يشير إلى تأجيل الشراء.','timing');
 if(/(?:اريد اشترك|راح اشترك|اشترك هسه|شلون اشترك|كيف اشترك|اريد اشتري|شلون ادفع|كيف ادفع|اريد ادفع|\bsubscribe now\b|\bbuy now\b|how to pay)/i.test(m))return choose('ready_to_buy','طلب خطوات الاشتراك أو الشراء؛ لا يعني أن الدفع تم.');
 if(/(?:شكد|اشكد|سعر|اسعار|كم سعر|كم الاشتراك|فرق الباقات|price|cost|شنو متوفر|اكو كتاب|موجود كتاب|هل يوجد)/i.test(m))return choose('inquiry','استفسار عن سعر أو محتوى متوفر.');
 if(/(?:مهتم|اريد اعرف|اريد الباقه|اريد كتاب|حاب اشوف|حاب اجرب|اكدر اجرب|interested)/i.test(m)||plans.length===1||matched.length===1)return choose('interested','أبدى اهتماماً بمنتج أو اختصاص.');
 return result;
}
const fmt=n=>Number(n||0).toLocaleString('en-US');
const date=v=>v?new Date(v).toLocaleString('ar-IQ',{dateStyle:'short',timeStyle:'short'}):'—';
const localDate=v=>{if(!v)return '';const d=new Date(v);if(!Number.isFinite(d.getTime()))return '';const pad=n=>String(n).padStart(2,'0');return d.getFullYear()+'-'+pad(d.getMonth()+1)+'-'+pad(d.getDate())+'T'+pad(d.getHours())+':'+pad(d.getMinutes());};
const el=(tag,cls,value)=>{const x=document.createElement(tag);if(cls)x.className=cls;if(value!==undefined)x.textContent=String(value);return x;};
const btn=(value,cls='qzc-btn')=>{const x=el('button',cls,value);x.type='button';return x;};
function options(select,values){select.replaceChildren();for(const [v,label] of Object.entries(values)){const o=el('option','',label);o.value=v;select.append(o);}}
async function req(supabase,name,args){const {data,error}=await supabase.rpc(name,args);if(error)throw error;return data;}
export function mountSalesBoard(root,{supabase,onOpen}){
 root.innerHTML=`<div class="qzc-head"><div><h2>متابعة المبيعات</h2><p class="qzc-sub">إحصائيات المحادثات المسجلة من الربط الحالي، بدون الاختبارات. الشراء يُحسب فقط بعد تأكيد الإدارة.</p></div><button type="button" class="qzc-btn qzc-refresh">تحديث المبيعات</button></div>
 <div class="qzc-metrics"><div><strong data-m="conversations">—</strong><span>الزبائن المحتملون</span></div><div><strong data-m="ready">—</strong><span>يريد اشتراك / مراجعة دفع</span></div><div><strong data-m="due">—</strong><span>متابعة مستحقة</span></div><div><strong data-m="won">—</strong><span>شراء مؤكّد إدارياً</span></div><div><strong data-m="rate">—</strong><span>نسبة التحويل من المحادثات</span></div></div>
 <details class="qzc-queue" open><summary>قائمة العملاء ومواعيد المتابعة</summary><div class="qzc-head qzc-queue-head"><label>تصفية المبيعات <select class="qzc-filter"></select></label><span class="qzc-sub qzc-total"></span></div><div class="qzc-stagebar"></div><div class="qzc-items"></div><div class="qzc-pager"><button type="button" class="qzc-btn qzc-prev">السابق</button><span class="qzc-sub qzc-page"></span><button type="button" class="qzc-btn qzc-next">التالي</button></div></details><p role="status" class="qzc-sub qzc-status"></p>`;
 const items=root.querySelector('.qzc-items'),status=root.querySelector('.qzc-status'),filter=root.querySelector('.qzc-filter'),bar=root.querySelector('.qzc-stagebar'),prev=root.querySelector('.qzc-prev'),next=root.querySelector('.qzc-next');
 const limit=20;let offset=0,seq=0,total=0;
 options(filter,{all:'كل الزبائن المحتملين',due:'المتابعات المستحقة',upcoming:'المتابعات القادمة',...STAGES,test:'محادثات الاختبار (مستبعدة)'});
 async function refresh(){
  const n=++seq;status.textContent='جارٍ قراءة حالة المبيعات...';prev.disabled=next.disabled=true;
  try{
   const d=await req(supabase,'qz_agent_sales_dashboard',{p_filter:filter.value,p_limit:limit,p_offset:offset});if(n!==seq)return;if(!d||!d.summary||!Array.isArray(d.items))throw Error('invalid');
   total=Number(d.total||0);if(offset>0&&!d.items.length){offset=Math.max(0,offset-limit);return refresh();}
   for(const k of ['conversations','ready','due','won'])root.querySelector('[data-m="'+k+'"]').textContent=fmt(d.summary[k]);
   root.querySelector('[data-m="rate"]').textContent=d.summary.conversations>0?(100*d.summary.won/d.summary.conversations).toFixed(1)+'%':'—';
   root.querySelector('.qzc-total').textContent=fmt(d.summary.test)+' محادثة اختبار مستبعدة من الإحصائيات';
   bar.replaceChildren();
   for(const [k,label] of Object.entries(STAGES)){const b=btn(label+' '+fmt(d.summary.stage_counts?.[k]),'qzc-chip'+(filter.value===k?' active':''));b.onclick=()=>{filter.value=k;offset=0;refresh();};bar.append(b);}
   items.replaceChildren();
   if(!d.items.length)items.append(el('p','qzc-empty',filter.value==='all'?'ماكو زبائن حقيقيين مسجلين إلى الآن. الاختبارات مستبعدة.':'لا توجد محادثات مطابقة.'));
   for(const l of d.items){
     const row=el('div','qzc-row'),main=el('div','qzc-rowmain'),name=el('strong','','محادثة • '+String(l.sender_id).slice(-6));
     const chips=el('div','qzc-tags');chips.append(el('span','qzc-chip',STAGES[l.stage]||'غير مصنّفة'));if(l.is_test)chips.append(el('span','qzc-chip qzc-test','اختبار'));if(l.due)chips.append(el('span','qzc-chip qzc-due','متابعة مستحقة'));if(!l.is_test&&Number.isInteger(l.priority_rank)){const level=l.priority_rank<=2?'أولوية عالية':l.priority_rank===3?'أولوية متوسطة':l.priority_rank>=6?'لا متابعة بيعية':'أولوية اعتيادية';chips.append(el('span','qzc-chip'+(l.priority_rank<=2?' qzc-due':''),level));}
     main.append(name,chips,el('div','qzc-sub',[l.speciality||'اختصاص غير محدد',PLANS[l.plan_interest]||'باقة غير محددة',l.follow_up_at?'متابعة: '+date(l.follow_up_at):'بدون موعد'].join(' · ')));
     const open=btn('فتح المحادثة');open.onclick=()=>onOpen(l.sender_id);row.append(main,open);items.append(row);
   }
   root.querySelector('.qzc-page').textContent=total?fmt(offset+1)+'–'+fmt(Math.min(total,offset+limit))+' من '+fmt(total):'0';prev.disabled=offset===0;next.disabled=offset+limit>=total;
   status.textContent='آخر تحديث: '+date(d.loaded_at)+' · المواعيد داخلية؛ لا توجد رسائل متابعة مجدولة.';
  }catch{if(n===seq){status.textContent='تعذر تحديث لوحة المبيعات. أعد المحاولة.';items.replaceChildren();for(const e of root.querySelectorAll('[data-m]'))e.textContent='—';bar.replaceChildren();root.querySelector('.qzc-total').textContent='';}}
 }
 filter.onchange=()=>{offset=0;refresh();};prev.onclick=()=>{offset=Math.max(0,offset-limit);refresh();};next.onclick=()=>{if(offset+limit<total){offset+=limit;refresh();}};
 root.querySelector('.qzc-refresh').onclick=refresh;
 return {refresh,clear:()=>{seq++;items.replaceChildren();bar.replaceChildren();for(const e of root.querySelectorAll('[data-m]'))e.textContent='—';}};
}
export function mountSalesEditor(root,{supabase,getSpecialties,getLatestMessage,onSaved}){
 root.innerHTML=`<details class="qzc-editor" open><summary>بيانات المبيعات <span class="qzc-leadbadge">—</span></summary>
 <p class="qzc-sub">صنّف اهتمام الزبون من المحادثة فقط. الاقتراح المحلي قابل للتعديل ولا يُحفظ أو يُرسل تلقائياً.</p>
 <form><div class="qzc-fields"><label>مرحلة البيع<select name="stage"></select></label><label>الاختصاص المهتم به<select name="speciality"></select></label><label>الباقة المهتم بها<select name="plan"></select></label><label>سبب التردد أو الاعتراض<select name="objection"></select></label><label>موعد المتابعة (بتوقيت جهازك)<input type="datetime-local" name="followup"></label><label class="qzc-check"><input type="checkbox" name="test"> محادثة اختبار — مستبعدة من أرقام المبيعات</label></div>
 <label class="qzc-check qzc-verify" hidden><input name="verified" type="checkbox"> تأكدت من الشراء/الدفع في النظام بشكل مستقل (ليس مجرد رسالة من الزبون).</label>
 <div class="qzc-actions"><button type="button" class="qzc-btn qzc-suggest">اقتراح التصنيف محلياً</button><button type="button" class="qzc-btn qzc-tomorrow">متابعة بعد يوم</button><button type="button" class="qzc-btn qzc-clear">إلغاء الموعد</button><button type="submit" class="qzc-btn qzc-primary">حفظ بيانات المبيعات</button><button type="button" class="qzc-btn qzc-reload">إعادة تحميل البيانات</button></div>
 <p class="qzc-sub qzc-suggestion" role="status"></p><p class="qzc-sub qzc-editorstatus" role="status"></p></form></details>`;
 const form=root.querySelector('form'),f=n=>form.elements.namedItem(n),status=root.querySelector('.qzc-editorstatus'),hint=root.querySelector('.qzc-suggestion'),badge=root.querySelector('.qzc-leadbadge'),submit=form.querySelector('button[type=submit]');
 let sender=null,record=null,seq=0,busy=false,available=false,base='',dirty=false,externalDisabled=false;
 options(f('stage'),STAGES);options(f('plan'),PLANS);options(f('objection'),OBJECTIONS);
 function scopeOptions(value){
   const choices={'':'غير محدد'};for(const s of getSpecialties())if(s)choices[s]=s;if(value&&!choices[value])choices[value]=value;options(f('speciality'),choices);f('speciality').value=value||'';
 }
 function values(){return {stage:f('stage').value,speciality:f('speciality').value||null,plan_interest:f('plan').value,objection:f('objection').value,follow_up_at:f('followup').value||'',is_test:f('test').checked};}
 function sync(){
   const closed=['won','closed_lost'].includes(f('stage').value),won=f('stage').value==='won';if(closed)f('followup').value='';
   root.querySelector('.qzc-verify').hidden=!won;if(!won)f('verified').checked=false;
   dirty=!!record&&JSON.stringify(values())!==base;const disabled=busy||!available||externalDisabled;
   for(const x of form.elements)x.disabled=disabled;
   f('followup').disabled=disabled||closed;root.querySelector('.qzc-tomorrow').disabled=disabled||closed;root.querySelector('.qzc-clear').disabled=disabled||closed||!f('followup').value;
   submit.disabled=disabled||!dirty||(won&&!f('verified').checked);
   root.querySelector('.qzc-reload').disabled=busy||externalDisabled||!sender;
   badge.textContent=(dirty?'تعديلات غير محفوظة':record?STAGES[record.stage]||'غير مصنّفة':'—')+(record?.is_test?' · اختبار':'');
 }
 function apply(r){
   record=r;f('stage').value=r.stage||'new';scopeOptions(r.speciality);f('plan').value=r.plan_interest||'unknown';f('objection').value=r.objection||'none';f('followup').value=localDate(r.follow_up_at);f('test').checked=!!r.is_test;f('verified').checked=false;base=JSON.stringify(values());dirty=false;hint.textContent='';sync();
 }
 async function load(id,force=false){
   if(id===sender&&dirty&&!force)return;
   sender=id;record=null;available=false;dirty=false;const n=++seq;status.textContent='جارٍ تحميل بيانات المبيعات...';hint.textContent='';sync();
   try{const r=await req(supabase,'qz_agent_sales_get',{p_sender:id});if(n!==seq)return;available=true;apply(r);status.textContent='البيانات الحالية محفوظة.';}
   catch{if(n===seq){status.textContent='تعذر تحميل بيانات البيع. اضغط إعادة تحميل البيانات.';sync();}}
 }
 form.addEventListener('input',sync);form.addEventListener('change',sync);
 root.querySelector('.qzc-suggest').onclick=()=>{
  if(!available||busy)return;if(['won','closed_lost'].includes(f('stage').value)){hint.textContent='المحادثة مغلقة أو مؤكدة. غيّر مرحلتها يدوياً إذا تحتاج.';return;}
  const s=suggestSales(getLatestMessage(),getSpecialties());
  if(s.stage!=='new'){f('stage').value=s.stage;f('objection').value=s.objection;}
  if(s.speciality){scopeOptions(s.speciality);}
  if(s.plan_interest!=='unknown')f('plan').value=s.plan_interest;
  hint.textContent=s.reason+' الاقتراح مو محفوظ؛ راجعه ثم اضغط حفظ.';sync();
 };
 root.querySelector('.qzc-tomorrow').onclick=()=>{f('followup').value=localDate(Date.now()+86400000);sync();};
 root.querySelector('.qzc-clear').onclick=()=>{f('followup').value='';sync();};
 root.querySelector('.qzc-reload').onclick=()=>{if(!dirty||confirm('تريد تستبدل تعديلات المبيعات غير المحفوظة؟'))load(sender,true);};
 form.onsubmit=async ev=>{
   ev.preventDefault();if(submit.disabled||!record||!sender)return;const id=sender,n=seq,v=values();
   if(v.stage==='won'&&!f('verified').checked){status.textContent='لازم تأكد الشراء بشكل مستقل.';return;}
   if(v.is_test!==!!record.is_test&&!confirm(v.is_test?'تمييز المحادثة كاختبار واستبعادها من الإحصائيات؟':'إلغاء علامة الاختبار وإدراج المحادثة في إحصائيات المبيعات؟'))return;
   const args={p_sender:id,p_revision:record.revision||null,p_stage:v.stage,p_speciality:v.speciality,p_plan:v.plan_interest,p_objection:v.objection,p_follow_up:v.follow_up_at?new Date(v.follow_up_at).toISOString():null,p_is_test:v.is_test,p_verified:f('verified').checked};
   busy=true;status.textContent='جارٍ حفظ بيانات المبيعات...';sync();
   try{const d=await req(supabase,'qz_agent_sales_save',args);if(n!==seq||id!==sender)return;if(!d?.ok){status.textContent='البيانات تغيّرت من جلسة ثانية؛ أعد تحميلها قبل التعديل.';return;}apply(d.lead);status.textContent='تم حفظ بيانات المبيعات والمراجعة الداخلية. لم تُرسل أي رسالة.';onSaved?.();}
   catch{if(n===seq)status.textContent='تعذر حفظ البيانات. تحقق من الاختصاص والموعد والتأكيد ثم حاول مجدداً.';}
   finally{busy=false;sync();}
 };
 sync();return {load,getSaved:()=>record?{...record}:null,applyCoach:proposal=>{
 if(!available||busy||externalDisabled||!record)return false;
 if(['won','closed_lost'].includes(f('stage').value))return false;
 if(proposal.stage&&proposal.stage!=='new'&&Object.hasOwn(STAGES,proposal.stage)){f('stage').value=proposal.stage;f('objection').value=proposal.objection&&Object.hasOwn(OBJECTIONS,proposal.objection)?proposal.objection:(proposal.stage==='payment_review'?'payment':proposal.stage==='objection'?'price':'none');}
 if(proposal.speciality&&getSpecialties().includes(proposal.speciality))scopeOptions(proposal.speciality);
 if(proposal.plan&&proposal.plan!=='unknown'&&Object.hasOwn(PLANS,proposal.plan))f('plan').value=proposal.plan;
 hint.textContent='تم نقل اقتراح الموظف إلى الحقول؛ راجعه واحفظه يدوياً.';sync();return true;
},isDirty:()=>dirty,isBusy:()=>busy,setDisabled:v=>{externalDisabled=!!v;sync();},clear:()=>{seq++;sender=null;record=null;available=false;dirty=false;scopeOptions(null);form.reset();hint.textContent='';status.textContent='';sync();}};
}
