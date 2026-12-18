CREATE OR REPLACE FUNCTION public.qz_agent_auto_context_rule(p_history text[], p_latest text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE msgs text[]; msg text; k text; anchor text; scope text; specialty text; last_rule text; r jsonb; probe jsonb; candidate text; m text[]; j integer; total integer; contextual boolean;
 denied CONSTANT jsonb:=jsonb_build_object('eligible',false,'reason','context_unresolved','context_used',false);
BEGIN
 IF current_user NOT IN ('service_role','postgres') AND (auth.uid() IS NULL OR NOT public.qz_is_super_admin()) THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_latest IS NULL OR char_length(p_latest)>160 OR btrim(p_latest)='' OR cardinality(coalesce(p_history,ARRAY[]::text[]))>4 THEN RETURN denied; END IF;
 msgs:=array_append(coalesce(p_history,ARRAY[]::text[]),p_latest);total:=cardinality(msgs);
 FOR j IN 1..total LOOP
   msg:=msgs[j];candidate:=NULL;contextual:=false;
   IF msg IS NULL OR char_length(msg)>160 OR btrim(msg)='' THEN
     anchor:=NULL;scope:=NULL;specialty:=NULL;last_rule:=NULL;
     IF j=total THEN RETURN denied; END IF; CONTINUE;
   END IF;
   k:=public.qz_agent_auto_norm(msg);
   r:=public.qz_agent_auto_rule(msg);
   -- Whole explicit questions have priority; successful catalog calls return exact subject metadata.
   IF coalesce((r->>'eligible')::boolean,false) THEN
     anchor:=r->>'context_subject';scope:=r->>'context_scope';specialty:=r->>'context_speciality';last_rule:=r->>'rule';
     IF j=total THEN RETURN r||jsonb_build_object('context_used',false,'advisory_only',true); END IF;
     CONTINUE;
   END IF;
   -- No arbitrary keyword extraction. Resolve only complete, allowlisted follow-up phrases.
   IF anchor IS NOT NULL THEN
     IF k IN ('شكد سعره','وشكد سعره','شكد سعرها','وشكد سعرها','كم سعره','كم سعرها','بكم','وبكم','شكد','شكد السعر','وشكد السعر','شكد اشتراكه','شكد الاشتراك','كم يكلف','how much','how much is it','price') THEN
       candidate:='شكد سعر '||anchor;
     ELSIF k IN ('كم سؤال بيه','كم سؤال بيها','كم سؤال','وشكد سؤال','شكد سؤال بيه','عدد الاسئله','كم عدد الاسئله','كم سوال بيه','how many questions') THEN
       candidate:='كم سؤال '||anchor;
     ELSIF k IN ('شنو يشمل','شنو تشمل','شنو محتواه','شنو محتواها','شنو المحتوى','شنو الكتب','كم كتاب','what does it include') THEN
       candidate:='شنو يشمل '||anchor;
     ELSIF scope='book' THEN
       m:=regexp_match(k,'^(و *)?(هل )?(هو |هي )?(ضمن |مشمول ب ?|مشمول بال ?|موجود ب ?|موجود بال ?)(premium|platinum|بريميوم|البريميوم|بريمم|بلاتين|البلاتين|بلاتينيوم|البلاتينيوم)$');
       IF m IS NOT NULL THEN candidate:='هل '||anchor||' ضمن '||m[5]; END IF;
     END IF;
     IF candidate IS NULL AND last_rule IN ('book_price','plan_price') THEN
       m:=regexp_match(k,'^(و *)?(لمده |مده )?(3 اشهر|3 شهور|3 شهر|ثلاث اشهر|ثلاثه اشهر|ثلاث شهور|3 months|6 اشهر|6 شهور|6 شهر|سته اشهر|ست اشهر|ست شهور|نص سنه|6 months|9 اشهر|9 شهور|9 شهر|تسع اشهر|تسعه اشهر|9 months|12 اشهر|12 شهور|12 شهر|سنه|عام كامل|12 months|one year)$');
       IF m IS NOT NULL THEN candidate:='شكد سعر '||anchor||' '||m[3]; END IF;
     END IF;
     IF candidate IS NULL AND scope='plan' AND specialty IS NOT NULL THEN
       m:=regexp_match(k,'^(و *)?(premium|platinum|بريميوم|البريميوم|بريمم|بلاتين|البلاتين|بلاتينيوم|البلاتينيوم)$');
       IF m IS NOT NULL AND last_rule IN ('plan_price','plan_content') THEN
         candidate:=CASE WHEN last_rule='plan_price' THEN 'شكد سعر ' ELSE 'شنو يشمل ' END||m[2]||' '||specialty;
       END IF;
     END IF;
   END IF;
   IF candidate IS NOT NULL THEN
     r:=public.qz_agent_auto_rule(candidate);
     IF coalesce((r->>'eligible')::boolean,false) AND r->>'context_scope' IS NOT NULL THEN
       anchor:=r->>'context_subject';scope:=r->>'context_scope';specialty:=r->>'context_speciality';last_rule:=r->>'rule';
       IF j=total THEN RETURN r||jsonb_build_object('context_used',true,'advisory_only',true,'reason','context_catalog_rule'); END IF;
       CONTINUE;
     END IF;
     IF j=total THEN RETURN r||jsonb_build_object('context_used',true,'advisory_only',true); END IF;
   END IF;
   -- A bare exact title or explicit plan + specialty can establish context, but never sends a reply by itself.
   probe:=public.qz_agent_auto_rule('كم سؤال '||k);
   IF NOT coalesce((probe->>'eligible')::boolean,false) THEN
     probe:=public.qz_agent_auto_rule('شكد سعر '||k);
   END IF;
   IF coalesce((probe->>'eligible')::boolean,false) AND probe->>'context_subject'=k THEN
     anchor:=k;scope:=probe->>'context_scope';specialty:=probe->>'context_speciality';last_rule:=NULL;
     IF j=total THEN RETURN jsonb_build_object('eligible',false,'reason','context_topic_only','context_used',false,'advisory_only',true); END IF;
   ELSE
     anchor:=NULL;scope:=NULL;specialty:=NULL;last_rule:=NULL;
     IF j=total THEN RETURN denied; END IF;
   END IF;
 END LOOP;
 RETURN denied;
END; $function$
;

DO $test$
DECLARE r jsonb;
BEGIN
 IF (SELECT mode FROM public.qz_agent_auto_settings LIMIT 1) <> 'shadow' THEN RAISE EXCEPTION 'Expected shadow mode'; END IF;
 r:=public.qz_agent_auto_context_rule(ARRAY['شكد سعر premium صيدلة سريرية'],'و platinum');
 IF r->>'context_plan' IS DISTINCT FROM 'platinum' OR r->>'advisory_only' IS DISTINCT FROM 'true' OR r->>'eligible' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Plan switch regression: %',r; END IF;
 r:=public.qz_agent_auto_context_rule(ARRAY['شكد سعر premium باطنية'],'و platinum');
 IF r->>'context_plan' IS DISTINCT FROM 'platinum' OR r->>'advisory_only' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Other specialty regression'; END IF;
 r:=public.qz_agent_auto_context_rule(ARRAY['شكد سعر premium صيدلة سريرية'],'دفعت وما تفعل الاشتراك');
 IF r->>'eligible' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Support safety regression'; END IF;
END $test$;
