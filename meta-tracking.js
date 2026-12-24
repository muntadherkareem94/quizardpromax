import {supabase, SUPABASE_URL, SUPABASE_ANON_KEY} from './supabaseClient.js';
import {META_PIXEL_ID} from './meta-config.js';
const KEY='qz_marketing_consent_v1', PENDING='qz_registration_pending_v1';
const configured=/^\d{5,24}$/.test(META_PIXEL_ID);
function read(key){try{return localStorage.getItem(key);}catch{return null;}}
function write(key,value){try{localStorage.setItem(key,value);}catch{}}
function remove(key){try{localStorage.removeItem(key);}catch{}}
const allowed=()=>configured&&read(KEY)==='yes'&&navigator.globalPrivacyControl!==true;
const cookie=name=>{try{return decodeURIComponent(document.cookie.split('; ').find(x=>x.startsWith(name+'='))?.slice(name.length+1)||'');}catch{return '';}}
function attribution(){
 if(!allowed())return {};
 const click=new URLSearchParams(location.search).get('fbclid');
 if(click&&/^[A-Za-z0-9_-]{1,250}$/.test(click))write('qz_meta_fbc','fb.1.'+Date.now()+'.'+click);
 const saved=read('qz_meta_fbc');
 const fresh=saved&&Date.now()-Number(saved.split('.')[2])<90*86400000?saved:'';
 return {fbp:cookie('_fbp'),fbc:cookie('_fbc')||fresh||''};
}
let loaded=false;
function pixelPageView(){
 if(!allowed()||loaded)return;
 const path=location.pathname;
 if(!['/','/index.html','/index','/signup.html','/signup','/clinical-pharmacy','/clinical-pharmacy/','/clinical-pharmacy.html','/radiology','/radiology/','/radiology.html'].includes(path)||location.hash)return;
 if([...new URLSearchParams(location.search).entries()].some(([k,v])=>!(/^(fbclid|utm_(source|medium|campaign|content|term|id))$/.test(k)&&/^[A-Za-z0-9_ .-]{1,250}$/.test(v))))return;
 try{const ref=new URL(document.referrer);if(ref.origin===location.origin&&(ref.search||ref.hash))return;}catch{}
 if(window.fbq)return; // Avoid interfering with another pixel integration.
 loaded=true;
 const q=function(...args){q.callMethod?q.callMethod.apply(q,args):q.queue.push(args);};
 q.push=q;q.loaded=true;q.version='2.0';q.queue=[];
 window.fbq=q;window._fbq=q;
 q('set','autoConfig',false,META_PIXEL_ID);
 q('init',META_PIXEL_ID);q('consent','grant');q('track','PageView');
 const script=document.createElement('script');script.async=true;script.src='https://connect.facebook.net/en_US/fbevents.js';document.head.append(script);
}
function choose(yes){
 write(KEY,yes?'yes':'no');
 if(yes){attribution();pixelPageView();}
 else{remove('qz_meta_fbc');remove(PENDING);if(loaded&&window.fbq)window.fbq('consent','revoke');for(const name of ['_fbp','_fbc'])for(const domain of ['', '; Domain=.quizardiq.com'])document.cookie=name+'=; Max-Age=0; Path=/; SameSite=Lax; Secure'+domain;}
}
function mount(){
 if(!configured||navigator.globalPrivacyControl===true||document.getElementById('qz-marketing-preferences'))return;
 const root=document.createElement('div');root.id='qz-marketing-preferences';
 const host=document.querySelector('footer')||document.querySelector('.qz-auth-language-card')||document.querySelector('main')||document.body;
 const inlineStyle='position:static;display:block;text-align:center;margin:12px auto;font:13px/1.45 system-ui;max-width:100%;color:inherit';
 const panelStyle='position:fixed;left:12px;bottom:max(12px,env(safe-area-inset-bottom));z-index:10000;font:14px/1.45 system-ui;color:#172e43;max-width:calc(100vw - 24px);text-align:start;margin:0';
 let decidedHere=false;
 const button=(label,fn)=>{const b=document.createElement('button');b.type='button';b.textContent=label;b.style.cssText='padding:8px 12px;border:1px solid #547080;background:#fff;color:#172e43;border-radius:6px;cursor:pointer';b.addEventListener('click',fn);return b;};
 const render=()=>{
  root.replaceChildren();
  if(read(KEY)!==null||decidedHere){
   root.style.cssText=inlineStyle;
   const link=button('Ad privacy / خصوصية الإعلان',()=>show());
   link.style.cssText='font:inherit;color:inherit;background:transparent;border:0;text-decoration:underline;padding:6px 8px;cursor:pointer';
   root.append(link);return;
  }
  show();
 };
 const show=()=>{
  root.replaceChildren();root.style.cssText=panelStyle;
  const panel=document.createElement('div');panel.setAttribute('role','region');panel.setAttribute('aria-label','Optional advertising preferences');
  panel.style.cssText='background:#fff;border:1px solid #bacbd3;border-radius:10px;padding:14px;max-width:390px;max-height:75vh;overflow:auto;box-shadow:0 4px 18px #0002;box-sizing:border-box';
  const p=document.createElement('p');p.textContent='Optional Meta ad measurement: visits, confirmed registrations, checkout and purchase value. We may share browser identifiers and a hashed email to measure ads. No quiz or learning data. Use Quizard normally if you decline.';
  const ar=document.createElement('p');ar.lang='ar';ar.dir='rtl';ar.textContent='قياس الإعلانات اختياري. نشارك مع Meta بيانات الزيارة والتسجيل والشراء وقيمته ومعرّفات المتصفح والبريد المشفّر بالتجزئة، دون نتائج الامتحانات. الرفض لا يؤثر على استخدام كويزارد.';
  const link=document.createElement('a');link.href='/quizard-info.html#privacy';link.textContent='Privacy policy';link.style.cssText='display:block;text-decoration:underline;margin:6px 0';
  const buttons=document.createElement('div');buttons.style.cssText='display:flex;gap:8px;flex-wrap:wrap';
  const save=yes=>{choose(yes);decidedHere=true;render();};
  buttons.append(button('Decline / رفض',()=>save(false)),button('Allow / موافق',()=>save(true)));
  if(read(KEY)!==null||decidedHere)buttons.append(button('Close / إغلاق',render));
  panel.append(p,ar,link,buttons);root.append(panel);
 };
 host.append(root);render();
 if(allowed()){attribution();pixelPageView();}
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',mount,{once:true});else mount();
export function noteRegistration(userId){if(allowed()&&typeof userId==='string')write(PENDING,JSON.stringify({id:userId,at:Date.now()}));}
async function send(name,requestId){
 if(!allowed())return 'disabled';
 try{
  const {data:{session}}=await supabase.auth.getSession();
  if(!session?.access_token||!allowed())return 'disabled';
  const res=await fetch(SUPABASE_URL+'/functions/v1/qz-meta-conversion',{method:'POST',headers:{'Content-Type':'application/json',apikey:SUPABASE_ANON_KEY,Authorization:'Bearer '+session.access_token},body:JSON.stringify({event_name:name,request_id:requestId,consent:true,...attribution()}),keepalive:true});
  const data=await res.json();return data.status||'unavailable';
 }catch{return 'unavailable';}
}
export async function trackRegistration(userId){
 if(!allowed())return;
 try{
  const pending=JSON.parse(read(PENDING)||'null');
  if(!pending||pending.id!==userId)return;
  if(Date.now()-pending.at>86400000){remove(PENDING);return;}
  const status=await send('CompleteRegistration');
  if(['sent','already_sent','ineligible'].includes(status))remove(PENDING);
 }catch{}
}
export function trackCheckout(requestId){if(!requestId||!allowed())return Promise.resolve();return Promise.race([send('InitiateCheckout',requestId),new Promise(resolve=>setTimeout(resolve,900))]);}
export function trackPurchase(requestId){if(requestId&&allowed())void send('Purchase',requestId);}
