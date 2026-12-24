// Campaign selection only; all payment amounts and access are validated by the existing subscription checkout.
import { supabase } from './supabaseClient.js';
const KEY = 'qz_radio_offer_intent_v1';
const isLanding = ['/radiology','/radiology/','/radiology.html'].includes(location.pathname);
const BOOK_IDS = new Set(["fae2bf8b-004a-4143-9b6a-a4656670e4c2","93c96627-9e8f-45f1-b8a8-78ea8a08858f","368f2e88-2acf-4607-a380-4190c98b1c33","1c0be3d3-3bd6-41de-8df5-91b1a2c68437","6dc1082f-819c-43cb-9ade-852490909c4a","b20d6f59-46b6-4e17-89ca-753e6c44709d","e5f2363a-585c-4b16-b811-0dfec7945808","168f9df6-5bad-4e20-b413-09e9c26a69c7"]);
let months = 3;
const validMonths = value => [3,6,12].includes(Number(value));
const validIntent = i => i && validMonths(i.months) && Date.now()-Number(i.createdAt)>=0 && Date.now()-Number(i.createdAt)<2*60*60*1000 && (['premium','platinum'].includes(i.plan)&&!i.book || BOOK_IDS.has(i.book)&&!i.plan);
function readIntent(){try{return JSON.parse(sessionStorage.getItem(KEY)||'null');}catch{return null;}}
function saveIntent(i){try{sessionStorage.setItem(KEY,JSON.stringify(i));}catch{}}
function clearIntent(){try{sessionStorage.removeItem(KEY);}catch{}}
function setMonths(n){
 if(!validMonths(n))return; months=Number(n);
 document.querySelectorAll('[data-radio-months]').forEach(b=>{const selected=Number(b.dataset.radioMonths)===months;b.classList.toggle('selected',selected);b.setAttribute('aria-pressed',String(selected));});
 document.querySelectorAll('.changing-price').forEach(el=>{const n=Number(el.getAttribute('data-price-'+months));if(Number.isFinite(n)&&n>0)el.textContent=n.toLocaleString('en-US');});
}
async function activeSpeciality(){
 const {data:{session},error}=await supabase.auth.getSession();
 if(error)throw error;
 if(!session?.user)return null;
 const {data,error:profileError}=await supabase.from('users').select('speciality').eq('id',session.user.id).single();
 if(profileError)throw profileError;
 return data?.speciality || '';
}
async function displayIntent(i){
 if(!validIntent(i))return;
 await import('./subscription-modal.js');
 if(typeof window.openSubscriptionModal!=='function')throw new Error('Subscription menu unavailable');
 clearIntent();
 if(i.book)await window.openSubscriptionModal(i.book,null,Number(i.months));
 else await window.openSubscriptionModal(null,i.plan,Number(i.months));
}
function message(ar,en){window.alert(document.documentElement.lang==='ar'?ar:en);}
if(isLanding){
 document.querySelectorAll('[data-radio-months]').forEach(b=>b.addEventListener('click',()=>setMonths(Number(b.dataset.radioMonths))));
 let busy=false;
 document.querySelectorAll('[data-radio-plan],[data-radio-book]').forEach(link=>link.addEventListener('click',async e=>{
  if(e.ctrlKey||e.metaKey||e.shiftKey||e.altKey)return;
  e.preventDefault();if(busy)return;busy=true;link.setAttribute('aria-busy','true');
  const intent={plan:link.dataset.radioPlan||null,book:link.dataset.radioBook||null,months,createdAt:Date.now()};
  if(!validIntent(intent)){busy=false;link.removeAttribute('aria-busy');return;}
  try{
   const speciality=await activeSpeciality();
   if(speciality===null){saveIntent(intent);location.assign(link.href);return;}
   if(speciality.trim()!=='Radiology'){clearIntent();message('هذه الباقات تخص اختصاص الأشعة. سجّل الدخول بحساب أشعة لاختيار الباقة.','These offers are for Radiology accounts. Sign in with a Radiology account to continue.');return;}
   await displayIntent(intent);
  }catch(e){console.warn('Radiology campaign selection:',e);message('تعذّر فتح نافذة الاشتراك. جرّب مرة أخرى من حساب الأشعة.','Could not open the subscription menu. Please try again from your Radiology account.');}
  finally{busy=false;link.removeAttribute('aria-busy');}
 }));
}else if(['/dashboard','/dashboard.html'].includes(location.pathname)){
 const i=readIntent(); if(!validIntent(i)){clearIntent();}
 else (async()=>{try{
  if(await activeSpeciality()==='Radiology')await displayIntent(i);
  else clearIntent();
 }catch(e){clearIntent();console.warn('Could not restore the Radiology offer:',e);}})();
}
