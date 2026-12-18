CREATE OR REPLACE FUNCTION public.qz_agent_sales_advice(p_history text[], p_latest text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE msgs text[]; msg text; k text; base text; duration text; term integer; new_term integer; budget bigint; new_budget bigint; goal text; next_goal text; specialty text; next_sp text; exact_sp text; subjects text[]:=ARRAY[]::text[]; next_titles text[]; subject text; part text; m text[]; r jsonb; probe jsonb; j integer; total integer; allow_topic boolean; matched boolean; invalid boolean;
 duration_rx CONSTANT text:='(^| )(?:لمده |مده )?(3 اشهر|3 شهور|3 شهر|ثلاث اشهر|ثلاثه اشهر|ثلاث شهور|3 months|6 اشهر|6 شهور|6 شهر|سته اشهر|ست اشهر|ست شهور|نص سنه|6 months|9 اشهر|9 شهور|9 شهر|تسع اشهر|تسعه اشهر|9 months|12 اشهر|12 شهور|12 شهر|سنه|عام كامل|12 months|one year)$';
 denied CONSTANT jsonb:=jsonb_build_object('advice',false,'reason','sales_unresolved');
BEGIN
 IF current_user NOT IN ('service_role','postgres') AND (auth.uid() IS NULL OR NOT public.qz_is_super_admin()) THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_latest IS NULL OR length(p_latest)>160 OR btrim(p_latest)='' OR cardinality(coalesce(p_history,ARRAY[]::text[]))>4 THEN RETURN denied; END IF;
 msgs:=array_append(coalesce(p_history,ARRAY[]::text[]),p_latest);total:=cardinality(msgs);
 FOR j IN 1..total LOOP
   msg:=msgs[j];next_goal:=NULL;new_term:=NULL;new_budget:=NULL;subject:=NULL;next_titles:=ARRAY[]::text[];next_sp:=NULL;matched:=false;invalid:=false;
   IF msg IS NULL OR length(msg)>160 OR btrim(msg)='' THEN
     specialty:=NULL;subjects:=ARRAY[]::text[];goal:=NULL;term:=NULL;budget:=NULL;
     IF j=total THEN RETURN denied; END IF; CONTINUE;
   END IF;
   k:=btrim(regexp_replace(public.qz_agent_auto_norm(msg),'^(السلام عليكم|سلام عليكم|هلا بيك|هلا|مرحبا|hello|hi)[،, ]+',''));base:=k;
   m:=regexp_match(k,duration_rx);
   IF m IS NOT NULL THEN
     duration:=m[2];new_term:=CASE WHEN duration ~ '^(3 |ثلاث)' THEN 3 WHEN duration ~ '^(6 |ست|نص)' THEN 6 WHEN duration ~ '^(9 |تسع)' THEN 9 ELSE 12 END;
     base:=btrim(regexp_replace(k,duration_rx,''));
   END IF;
   IF base IN ('و','') AND new_term IS NOT NULL THEN
     matched:=true;
   ELSE
     m:=regexp_match(base,'^(?:ميزانيتي|ميزانيه|عندي بس|اكدر ادفع|اقدر ادفع|حدي) (?:بس )?([0-9]{1,8}) ?(الف|الاف|دينار|د[.]ع|iqd|k)?$');
     IF m IS NOT NULL THEN
       new_budget:=m[1]::bigint*CASE WHEN m[2] IN ('الف','الاف','k') THEN 1000 ELSE 1 END;
       IF new_budget>100000000 OR (m[2] IS NULL AND new_budget>0 AND new_budget<1000) THEN invalid:=true; ELSE matched:=true;next_goal:='budget'; END IF;
     ELSIF base IN ('غالي','غاليه','السعر غالي','كلش غالي','هوايه غالي','ما اكدر ادفع','ما اقدر ادفع','السعر عالي','too expensive') THEN matched:=true;next_goal:='objection';
     ELSIF base IN ('اكو خصم','اكو تخفيض','ممكن خصم','ماكو خصم','عندكم خصم','خصم','اريد خصم','اريد تخفيض','ممكن تخفيض','discount') THEN matched:=true;next_goal:='discount';
     ELSIF base IN ('شنو تنصحني','شنو الافضل','شنو الاحسن','شنو الانسب','اريد ارخص شي','اكو ارخص','اريد الارخص','ارخص خيار','اي باقه اختار','شنو تنصح','what do you recommend') THEN matched:=true;next_goal:='recommend';
     ELSE
       m:=regexp_match(base,'^(شنو الفرق بين|فرق|قارن بين|قارن) (premium|بريميوم|البريميوم) و ?(platinum|بلاتين|البلاتين|بلاتينيوم)(?: (.+))?$');
       IF m IS NULL THEN m:=regexp_match(base,'^(شنو الفرق بين|فرق|قارن بين|قارن) (platinum|بلاتين|البلاتين|بلاتينيوم) و ?(premium|بريميوم|البريميوم)(?: (.+))?$'); END IF;
       IF m IS NOT NULL THEN matched:=true;next_goal:='compare';subject:=m[4];
       ELSE
         m:=regexp_match(base,'^(شنو تنصحني|شنو تنصح|اريد ارخص|اريد الارخص|افضل خيار|شنو الانسب|شنو الافضل|شنو الاحسن|شنو افضل باقه ل) (.+)$');
         IF m IS NOT NULL THEN matched:=true;next_goal:='recommend';subject:=m[2];
         ELSE
           -- An explicit catalog question or exact topic maintains only verified subject information.
           r:=public.qz_agent_auto_rule(msg);
           IF coalesce((r->>'eligible')::boolean,false) AND r->>'context_scope' IS NOT NULL THEN
             next_sp:=r->>'context_speciality';
             IF r->>'context_scope'='book' THEN next_titles:=ARRAY[r->>'context_subject']; END IF;
             matched:=true;
           ELSE
             m:=regexp_match(base,'^(?:اريد بس |اريد فقط |احتاج بس |اريد |احتاج |اني طالب |اني طالبه |اختصاصي |تخصصي |شكد سعر |كم سعر |سعر )(.+)$');
             subject:=coalesce(m[1],base);
             -- Safe follow-ups do not modify an established subject. They are not purchasing advice on their own.
             IF base IN ('شكد سعره','وشكد سعره','شكد سعرها','وشكد سعرها','شكد السعر','كم سؤال بيه','كم سؤال بيها','شنو يشمل','شنو تشمل','بكم','شكد الاشتراك') AND specialty IS NOT NULL THEN
               matched:=true;subject:=NULL;
             END IF;
           END IF;
         END IF;
       END IF;
     END IF;
   END IF;
   IF subject IS NOT NULL THEN
     -- Each title must be a whole exact catalog match. Multi-book requests require an unambiguous separator and one specialty.
     FOREACH part IN ARRAY regexp_split_to_array(subject,' +و +|[،,]') LOOP
       part:=btrim(part);probe:=public.qz_agent_auto_rule('كم سؤال '||part);
       IF NOT coalesce((probe->>'eligible')::boolean,false) THEN probe:=public.qz_agent_auto_rule('شكد سعر '||part); END IF;
       IF NOT coalesce((probe->>'eligible')::boolean,false) THEN
          SELECT min(s.speciality) INTO exact_sp FROM public.qz_subscription_specialties s WHERE s.enabled AND part=ANY(ARRAY[public.qz_agent_auto_norm(s.speciality)]||CASE s.speciality
          WHEN 'Clinical Pharmacy' THEN ARRAY['صيدله سريريه','الصيدله السريريه','كلينيكال فارماسي']
          WHEN 'Anesthesiology' THEN ARRAY['تخدير','التخدير']
          WHEN 'Cardiology' THEN ARRAY['قلبيه','القلبيه','امراض القلب','القلب']
          WHEN 'General Surgery' THEN ARRAY['جراحه عامه','الجراحه العامه']
          WHEN 'Internal Medicine - General' THEN ARRAY['باطنيه','الباطنيه','طب باطني','internal medicine']
          WHEN 'Nephrology' THEN ARRAY['كلي','الكلي','امراض الكلي']
          WHEN 'Neurosurgery' THEN ARRAY['جراحه اعصاب','جراحه الاعصاب']
          WHEN 'Plastic Surgery' THEN ARRAY['جراحه تجميل','جراحه التجميل']
          WHEN 'Psychiatry' THEN ARRAY['طب نفسي','الطب النفسي']
          WHEN 'Radiology' THEN ARRAY['اشعه','الاشعه']
          WHEN 'Rheumatology' THEN ARRAY['روماتيزم','الروماتيزم'] ELSE ARRAY[]::text[] END);
          IF exact_sp IS NOT NULL AND (next_sp IS NULL OR next_sp=exact_sp) THEN
            next_sp:=exact_sp;CONTINUE;
          END IF;
       END IF;
       IF NOT coalesce((probe->>'eligible')::boolean,false) OR probe->>'context_subject' IS DISTINCT FROM part OR probe->>'context_speciality' IS NULL OR (next_sp IS NOT NULL AND next_sp<>probe->>'context_speciality') THEN invalid:=true;EXIT; END IF;
       next_sp:=probe->>'context_speciality';
       IF probe->>'context_scope'='book' THEN next_titles:=array_append(next_titles,probe->>'context_subject'); END IF;
       IF cardinality(next_titles)>5 THEN invalid:=true;EXIT; END IF;
     END LOOP;
     IF NOT invalid AND next_sp IS NOT NULL THEN matched:=true; END IF;
   END IF;
   IF NOT matched OR invalid THEN
     specialty:=NULL;subjects:=ARRAY[]::text[];goal:=NULL;term:=NULL;budget:=NULL;
     IF j=total THEN RETURN denied; END IF; CONTINUE;
   END IF;
   IF next_sp IS NOT NULL THEN
     -- An explicit topic change cannot inherit the prior quote or budget.
     IF specialty IS NOT NULL AND (next_sp IS DISTINCT FROM specialty OR next_titles IS DISTINCT FROM subjects) THEN
       term:=NULL;budget:=NULL;goal:=NULL;
     END IF;
     specialty:=next_sp;subjects:=next_titles;
   END IF;
   IF new_term IS NOT NULL THEN term:=new_term; END IF;
   IF new_budget IS NOT NULL THEN budget:=new_budget; END IF;
   IF next_goal IS NOT NULL THEN goal:=next_goal; END IF;
   IF j=total THEN
     IF goal IS NULL THEN RETURN denied; END IF;
     RETURN public.qz_agent_sales_quote(specialty,subjects,term,budget,goal);
   END IF;
 END LOOP;
 RETURN denied;
END; $function$
;
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.qz_agent_sales_advice(ARRAY['اختصاصي صيدلة سريرية','6 اشهر'],'اريد خصم');
 IF r->>'advice' IS DISTINCT FROM 'true' OR r->>'advisory_only' IS DISTINCT FROM 'true' OR position('خصم غير معتمد' in coalesce(r->>'reply',''))=0 THEN RAISE EXCEPTION 'Discount safety regression'; END IF;
 r:=public.qz_agent_sales_advice(ARRAY['اختصاصي صيدلة سريرية','6 اشهر'],'دفعت وما تفعل الاشتراك');
 IF r->>'advice' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Support safety regression'; END IF;
END $test$;
