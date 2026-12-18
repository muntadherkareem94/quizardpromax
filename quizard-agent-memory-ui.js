import { canUseMemory, findApprovedMemory, validateMemory } from './quizard-agent-memory-rules.js';
const codes={
 MEMORY_INVALID:'راجع السؤال والرد والصيغ البديلة.',
 MEMORY_UNSAFE:'الذاكرة للأسئلة العامة فقط: احذف الأرقام والأسعار والروابط وبيانات الاتصال والدفع أو الحسابات. راجع أيضاً أي معلومات شخصية.',
 MEMORY_DUPLICATE_VARIANT:'أكو صيغة مكررة داخل السؤال والصيغ البديلة.',
 MEMORY_DUPLICATE:'هذا السؤال أو إحدى صيغه موجودة بالذاكرة المعتمدة. عدّل الرد الموجود بدل تكراره.',
 MEMORY_REVIEW_REQUIRED:'لازم تعتمد النص المنقّح أولاً.',
 MEMORY_INVALID_SCOPE:'الاختصاص المختار غير متاح.',
 MEMORY_CONFLICT:'السجل تغيّر من جلسة ثانية. حدّث الذاكرة وراجع النسخة الحالية.',
 MEMORY_CAPACITY:'وصل هذا القسم للحد الحالي للذاكرة. أرشف الأسئلة القديمة أولاً.',
 MEMORY_UNAVAILABLE:'تعذر الوصول للذاكرة. لم يتم تأكيد حفظ التغيير.'
};
export async function memoryRequest(supabase,body){
 const {data,error}=await supabase.functions.invoke('qz-agent-ai-draft',{body});
 if(error)throw Error('MEMORY_UNAVAILABLE');
 if(!data?.ok)throw Error(data?.code||'MEMORY_UNAVAILABLE');
 return data;
}
export async function memoryDraft(supabase,message,grounded,speciality){
 if(!canUseMemory(message,grounded.intent))return null;
 try{const d=await memoryRequest(supabase,{action:'memory_list',speciality});return findApprovedMemory(message,d.entries,grounded.intent,speciality);}catch{return null;}
}
const txt=(tag,value,cls)=>{const e=document.createElement(tag);e.textContent=value;if(cls)e.className=cls;return e;};
const btn=(label,cls)=>{const e=txt('button',label,cls);e.type='button';return e;};
const formMarkup=`<form class="qzm-form">
<label>نطاق المعرفة<select name="scope"></select></label>
<label>سؤال عام بدون أسماء أو بيانات شخصية<input name="question" maxlength="240" required placeholder="مثلاً: شنو كويزارد؟"></label>
<label>صيغ بديلة (اختيارية، كل صيغة بسطر)<textarea name="aliases" rows="3" maxlength="1500" placeholder="شنو هو كويزارد"></textarea></label>
<label>الرد العام المعتمد<textarea name="answer" rows="4" maxlength="1200" required placeholder="اكتب الجواب اللي تريد الموظف يتعلمه"></textarea></label>
<label class="qzm-consent"><input name="reviewed" type="checkbox" required> راجعت السؤال والرد؛ خاليان من بيانات الزبائن، الأسعار المتغيرة، والوعود غير المعتمدة.</label>
<div class="qzm-actions"><button type="submit" class="qzm-primary">اعتماد وحفظ بالذاكرة</button><button type="button" class="qzm-secondary qzm-cancel">إلغاء</button></div>
<p class="qzm-status" role="status"></p></form>`;
function mountForm(root,{supabase,getSpecialty,onSaved,onCancel}){
 root.innerHTML=formMarkup;const form=root.querySelector('form'),e=n=>form.elements.namedItem(n),status=root.querySelector('.qzm-status'),submit=form.querySelector('button[type=submit]');
 let edit=null,busy=false;
 const setStatus=(s,error=false)=>{status.textContent=s;status.classList.toggle('qzm-error',error);};
 function setScopes(scope){
   const current=getSpecialty(), select=e('scope');select.replaceChildren();
   const opts=[['*','جميع الاختصاصات'],[current,current]];if(scope&&scope!=='*'&&scope!==current)opts.push([scope,scope]);
   for(const [v,label] of opts){if(!v)continue;const o=txt('option',label);o.value=v;select.append(o);}
   select.value=scope||current||'*';
 }
 function reset(entry=null,draft=''){
   edit=entry;form.reset();setScopes(entry?.scope||getSpecialty());e('question').value=entry?.question||'';e('aliases').value=(entry?.aliases||[]).join('\n');e('answer').value=entry?.answer||draft;e('reviewed').checked=false;setStatus(entry?'تعديل سجل محفوظ؛ لن يتغير قبل الاعتماد مجدداً.':'');
   submit.textContent=entry?'اعتماد التعديل وحفظه':'اعتماد وحفظ بالذاكرة';
 }
 form.addEventListener('submit',async ev=>{
   ev.preventDefault();if(busy)return;
   const body={action:'memory_save',scope:e('scope').value,question:e('question').value,aliases:e('aliases').value.split(/\r?\n/).map(x=>x.trim()).filter(Boolean),answer:e('answer').value,reviewed:e('reviewed').checked};
   if(!body.reviewed){setStatus(codes.MEMORY_REVIEW_REQUIRED,true);return;}
   const v=validateMemory(body);if(!v.ok){setStatus(codes[v.code]||codes.MEMORY_INVALID,true);return;}
   if(edit){body.id=edit.id;body.revision=edit.revision;}
   busy=true;for(const f of form.elements)f.disabled=true;setStatus('جارٍ حفظ المعرفة المعتمدة...');
   try{const saved=await memoryRequest(supabase,body);reset();setStatus('تم حفظ الرد المعتمد في ذاكرة الموظف.');await onSaved?.(saved.entry);}
   catch(err){setStatus(codes[err?.message]||codes.MEMORY_UNAVAILABLE,true);}
   finally{busy=false;for(const f of form.elements)f.disabled=false;}
 });
 root.querySelector('.qzm-cancel').onclick=()=>{if(busy)return;reset();onCancel?.();};
 reset();return {reset,form,setStatus};
}
export function mountMemoryManager(root,{supabase,getSpecialty,getTestReply,onTest}){
 root.innerHTML=`<div class="qzm-heading"><div><h2>ذاكرة الموظف المعتمدة</h2><p class="sub">احفظ الأسئلة المتكررة والردود اللي تصححها. يتذكر السؤال وصيغه المعتمدة، بدون استهلاك Gemini. الكتالوك الحي يبقى المرجع للأسعار والأرقام.</p></div><div class="qzm-actions"><button type="button" class="qzm-secondary qzm-reload">تحديث الذاكرة</button><button type="button" class="qzm-primary qzm-new">إضافة معرفة</button></div></div>
 <div class="qzm-editor" hidden></div><p class="qzm-liststatus qzm-status" role="status"></p><div class="qzm-list"></div>`;
 const editor=root.querySelector('.qzm-editor'),list=root.querySelector('.qzm-list'),status=root.querySelector('.qzm-liststatus');
 let seq=0;
 const ctrl=mountForm(editor,{supabase,getSpecialty,onSaved:async()=>{editor.hidden=true;await refresh('تم حفظ المعرفة واعتمادها.');},onCancel:()=>{editor.hidden=true;}});
 function render(entries){
   list.replaceChildren();
   if(!entries.length){list.append(txt('p','لا توجد معرفة محفوظة بعد. أضف جواباً عاماً أو احفظ مسودة مصحّحة من Inbox.','sub'));return;}
   for(const item of entries){
      const card=txt('article','','qzm-entry'),head=txt('div','','qzm-heading'),title=txt('strong',item.question),pill=txt('span',(item.enabled?'معتمد':'مؤرشف')+' · '+(item.scope==='*'?'كل الاختصاصات':item.scope),'qzm-pill');
      head.append(title,pill);card.append(head,txt('p',item.answer,'qzm-answer'));
      if(item.aliases?.length)card.append(txt('p','صيغ بديلة: '+item.aliases.join(' | '),'sub'));
      const actions=txt('div','','qzm-actions');
      const edit=btn(item.enabled?'تعديل واعتماد':'استعادة وتعديل','qzm-secondary');edit.onclick=()=>{ctrl.reset(item);editor.hidden=false;editor.scrollIntoView({block:'nearest'});};actions.append(edit);
      if(item.enabled){const test=btn('اختبار الجواب','qzm-secondary');test.onclick=()=>onTest?.(item.question);actions.append(test);const archive=btn('أرشفة','qzm-secondary');archive.onclick=async()=>{if(!confirm('أرشفة هذا الرد؟ لن يستخدمه الموظف، وتقدر تستعيده لاحقاً.'))return;archive.disabled=true;try{await memoryRequest(supabase,{action:'memory_archive',id:item.id,revision:item.revision});await refresh('تمت الأرشفة.');}catch(e){status.textContent=codes[e?.message]||codes.MEMORY_UNAVAILABLE;}finally{archive.disabled=false;}};actions.append(archive);}
      card.append(actions);list.append(card);
   }
 }
 async function refresh(prefix=''){
   const n=++seq,scope=getSpecialty();if(!scope)return;
   status.textContent='جارٍ قراءة الذاكرة...';list.replaceChildren();
   try{const d=await memoryRequest(supabase,{action:'memory_list',speciality:scope,include_archived:true});if(n!==seq)return;const es=d.entries||[];status.textContent=(prefix?prefix+' · ':'')+(es.filter(e=>e.enabled).length)+' رد معتمد · '+es.filter(e=>!e.enabled).length+' مؤرشف (الاختصاص الحالي + العامة).';render(es);}
   catch(e){if(n===seq)status.textContent=codes[e?.message]||codes.MEMORY_UNAVAILABLE;}
 }
 root.querySelector('.qzm-new').onclick=()=>{ctrl.reset();editor.hidden=false;editor.scrollIntoView({block:'nearest'});};
 root.querySelector('.qzm-reload').onclick=()=>refresh();
 return {refresh,reset:()=>{ctrl.reset();editor.hidden=true;},openWithReply:()=>{ctrl.reset(null,getTestReply?.()||'');editor.hidden=false;editor.scrollIntoView({block:'nearest'});}};
}
export function mountMemoryCapture(root,{supabase,getSpecialty,getDraft,onSaved}){
 root.innerHTML=`<button type="button" class="qzm-secondary qzm-open" disabled>حفظ الرد المعتمد كمعرفة</button><div class="qzm-editor" hidden><p class="note">أعد صياغة السؤال بشكل عام؛ لا تُنسخ رسالة الطالب ولا يُحفظ معرّف المحادثة. راجع الرد واحذف أي معلومات شخصية أو أرقام أو أسعار قبل الحفظ.</p><div class="qzm-inner"></div></div>`;
 const open=root.querySelector('.qzm-open'),editor=root.querySelector('.qzm-editor');let draftToken='';
 const ctrl=mountForm(root.querySelector('.qzm-inner'),{supabase,getSpecialty,onSaved:async()=>{editor.hidden=true;onSaved?.();},onCancel:()=>{editor.hidden=true;}});
 open.onclick=()=>{const draft=getDraft();if(!draft)return;draftToken=draft;ctrl.reset(null,draft);editor.hidden=false;};
 return {setEnabled:enabled=>{open.disabled=!enabled;if(!enabled||draftToken&&getDraft()!==draftToken){editor.hidden=true;draftToken='';}},reset:()=>{editor.hidden=true;draftToken='';ctrl.reset();}};
}
