CREATE OR REPLACE FUNCTION public.qz_agent_auto_catalog_rule(p_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE k text; parts text[]; intent text; subject text; dur text; nmonths integer;
 sp text; plan text; cnt integer; b public.books%ROWTYPE; br public.qz_book_rules%ROWTYPE;
 is_free boolean; mode text; in_premium boolean; in_platinum boolean; plan_active boolean;
 questions_count bigint; book_count bigint; detail text; listing text; answer text; rule text; coverage_plan text;
 no_match CONSTANT jsonb:=jsonb_build_object('eligible',false,'reason','outside_allowlist');
 missing CONSTANT jsonb:=jsonb_build_object('eligible',false,'reason','catalog_unresolved');
 unavailable CONSTANT jsonb:=jsonb_build_object('eligible',false,'reason','catalog_price_unavailable');
 intro CONSTANT text:='أني المساعد الآلي لكويزارد. ';
 link CONSTANT text:=E'\nراجع السعر والمحتوى الظاهرين داخل https://quizardiq.com قبل الشراء.';
BEGIN
 IF current_user NOT IN ('service_role','postgres') AND (auth.uid() IS NULL OR NOT public.qz_is_super_admin()) THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_key IS NULL OR char_length(p_key)>160 THEN RETURN no_match; END IF;
 k:=public.qz_agent_auto_norm(p_key);
 -- Optional greeting is removed only before another full-match catalog question.
 k:=btrim(regexp_replace(k,'^(السلام عليكم|سلام عليكم|هلا بيك|هلا|مرحبا|هاي|hello|hi)[،, ]+',''));
 -- Full-match grammar. No keyword guessing or partial title matches.
 parts:=regexp_match(k,'^(هل )?(.+) (ضمن|مشمول ب|مشمول بال|موجود ب|موجود بال) (premium|platinum|بريميوم|البريميوم|بريمم|بلاتين|البلاتين|بلاتينيوم|البلاتينيوم)$');
 IF parts IS NULL THEN parts:=regexp_match(k,'^(هل )?(.+) (مشمول بال|موجود بال)(premium|platinum|بريميوم|بريمم|بلاتين|بلاتينيوم)$'); END IF;
 IF parts IS NOT NULL THEN
   intent:='coverage';subject:=parts[2];coverage_plan:=CASE WHEN parts[4] IN ('premium','بريميوم','البريميوم','بريمم') THEN 'premium' ELSE 'platinum' END;
 ELSE
   parts:=regexp_match(k,'^(هل )?(premium|platinum|بريميوم|البريميوم|بريمم|بلاتين|البلاتين|بلاتينيوم|البلاتينيوم) (يشمل|تشمل|يغطي) (.+)$');
   IF parts IS NOT NULL THEN intent:='coverage';coverage_plan:=CASE WHEN parts[2] IN ('premium','بريميوم','البريميوم','بريمم') THEN 'premium' ELSE 'platinum' END;subject:=parts[4];
   ELSE
     parts:=regexp_match(k,'^(شكد سعر اشتراك|شكد سعر باقه|شكد سعر|اشكد سعر|كم سعر|كم ثمن|شكد كلفه|شكد اشتراك|شكد الاشتراك مال|شكد الاشتراك|سعر اشتراك|سعر باقه|سعر الكتاب|سعر|اسعار|بكم|شكد|اشكد|price of|price|how much is) (.+)$');
     IF parts IS NOT NULL THEN intent:='price';subject:=parts[2];
     ELSE
       parts:=regexp_match(k,'^(كم عدد الاسئله|كم سؤال ب|كم سؤال في|كم سؤال|عدد اسئله|عدد الاسئله|questions in|question count) (.+)$');
       IF parts IS NOT NULL THEN intent:='questions';subject:=parts[2];
       ELSE
         parts:=regexp_match(k,'^(شنو يشمل|شنو تشمل|شنو محتوى|شنو محتويات|شنو الكتب في|شنو الكتب|محتوى|محتويات|كم كتاب|عدد الكتب|هل موجود|هل متوفر|اكو|موجود|متوفر|content of|books in) (.+)$');
         IF parts IS NOT NULL THEN intent:='content';subject:=parts[2]; ELSE RETURN no_match; END IF;
       END IF;
     END IF;
   END IF;
 END IF;
 subject:=btrim(regexp_replace(subject,'^(كتاب|باقه|اشتراك|مال) ',''));
 IF subject='' THEN RETURN missing; END IF;
 -- Explicit terms only; the year in a title is never a duration.
 IF intent='price' THEN
   parts:=regexp_match(subject,'(^| )(?:لمده |مده )?(3 اشهر|3 شهور|3 شهر|ثلاث اشهر|ثلاثه اشهر|ثلاث شهور|3 months|6 اشهر|6 شهور|6 شهر|سته اشهر|ست اشهر|ست شهور|نص سنه|6 months|9 اشهر|9 شهور|9 شهر|تسع اشهر|تسعه اشهر|9 months|12 اشهر|12 شهور|12 شهر|سنه|عام كامل|12 months|one year)($| )');
   IF parts IS NOT NULL THEN
     dur:=parts[2];nmonths:=CASE WHEN dur ~ '^(3 |ثلاث)' THEN 3 WHEN dur ~ '^(6 |ست|نص)' THEN 6 WHEN dur ~ '^(9 |تسع)' THEN 9 ELSE 12 END;
     subject:=btrim(regexp_replace(subject,'(^| )(?:لمده |مده )?(3 اشهر|3 شهور|3 شهر|ثلاث اشهر|ثلاثه اشهر|ثلاث شهور|3 months|6 اشهر|6 شهور|6 شهر|سته اشهر|ست اشهر|ست شهور|نص سنه|6 months|9 اشهر|9 شهور|9 شهر|تسع اشهر|تسعه اشهر|9 months|12 اشهر|12 شهور|12 شهر|سنه|عام كامل|12 months|one year)($| )',' '));
   END IF;
 END IF;

 -- Specialty and plan must be unambiguous. Aliases refer to enabled specialty rows only.
 IF intent<>'coverage' THEN
 WITH aliases AS (
 SELECT s.speciality,public.qz_agent_auto_norm(a.alias) AS alias
 FROM public.qz_subscription_specialties s CROSS JOIN LATERAL unnest(
 ARRAY[s.speciality]||CASE s.speciality
 WHEN 'Clinical Pharmacy' THEN ARRAY['صيدلة سريرية','الصيدلة السريرية','كلينيكال فارماسي']
 WHEN 'Anesthesiology' THEN ARRAY['تخدير','التخدير']
 WHEN 'Cardiology' THEN ARRAY['قلبية','القلبية','امراض القلب','القلب']
 WHEN 'General Surgery' THEN ARRAY['جراحة عامة','الجراحة العامة']
 WHEN 'Internal Medicine - General' THEN ARRAY['باطنية','الباطنية','طب باطني','internal medicine']
 WHEN 'Nephrology' THEN ARRAY['كلى','الكلى','امراض الكلى']
 WHEN 'Neurosurgery' THEN ARRAY['جراحة اعصاب','جراحة الاعصاب']
 WHEN 'Plastic Surgery' THEN ARRAY['جراحة تجميل','جراحة التجميل']
 WHEN 'Psychiatry' THEN ARRAY['طب نفسي','الطب النفسي']
 WHEN 'Radiology' THEN ARRAY['اشعة','الاشعة']
 WHEN 'Rheumatology' THEN ARRAY['روماتيزم','الروماتيزم']
 ELSE ARRAY[]::text[] END) a(alias)
 WHERE s.enabled
 ), plans(plan,alias) AS (VALUES ('premium','premium'),('premium','بريميوم'),('premium','بريمم'),('premium','البريميوم'),('platinum','platinum'),('platinum','بلاتين'),('platinum','بلاتينيوم'),('platinum','البلاتين'),('platinum','البلاتينيوم'),('free','free'),('free','مجاني'),('free','المجانيه')),
 matches AS (
 SELECT DISTINCT a.speciality,p.plan FROM aliases a CROSS JOIN plans p WHERE subject IN (p.alias||' '||a.alias,a.alias||' '||p.alias,p.alias||' مال '||a.alias,p.alias||' ل '||a.alias)
 UNION
 SELECT DISTINCT a.speciality,NULL::text FROM aliases a WHERE subject=a.alias AND intent='price'
 )
 SELECT count(*),min(m.speciality),min(m.plan) INTO cnt,sp,plan FROM matches m;
 IF cnt>1 THEN RETURN missing; END IF;
 IF cnt=1 THEN
   IF intent='price' AND plan='free' THEN RETURN missing; END IF;
   IF intent='price' THEN
     WITH rate AS (
      SELECT p.plan_slug,p.months,p.amount_iqd FROM public.qz_specialty_plan_prices p
      JOIN public.qz_specialty_plans s ON s.speciality=p.speciality AND s.plan_slug=p.plan_slug
      WHERE p.speciality=sp AND (plan IS NULL OR p.plan_slug=plan) AND p.plan_slug IN ('premium','platinum')
      AND p.enabled AND s.enabled AND p.amount_iqd>0 AND p.months>0 AND (nmonths IS NULL OR p.months=nmonths)
      AND EXISTS(SELECT 1 FROM public.qz_specialty_plan_books m JOIN public.books b0 ON b0.id::text=m.book_id
        WHERE m.speciality=sp AND b0.access_level IS DISTINCT FROM 'test'
        AND (m.tier='premium' OR (p.plan_slug='platinum' AND m.tier='platinum')))
     )
     SELECT count(*),string_agg(initcap(r.plan_slug)||'، '||r.months||' أشهر: '||to_char(r.amount_iqd,'FM999,999,999,990')||' د.ع',E'\n' ORDER BY r.plan_slug,r.months) INTO cnt,listing FROM rate r;
     IF cnt=0 THEN RETURN unavailable; END IF;
     rule:='plan_price';answer:=intro||'الأسعار المدرجة حالياً لاختصاص '||sp||E':\n'||listing||link;
   ELSE
     IF plan IS NULL THEN RETURN missing; END IF;
     IF plan<>'free' AND NOT EXISTS(SELECT 1 FROM public.qz_specialty_plans s JOIN public.qz_specialty_plan_prices p USING(speciality,plan_slug) WHERE s.speciality=sp AND s.plan_slug=plan AND s.enabled AND p.enabled AND p.amount_iqd>0) THEN RETURN unavailable; END IF;
     WITH included AS MATERIALIZED (
       SELECT DISTINCT b0.id,b0.title FROM public.books b0 LEFT JOIN public.qz_book_rules r ON r.book_id=b0.id::text
       WHERE b0.access_level IS DISTINCT FROM 'test' AND b0.title IS NOT NULL
       AND ((coalesce(r.access_mode,b0.access_level)='free' AND b0.speciality=sp)
       OR (plan<>'free' AND coalesce(r.access_mode,b0.access_level)<>'free' AND EXISTS(
          SELECT 1 FROM public.qz_specialty_plan_books m WHERE m.speciality=sp AND m.book_id=b0.id::text AND (m.tier='premium' OR (plan='platinum' AND m.tier='platinum')))))
     )
     SELECT count(*),(SELECT count(*) FROM public.questions q JOIN included x ON q.book_id=x.id),
       (SELECT string_agg('• '||left(btrim(t.title),100),E'\n' ORDER BY t.title) FROM (SELECT i.title FROM included i ORDER BY i.title LIMIT 6) t)
     INTO book_count,questions_count,listing FROM included;
     IF book_count=0 OR questions_count=0 THEN RETURN missing; END IF;
     rule:='plan_content';
     answer:=intro||'حسب الكتالوك الحالي، '||initcap(plan)||' لاختصاص '||sp||' يغطي '||book_count||' كتاباً و'||to_char(questions_count,'FM999,999,999,990')||' سؤالاً (يشمل المحتوى المجاني المتاح للاختصاص).';
     IF intent='content' THEN answer:=answer||E'\n'||CASE WHEN book_count>6 THEN 'من العناوين المشمولة:' ELSE 'العناوين المشمولة:' END||E'\n'||listing||CASE WHEN book_count>6 THEN E'\nوبقية العناوين داخل الموقع.' ELSE '' END; END IF;
     answer:=answer||E'\nالكتب خارج الشمول لا تُفتح تلقائياً بالاشتراك.'||link;
   END IF;
   IF char_length(answer)>1800 THEN RETURN missing; END IF;
   RETURN jsonb_build_object('eligible',true,'rule',rule,'reply',answer,'reason','exact_catalog_rule','context_subject',subject,'context_scope','plan','context_speciality',sp,'context_plan',plan);
 END IF;
 END IF;

 -- Unique whole title, public/non-test and enabled home specialty; no partial or fuzzy matching.
 SELECT count(*) INTO cnt FROM public.books b0 JOIN public.qz_subscription_specialties s ON s.speciality=b0.speciality AND s.enabled
 WHERE b0.access_level IS DISTINCT FROM 'test' AND public.qz_agent_auto_norm(b0.title)=subject;
 IF cnt<>1 THEN RETURN missing; END IF;
 SELECT b0.* INTO b FROM public.books b0 JOIN public.qz_subscription_specialties s ON s.speciality=b0.speciality AND s.enabled
 WHERE b0.access_level IS DISTINCT FROM 'test' AND public.qz_agent_auto_norm(b0.title)=subject;
 sp:=b.speciality;SELECT * INTO br FROM public.qz_book_rules WHERE book_id=b.id::text;
 mode:=coalesce(br.access_mode,b.access_level);is_free:=mode='free';
 SELECT EXISTS(SELECT 1 FROM public.qz_specialty_plan_books m WHERE m.speciality=sp AND m.book_id=b.id::text AND m.tier='premium'),
        EXISTS(SELECT 1 FROM public.qz_specialty_plan_books m WHERE m.speciality=sp AND m.book_id=b.id::text AND m.tier IN ('premium','platinum'))
 INTO in_premium,in_platinum;
 SELECT count(*) INTO questions_count FROM public.questions WHERE book_id=b.id;
 IF questions_count=0 OR char_length(b.title)>180 THEN RETURN missing; END IF;
 detail:=btrim(b.title)||' — '||sp||'، '||to_char(questions_count,'FM999,999,999,990')||' سؤالاً.';
 IF intent='coverage' THEN
   SELECT EXISTS(SELECT 1 FROM public.qz_specialty_plans s JOIN public.qz_specialty_plan_prices p USING(speciality,plan_slug) WHERE s.speciality=sp AND s.plan_slug=coverage_plan AND s.enabled AND p.enabled AND p.amount_iqd>0) INTO plan_active;
   IF NOT plan_active THEN RETURN unavailable; END IF;
   rule:='book_coverage';
   answer:=intro||detail||E'\n'||CASE WHEN is_free THEN 'الكتاب مجاني لاختصاصه ولا يحتاج شراء الباقة.' WHEN (coverage_plan='premium' AND in_premium) OR (coverage_plan='platinum' AND in_platinum) THEN 'نعم، الكتاب مشمول بباقة '||initcap(coverage_plan)||' لهذا الاختصاص حسب الكتالوك الحالي.' ELSE 'لا، هذا الكتاب غير مشمول بباقة '||initcap(coverage_plan)||' لهذا الاختصاص حسب الكتالوك الحالي.' END||link;
 ELSIF intent='price' THEN
   rule:='book_price';
   IF is_free THEN answer:=intro||detail||E'\nالكتاب مجاني لاختصاصه؛ ما يحتاج شراء.'||link;
   ELSE
     IF br.standalone_enabled IS DISTINCT FROM true THEN RETURN unavailable; END IF;
     -- Conflicting price rows for the same duration fail closed.
     WITH raw(months,amount) AS (VALUES (br.standalone_duration_months,br.standalone_price_iqd),(6,br.standalone_price_6m_iqd),(9,br.standalone_price_9m_iqd),(12,br.standalone_price_12m_iqd)),clean AS (
     SELECT r.months,min(r.amount) amount,count(DISTINCT r.amount) variants FROM raw r WHERE r.months>0 AND r.amount>0 AND (nmonths IS NULL OR r.months=nmonths) GROUP BY r.months)
     SELECT count(*),string_agg(c.months||' أشهر: '||to_char(c.amount,'FM999,999,999,990')||' د.ع',E'\n' ORDER BY c.months),bool_and(c.variants=1)
     INTO cnt,listing,plan_active FROM clean c;
     IF cnt=0 OR plan_active IS DISTINCT FROM true THEN RETURN unavailable; END IF;
     answer:=intro||detail||E'\nسعر الشراء المنفرد حسب المدّة:\n'||listing||link;
   END IF;
 ELSE
   rule:='book_content';answer:=intro||detail||E'\nموجود في الكتالوك الحالي؛ تگدر تشوف تفاصيل الكتاب من الموقع.'||link;
 END IF;
 IF char_length(answer)>1800 THEN RETURN missing; END IF;
 RETURN jsonb_build_object('eligible',true,'rule',rule,'reply',answer,'reason','exact_catalog_rule','context_subject',subject,'context_scope','book','context_speciality',sp);
END; $function$
;

-- Contextual replies are advisory only; existing live claims and preflight remain unchanged.
CREATE OR REPLACE FUNCTION public.qz_agent_auto_context_rule(p_history text[], p_latest text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $fn$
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
       m:=regexp_match(k,'^(و)?(هل )?(هو |هي )?(ضمن |مشمول ب ?|مشمول بال ?|موجود ب ?|موجود بال ?)(premium|platinum|بريميوم|البريميوم|بريمم|بلاتين|البلاتين|بلاتينيوم|البلاتينيوم)$');
       IF m IS NOT NULL THEN candidate:='هل '||anchor||' ضمن '||m[5]; END IF;
     END IF;
     IF candidate IS NULL AND last_rule IN ('book_price','plan_price') THEN
       m:=regexp_match(k,'^(و)?(لمده |مده )?(3 اشهر|3 شهور|3 شهر|ثلاث اشهر|ثلاثه اشهر|ثلاث شهور|3 months|6 اشهر|6 شهور|6 شهر|سته اشهر|ست اشهر|ست شهور|نص سنه|6 months|9 اشهر|9 شهور|9 شهر|تسع اشهر|تسعه اشهر|9 months|12 اشهر|12 شهور|12 شهر|سنه|عام كامل|12 months|one year)$');
       IF m IS NOT NULL THEN candidate:='شكد سعر '||anchor||' '||m[3]; END IF;
     END IF;
     IF candidate IS NULL AND scope='plan' AND specialty IS NOT NULL THEN
       m:=regexp_match(k,'^(و)?(premium|platinum|بريميوم|البريميوم|بريمم|بلاتين|البلاتين|بلاتينيوم|البلاتينيوم)$');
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
END; $fn$;
REVOKE ALL ON FUNCTION public.qz_agent_auto_context_rule(text[],text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_auto_context_rule(text[],text) TO service_role,authenticated;

CREATE OR REPLACE FUNCTION public.qz_agent_auto_context_simulate(p_history text[],p_latest text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $fn$
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 RETURN public.qz_agent_auto_context_rule(p_history,p_latest);
END; $fn$;
REVOKE ALL ON FUNCTION public.qz_agent_auto_context_simulate(text[],text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_auto_context_simulate(text[],text) TO authenticated;

CREATE OR REPLACE FUNCTION public.qz_agent_auto_on_inbound()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $fn$
DECLARE cfg public.qz_agent_auto_settings; r jsonb; choice text; why text; history text[]; previous_at timestamptz;
BEGIN
 IF NEW.page_id<>'1325251320681332' THEN RETURN NEW; END IF;
 SELECT * INTO cfg FROM public.qz_agent_auto_settings WHERE page_id=NEW.page_id;
 IF NOT FOUND OR cfg.mode='off' OR NEW.sender_id !~ '^[0-9]{1,40}$' THEN RETURN NEW; END IF;
 IF EXISTS(SELECT 1 FROM public.qz_agent_sales_leads WHERE page_id=NEW.page_id AND sender_id=NEW.sender_id AND is_test)
    OR NEW.message_text ILIKE '%Quizard AI Agent final webhook test%' THEN choice:='blocked';why:='test_conversation';
 ELSIF NEW.message_at<now()-interval '10 minutes' OR NEW.message_at>now() THEN choice:='blocked';why:='stale_or_future';
 ELSIF EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox WHERE page_id=NEW.page_id AND sender_id=NEW.sender_id AND message_id<>NEW.message_id) THEN
   choice:='review';why:='existing_conversation';
   -- Existing conversations NEVER qualify for automatic sending. Only shadow records a proposal.
   IF cfg.mode='shadow' THEN
     IF EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox n WHERE n.page_id=NEW.page_id AND n.sender_id=NEW.sender_id AND n.message_id<>NEW.message_id AND n.message_at>=NEW.message_at) THEN
       why:='context_out_of_order';
     ELSIF EXISTS(SELECT 1 FROM public.qz_agent_inbox_state s WHERE s.page_id=NEW.page_id AND s.sender_id=NEW.sender_id AND (s.status<>'open' OR s.draft_reviewed OR s.draft_text<>'')) THEN
       why:='human_or_test';
     ELSE
       SELECT array_agg(h.message_text ORDER BY h.message_at,h.received_at,h.message_id),max(h.message_at)
       INTO history,previous_at
       FROM (SELECT n.message_text,n.message_at,n.received_at,n.message_id FROM public.qz_agent_messenger_inbox n
         WHERE n.page_id=NEW.page_id AND n.sender_id=NEW.sender_id AND n.message_at<NEW.message_at
         AND n.message_at>=NEW.message_at-interval '30 minutes'
         ORDER BY n.message_at DESC,n.received_at DESC,n.message_id DESC LIMIT 4) h;
       -- Never infer across human responses or delivery whose state is unknown.
       IF history IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox o WHERE o.page_id=NEW.page_id AND o.sender_id=NEW.sender_id AND o.created_at>=NEW.message_at-interval '30 minutes' AND o.source='manual') THEN
         r:=public.qz_agent_auto_context_rule(history,NEW.message_text);
         IF coalesce((r->>'eligible')::boolean,false) THEN
           why:=CASE WHEN coalesce((r->>'context_used')::boolean,false) THEN 'context_shadow_only' ELSE 'existing_shadow_rule' END;
         ELSE why:=coalesce(r->>'reason','context_unresolved'); END IF;
       ELSE why:='context_expired_or_human'; END IF;
     END IF;
   END IF;
 ELSE
   r:=public.qz_agent_auto_rule(NEW.message_text);
   IF coalesce((r->>'eligible')::boolean,false) THEN choice:='eligible';why:=coalesce(r->>'reason','exact_safe_rule');
   ELSE choice:='review';why:=coalesce(r->>'reason','outside_allowlist'); END IF;
 END IF;
 INSERT INTO public.qz_agent_auto_decisions(page_id,message_id,sender_id,mode,decision,reason,rule_key,reply)
 VALUES(NEW.page_id,NEW.message_id,NEW.sender_id,cfg.mode,choice,why,
  CASE WHEN choice='eligible' OR why IN ('context_shadow_only','existing_shadow_rule') THEN r->>'rule' END,
  CASE WHEN choice='eligible' OR why IN ('context_shadow_only','existing_shadow_rule') THEN r->>'reply' END)
 ON CONFLICT DO NOTHING;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 RAISE WARNING 'Quizard auto decision failed: %',SQLSTATE;
 RETURN NEW;
END; $fn$;
