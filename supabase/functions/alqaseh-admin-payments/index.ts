import { createClient } from 'npm:@supabase/supabase-js@2';
const ORIGIN = 'https://quizardiq.com';
const cors = {'Access-Control-Allow-Origin':ORIGIN,'Access-Control-Allow-Headers':'authorization, apikey, x-client-info, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Content-Type':'application/json','Cache-Control':'no-store','Vary':'Origin'};
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:cors});
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function normalize(v:unknown){const s=String(v??'').replaceAll('-','').toLowerCase();return /^[0-9a-f]{32}$/.test(s)?s.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/,'$1-$2-$3-$4-$5'):null;}
const fields='request_id,user_id,book_id,kind,plan_slug,speciality,months,book_duration_months,amount_iqd,currency,status,provider,alqaseh_environment,provider_payment_id,created_at,paid_at';
const statuses=['prepared','revoked','failed','retried','succeeded','expired','duplicated','declined','unknown'];
const str=(v:unknown)=>typeof v==='string'?v.slice(0,250):null;
Deno.serve(async(req)=>{
 if(req.method==='OPTIONS')return new Response(null,{headers:cors});
 if(req.method!=='POST')return json({error:'Method not allowed'},405);
 if(req.headers.get('origin')!==ORIGIN)return json({error:'Official domain required'},403);
 try{
  const url=Deno.env.get('SUPABASE_URL')!, anon=Deno.env.get('SUPABASE_ANON_KEY')!, service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const token=(req.headers.get('authorization')??'').replace(/^Bearer\s+/i,'');
  if(!token)return json({error:'Sign in required'},401);
  const {data:{user},error:authError}=await createClient(url,anon).auth.getUser(token);
  if(authError||!user)return json({error:'Invalid session'},401);
  // Public profile roles are user-editable in the legacy app. Require a separate server-only allowlist.
  const allowed=(Deno.env.get('ALQASEH_REPORT_ADMIN_IDS')??'').split(',').map(s=>s.trim().toLowerCase()).filter(s=>UUID.test(s));
  if(!allowed.includes(user.id.toLowerCase()))return json({error:'Payment reporting access is not enabled for this account.'},403);
  const db=createClient(url,service);
  const profile=await db.from('users').select('role').eq('id',user.id).maybeSingle();
  if(profile.error||profile.data?.role!=='admin')return json({error:'Administrator required'},403);
  const input=await req.json().catch(()=>({}));
  const offset=Number(input.offset??0), limit=25;
  if(!Number.isSafeInteger(offset)||offset<0||offset>100000||offset%limit!==0)return json({error:'Invalid page'},400);
  const mode=input.mode==='local'?'local':'gateway';
  const filter=typeof input.status==='string'?input.status:'';
  const order=input.order_id?normalize(input.order_id):null;
  if(input.order_id&&!order)return json({error:'Invalid order reference'},400);
  const gross=await db.from('qz_card_checkouts').select('amount_iqd',{count:'exact'}).eq('provider','alqaseh').eq('alqaseh_environment','production').eq('status','paid').eq('currency','IQD').range(0,999);
  if(gross.error)throw new Error('Local summary unavailable');
  const summary={paid_count:gross.count,gross_iqd:gross.count===gross.data.length?gross.data.reduce((s,r)=>s+Number(r.amount_iqd),0):null};
  async function enrich(rows:any[]){
   const ids=[...new Set(rows.map(r=>r.user_id).filter(v=>UUID.test(v??'')))];
   const bookIds=[...new Set(rows.map(r=>r.book_id).filter(v=>typeof v==='string'&&v.length<=200))];
   const [users,books]=await Promise.all([ids.length?db.from('users').select('id,username').in('id',ids):Promise.resolve({data:[],error:null}),bookIds.length?db.from('books').select('id,title').in('id',bookIds):Promise.resolve({data:[],error:null})]);
   if(users.error||books.error)throw new Error('Local catalogue unavailable');
   const names=new Map((users.data??[]).map((u:any)=>[String(u.id),u.username]));
   const titles=new Map((books.data??[]).map((b:any)=>[String(b.id),b.title]));
   return rows.map(({user_id,book_id,...r})=>({...r,username:names.get(String(user_id))??null,product:titles.get(String(book_id))??r.plan_slug??r.kind}));
  }
  if(mode==='local'){
   let q=db.from('qz_card_checkouts').select(fields,{count:'exact'}).eq('provider','alqaseh').eq('alqaseh_environment','production').order('created_at',{ascending:false}).order('request_id',{ascending:false});
   if(order)q=q.eq('request_id',order);
   if(filter){if(!['created','pending','paid','failed'].includes(filter))return json({error:'Invalid status'},400);q=q.eq('status',filter);}
   const {data,error,count}=await q.range(offset,offset+limit-1);
   if(error)throw new Error('Local history unavailable');
   return json({mode,rows:await enrich(data??[]),summary,has_more:offset+limit<(count??0),count,offset});
  }
  const id=Deno.env.get('ALQASEH_PRODUCTION_CLIENT_ID'),secret=Deno.env.get('ALQASEH_PRODUCTION_CLIENT_SECRET');
  if(!id||!secret)return json({error:'Production credentials missing'},503);
  const params=new URLSearchParams({limit:String(limit),offset:String(offset),order_by:'desc',order_field:'created_at'});
  if(order)params.set('order_id',order.replaceAll('-',''));
  if(filter){if(!statuses.includes(filter))return json({error:'Invalid status'},400);params.set('payment_status',filter);}
  // Read only. Never return the raw gateway payload: it includes tokens/signatures.
  const response=await fetch('https://api.alqaseh.com/v1/egw/payments/history?'+params,{headers:{Authorization:'Basic '+btoa(id+':'+secret),Accept:'application/json'},redirect:'error',signal:AbortSignal.timeout(15000)});
  if(!response.ok){await response.body?.cancel();return json({error:'Al-Qaseh history unavailable (HTTP '+response.status+')'},502);}
  const raw=await response.json();
  if(!Array.isArray(raw))return json({error:'Unexpected gateway response'},502);
  const page=raw.slice(0,limit);
  const keys=[...new Set(page.map(v=>normalize(v?.order_id)).filter(Boolean))] as string[];
  let local:any[]=[];
  if(keys.length){const r=await db.from('qz_card_checkouts').select(fields).in('request_id',keys).eq('provider','alqaseh').eq('alqaseh_environment','production');if(r.error)throw new Error('Reconciliation unavailable');local=await enrich(r.data??[]);}
  const byId=new Map(local.map(v=>[v.request_id,v]));
  const rows=page.map(v=>{
   const l=byId.get(normalize(v?.order_id));
   const amount=Number(v?.amount);
   const p={order_id:str(v?.order_id),payment_id:str(v?.payment_id),amount:Number.isFinite(amount)?amount:null,currency:str(v?.currency),status:str(v?.payment_status),type:str(v?.transaction_type),created_at:str(v?.created_at),updated_at:str(v?.updated_at),rrn:str(v?.rrn),approval_code:str(v?.approval_code)};
   const same=!!l&&p.payment_id!==null&&p.payment_id===l.provider_payment_id&&p.amount===Number(l.amount_iqd)&&p.currency===l.currency;
   const consistency=!l?'not_in_quizard':!same?'mismatch':p.status==='succeeded'&&l.status==='paid'?'paid_match':p.status==='succeeded'?'needs_review':l.status==='paid'?'needs_review':'record_match';
   return {...p,local:l??null,reconciliation:consistency};
  });
  return json({mode,rows,summary,has_more:raw.length>=limit,offset,settlement_available:false});
 }catch(e){console.error('Payment report failed',e instanceof Error?e.name:'unknown');return json({error:'Unable to load payment report'},502);}
});