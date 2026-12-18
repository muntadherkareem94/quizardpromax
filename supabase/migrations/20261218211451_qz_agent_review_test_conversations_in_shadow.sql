CREATE OR REPLACE FUNCTION public.qz_agent_auto_rule(p_message text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE k text; rule text; answer text;
BEGIN
 IF p_message IS NULL OR char_length(p_message)>160 OR char_length(btrim(p_message))=0 THEN RETURN jsonb_build_object('eligible',false,'reason','outside_allowlist'); END IF;
 -- Do not strip arbitrary punctuation in the middle: a second question must not pass.
 k:=lower(btrim(p_message));
 k:=regexp_replace(k,'[ً-ٟـٰ]','','g');
 k:=translate(k,'أإآىة','ااايه');
 k:=regexp_replace(k,'[[:space:]]+',' ','g');
 k:=btrim(regexp_replace(k,'[؟?!.,،[:space:]]+$',''));
 IF k IN ('هلا','هلاو','هلا بيك','السلام عليكم','سلام عليكم','مرحبا','هاي','hello','hi') THEN
   rule:='greeting';answer:='هلا بيك 🌹 أني المساعد الآلي لكويزارد. تگدر تسألنا عن المنصة أو كتب اختصاصك أو شلون تسجل. إذا تحتاج أحد من الفريق، اكتب طلبك.';
 ELSIF k IN ('شنو كويزارد','شنو هو كويزارد','عرفني على كويزارد','what is quizard') THEN
   rule:='about';answer:='أني المساعد الآلي لكويزارد. كويزارد منصة تعليمية لبنوك الأسئلة والاختبارات؛ تختار اختصاصك وتراجع الكتب المتوفرة من داخل الموقع: https://quizardiq.com. إذا عندك سؤال ثاني، اكتب طلبك.';
 ELSIF k IN ('اكو اسئله حسب الاختصاص','هل الاسئله مرتبه حسب التخصص','هل الاسئله مرتبه حسب الاختصاص','اكو اسئله حسب التخصص') THEN
   rule:='specialty';answer:='أني المساعد الآلي لكويزارد. إي، الكتب وبنوك الأسئلة مرتبة حسب الاختصاص. اختار اختصاصك من الموقع حتى تشوف المحتوى المتوفر: https://quizardiq.com.';
 ELSIF k IN ('شلون اسجل','شلون اسجل حساب','كيف اسجل','كيف اسجل حساب','how to register','how to sign up') THEN
   rule:='register';answer:='أني المساعد الآلي لكويزارد. افتح https://quizardiq.com وسجل حسابك واختار اختصاصك، ثم راجع الخيارات الظاهرة بالموقع. إذا واجهتك مشكلة، اكتب طلبك حتى يراجعه الفريق.';
 ELSE
   RETURN public.qz_agent_auto_catalog_rule(k);
 END IF;
 RETURN jsonb_build_object('eligible',true,'rule',rule,'reply',answer,'reason','exact_safe_rule');
END; $function$
;
CREATE OR REPLACE FUNCTION public.qz_agent_auto_on_inbound()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE cfg public.qz_agent_auto_settings; r jsonb; choice text; why text; history text[]; previous_at timestamptz;
BEGIN
 IF NEW.page_id<>'1325251320681332' THEN RETURN NEW; END IF;
 SELECT * INTO cfg FROM public.qz_agent_auto_settings WHERE page_id=NEW.page_id;
 IF NOT FOUND OR cfg.mode='off' OR NEW.sender_id !~ '^[0-9]{1,40}$' THEN RETURN NEW; END IF;
 IF NEW.message_text ILIKE '%Quizard AI Agent final webhook test%' THEN choice:='blocked';why:='test_conversation';
 ELSIF NEW.message_at<now()-interval '10 minutes' OR NEW.message_at>now() THEN choice:='blocked';why:='stale_or_future';
 ELSIF EXISTS(SELECT 1 FROM public.qz_agent_sales_leads WHERE page_id=NEW.page_id AND sender_id=NEW.sender_id AND is_test) THEN
   -- Explicit test accounts may exercise the review-only simulator, never automatic delivery.
   choice:='blocked';why:='test_conversation';
   IF cfg.mode='shadow' THEN
     choice:='review';why:='context_unresolved';
     IF EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox n WHERE n.page_id=NEW.page_id AND n.sender_id=NEW.sender_id AND n.message_id<>NEW.message_id AND n.message_at>=NEW.message_at) THEN
       why:='context_out_of_order';
     ELSE
       SELECT array_agg(h.message_text ORDER BY h.message_at,h.received_at,h.message_id) INTO history
       FROM (SELECT n.message_text,n.message_at,n.received_at,n.message_id FROM public.qz_agent_messenger_inbox n
         WHERE n.page_id=NEW.page_id AND n.sender_id=NEW.sender_id AND n.message_at<NEW.message_at
         AND n.message_at>=NEW.message_at-interval '30 minutes'
         AND NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox o WHERE o.page_id=n.page_id AND o.sender_id=n.sender_id AND o.created_at>=n.message_at AND o.created_at<=NEW.message_at)
         ORDER BY n.message_at DESC,n.received_at DESC,n.message_id DESC LIMIT 4) h;
       r:=public.qz_agent_auto_context_rule(coalesce(history,ARRAY[]::text[]),NEW.message_text);
       IF coalesce((r->>'eligible')::boolean,false) THEN
         why:=CASE WHEN coalesce((r->>'context_used')::boolean,false) THEN 'context_shadow_only' ELSE 'existing_shadow_rule' END;
       ELSE
         why:=coalesce(r->>'reason','context_unresolved');
         r:=public.qz_agent_sales_advice(coalesce(history,ARRAY[]::text[]),NEW.message_text);
         IF coalesce((r->>'advice')::boolean,false) THEN why:='sales_shadow_only'; END IF;
       END IF;
     END IF;
   END IF;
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
         ELSE
           why:=coalesce(r->>'reason','context_unresolved');
           r:=public.qz_agent_sales_advice(history,NEW.message_text);
           IF coalesce((r->>'advice')::boolean,false) THEN why:='sales_shadow_only'; END IF;
         END IF;
       ELSE why:='context_expired_or_human'; END IF;
     END IF;
   END IF;
 ELSE
   r:=public.qz_agent_auto_rule(NEW.message_text);
   IF coalesce((r->>'eligible')::boolean,false) THEN choice:='eligible';why:=coalesce(r->>'reason','exact_safe_rule');
   ELSE choice:='review';why:=coalesce(r->>'reason','outside_allowlist');
     IF cfg.mode='shadow' THEN
       r:=public.qz_agent_sales_advice(ARRAY[]::text[],NEW.message_text);
       IF coalesce((r->>'advice')::boolean,false) THEN why:='sales_shadow_only'; END IF;
     END IF;
   END IF;
 END IF;
 INSERT INTO public.qz_agent_auto_decisions(page_id,message_id,sender_id,mode,decision,reason,rule_key,reply)
 VALUES(NEW.page_id,NEW.message_id,NEW.sender_id,cfg.mode,choice,why,
  CASE WHEN choice='eligible' OR why IN ('context_shadow_only','existing_shadow_rule','sales_shadow_only') THEN r->>'rule' END,
  CASE WHEN choice='eligible' OR why IN ('context_shadow_only','existing_shadow_rule','sales_shadow_only') THEN r->>'reply' END)
 ON CONFLICT DO NOTHING;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 RAISE WARNING 'Quizard auto decision failed: %',SQLSTATE;
 RETURN NEW;
END; $function$
;
