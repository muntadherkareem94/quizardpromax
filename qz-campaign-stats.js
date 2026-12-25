// Quizard campaign counters. No user/session identifiers, fingerprinting, cookies, raw
// referrers, click IDs or third-party advertising calls. Counts are approximate events,
// not unique visitors. Use a public key without a logged-in user's bearer token.
import { SUPABASE_URL, SUPABASE_ANON_KEY } from './supabaseClient.js';
const path=location.pathname.replace(/\.html$/,'').replace(/\/$/,'');
const params=new URLSearchParams(location.search);
const speciality=params.get('speciality');
const campaign=path==='/radiology'?'radiology':path==='/clinical-pharmacy'?'clinical-pharmacy':
    path==='/signup'&&speciality==='Radiology'?'radiology':
    path==='/signup'&&speciality==='Clinical Pharmacy'?'clinical-pharmacy':null;
function sourceGroup(){
 const utm=(params.get('utm_source')||'').trim().toLowerCase();
 if(params.has('fbclid')||['facebook','fb','meta','instagram','ig','messenger'].includes(utm))return 'meta';
 if(params.has('gclid')||utm==='google')return 'google';
 if(utm)return 'other';
 try{
  const hostname=new URL(document.referrer).hostname.toLowerCase();
  if(hostname==='quizardiq.com'||hostname.endsWith('.quizardiq.com')||hostname==='quizardpromax.netlify.app')return 'internal';
  if(/(^|\.)(facebook\.com|instagram\.com|fb\.com|messenger\.com)$/.test(hostname))return 'meta';
  if(/(^|\.)google\.[a-z.]+$/.test(hostname))return 'google';
  return 'other';
 }catch{return 'direct';}
}
const sent=new Set();
function countEvent(event){
 if(!campaign||sent.has(event)||navigator.globalPrivacyControl===true)return;
 sent.add(event);
 // Non-blocking: the visit, navigation and checkout must work if analytics fails.
 void fetch(SUPABASE_URL+'/rest/v1/rpc/qz_record_campaign_stat',{
  method:'POST',headers:{'Content-Type':'application/json',apikey:SUPABASE_ANON_KEY,Authorization:'Bearer '+SUPABASE_ANON_KEY},
  credentials:'omit',referrerPolicy:'no-referrer',keepalive:true,
  body:JSON.stringify({p_campaign:campaign,p_source:sourceGroup(),p_event:event})
 }).catch(()=>{});
}
if(campaign){
 countEvent(path==='/signup'?'signup_form_view':'page_view');
 if(path!=='/signup')document.addEventListener('click',e=>{
  const link=e.target instanceof Element?e.target.closest('a[href]'):null;
  if(!link)return;
  if(link.hasAttribute('data-radio-plan')||link.hasAttribute('data-radio-book'))countEvent('offer_click');
  else {try{const to=new URL(link.href,location.href);if(to.origin===location.origin&&/^\/signup(?:\.html)?\/?$/.test(to.pathname))countEvent('signup_click');}catch{}}
 },{capture:true,passive:true});
}
