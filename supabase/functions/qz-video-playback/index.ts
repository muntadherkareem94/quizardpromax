import { createClient } from 'npm:@supabase/supabase-js@2.48.0';
const origin='https://quizardiq.com';
const cors={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Headers':'authorization, apikey, x-client-info, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Cache-Control':'no-store','Vary':'Origin'};
const json=(value:unknown,status=200)=>new Response(JSON.stringify(value),{status,headers:{...cors,'Content-Type':'application/json'}});
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
Deno.serve(async(req)=>{
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers:cors});
 if(req.method!=='POST')return json({error:'POST required'},405);
 if(req.headers.get('origin')!==origin)return json({error:'Official domain required'},403);
 try{
  const url=Deno.env.get('SUPABASE_URL'),anon=Deno.env.get('SUPABASE_ANON_KEY'),secret=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if(!url||!anon||!secret)return json({error:'Service unavailable'},503);
  const token=req.headers.get('authorization')?.match(/^Bearer\s+([^\s]+)$/i)?.[1];
  if(!token)return json({error:'Authentication required'},401);
  const client=createClient(url,anon,{global:{headers:{Authorization:'Bearer '+token}},auth:{persistSession:false,autoRefreshToken:false}});
  const {data:{user},error:authError}=await client.auth.getUser(token);
  if(authError||!user)return json({error:'Invalid session'},401);
  const body=await req.json().catch(()=>({}));
  if(typeof body.lesson_id!=='string'||!uuid.test(body.lesson_id))return json({error:'Invalid lesson'},400);
  const {data:lesson,error}=await client.from('video_lessons').select('id,course_id,video_url').eq('id',body.lesson_id).maybeSingle();
  if(error||!lesson)return json({error:'Lesson unavailable'},403);
  const access=await client.rpc('check_video_course_access',{p_course_id:lesson.course_id});
  if(access.error||access.data!==true)return json({error:'Course access required'},403);
  const base=new URL(url);
  const media=new URL(lesson.video_url);
  const prefix='/storage/v1/object/public/course_videos/';
  if(media.origin!==base.origin||!media.pathname.startsWith(prefix)||media.username||media.password||media.search||media.hash)return json({error:'Video source not supported'},409);
  const path=decodeURIComponent(media.pathname.slice(prefix.length));
  if(!path||path.split('/').some(s=>!s||s==='.'||s==='..')||path.includes('\\'))return json({error:'Invalid video source'},409);
  const admin=createClient(url,secret,{auth:{persistSession:false,autoRefreshToken:false}});
  const {data,error:signError}=await admin.storage.from('course_videos').createSignedUrl(path,7200);
  if(signError||!data?.signedUrl)return json({error:'Video temporarily unavailable'},503);
  return json({signed_url:data.signedUrl,expires_in:7200});
 }catch{return json({error:'Unable to authorize playback'},500);}
});
