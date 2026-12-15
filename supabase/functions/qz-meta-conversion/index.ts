import {createClient} from 'npm:@supabase/supabase-js@2.48.0';
const origin='https://quizardiq.com';
const cors={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Headers':'authorization, apikey, x-client-info, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Cache-Control':'no-store','Vary':'Origin'};
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,'Content-Type':'application/json'}});
const hash=async(s:string)=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(s)))).map(x=>x.toString(16).padStart(2,'0')).join('');
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const recent=(value:string)=>{const t=Date.parse(value);return Number.isFinite(t)&&t<=Date.now()+60000&&t>=Date.now()-86400000;};
Deno.serve(async(req)=>{
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers:cors});
 if(req.method!=='POST')return json({error:'POST required'},405);
 if(req.headers.get('origin')!==origin)return json({error:'Official domain required'},403);
 // Disabled unless an administrator explicitly enables the Quizard dataset.
 const pixel=Deno.env.get('QZ_META_PIXEL_ID')||'';
 const token=Deno.env.get('QZ_META_CAPI_TOKEN')||'';
 if(Deno.env.get('QZ_META_ENABLED')!=='true'||!/^\d{5,24}$/.test(pixel)||!token)return json({status:'disabled'});
 try{
  const url=Deno.env.get('SUPABASE_URL'),anon=Deno.env.get('SUPABASE_ANON_KEY'),service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if(!url||!anon||!service)return json({status:'unavailable'},503);
  const bearer=req.headers.get('authorization')?.match(/^Bearer\s+([^\s]+)$/i)?.[1];
  if(!bearer)return json({error:'Authentication required'},401);
  const client=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}});
  const {data:{user},error:authError}=await client.auth.getUser(bearer);
  if(authError||!user)return json({error:'Invalid session'},401);
  const body=await req.json().catch(()=>({}));
  if(body.consent!==true)return json({status:'no_consent'});
  const name=body.event_name;
  if(!['CompleteRegistration','InitiateCheckout','Purchase'].includes(name))return json({error:'Unsupported event'},400);
  const db=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});
  let key=user.id,source='/signup.html',time=user.email_confirmed_at,custom:Record<string,unknown>|undefined;
  if(name==='CompleteRegistration'){
   if(!user.email_confirmed_at||!recent(user.created_at)||!recent(user.email_confirmed_at))return json({status:'ineligible'});
  }else{
   if(typeof body.request_id!=='string'||!uuid.test(body.request_id))return json({error:'Invalid order'},400);
   const {data:order,error}=await db.from('qz_card_checkouts').select('request_id,user_id,provider,alqaseh_environment,status,amount_iqd,currency,created_at,paid_at').eq('request_id',body.request_id).eq('user_id',user.id).maybeSingle();
   if(error)return json({status:'unavailable'},503);
   if(!order||order.provider!=='alqaseh'||order.alqaseh_environment!=='production'||order.currency!=='IQD'||!Number.isSafeInteger(order.amount_iqd)||order.amount_iqd<=0)return json({status:'ineligible'});
   if(name==='Purchase'&&order.status!=='paid')return json({status:'ineligible'});
   if(name==='InitiateCheckout'&&!['pending','paid'].includes(order.status))return json({status:'ineligible'});
   time=name==='Purchase'?order.paid_at:order.created_at;
   if(!time||!recent(time))return json({status:'ineligible'});
   key=order.request_id;source=name==='Purchase'?'/payment-result.html':'/store.html';custom={value:order.amount_iqd,currency:'IQD'};
  }
  const event_id=await hash('quizard-meta-v1:'+name+':'+key);
  const agent=req.headers.get('user-agent')?.slice(0,512);
  if(!agent||!user.email)return json({status:'ineligible'});
  const user_data:Record<string,unknown>={em:[await hash(user.email.trim().toLowerCase())],client_user_agent:agent};
  for(const field of ['fbp','fbc']){
   const v=body[field];
   if(typeof v==='string'&&/^fb\.\d{1,2}\.\d{10,16}\.[A-Za-z0-9_-]{1,250}$/.test(v))user_data[field]=v;
  }
  const ledger=db.from('qz_meta_event_delivery');
  const stamp=new Date().toISOString();
  const inserted=await ledger.insert({event_id,event_name:name,status:'sending',attempts:1,updated_at:stamp});
  let attempts=1;
  if(inserted.error){
   if(inserted.error.code!=='23505')return json({status:'unavailable'},503);
   const existing=await ledger.select('status,attempts,updated_at').eq('event_id',event_id).single();
   if(existing.error)return json({status:'unavailable'},503);
   const old=existing.data;
   if(old.status==='sent')return json({status:'already_sent'});
   if(old.attempts>=3||old.status==='sending'&&Date.now()-Date.parse(old.updated_at)<120000)return json({status:'not_retried'});
   attempts=old.attempts+1;
   const claimed=await ledger.update({status:'sending',attempts,updated_at:stamp}).eq('event_id',event_id).eq('attempts',old.attempts).eq('status',old.status).select('event_id').maybeSingle();
   if(claimed.error||!claimed.data)return json({status:'not_retried'});
  }
  let sent=false;
  try{
   const event={event_name:name,event_id,event_time:Math.floor(Date.parse(time!)/1000),action_source:'website',event_source_url:origin+source,user_data,...(custom?{custom_data:custom}:{})};
   const payload={data:[event],...(Deno.env.get('QZ_META_TEST_EVENT_CODE')?{test_event_code:Deno.env.get('QZ_META_TEST_EVENT_CODE')}:{})};
   const res=await fetch('https://graph.facebook.com/v25.0/'+pixel+'/events',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(payload),redirect:'error',signal:AbortSignal.timeout(8000)});
   const result=await res.json().catch(()=>null);
   sent=res.ok&&Number(result?.events_received)>0;
  }catch{}
  const final=await ledger.update({status:sent?'sent':'failed',updated_at:new Date().toISOString()}).eq('event_id',event_id).eq('attempts',attempts).eq('status','sending');
  if(final.error)return json({status:'unavailable'},503);
  return json({status:sent?'sent':'retryable'},sent?200:502);
 }catch{return json({status:'unavailable'},503);}
});
