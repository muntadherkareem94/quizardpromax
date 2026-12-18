
-- Narrow first-message automation pilot. New messages only; never backfill or send in shadow.
ALTER TABLE public.qz_agent_messenger_outbox ADD COLUMN source text NOT NULL DEFAULT 'manual' CHECK(source IN ('manual','auto'));
CREATE TABLE public.qz_agent_auto_settings(
 page_id text PRIMARY KEY CHECK(page_id='1325251320681332'),
 mode text NOT NULL DEFAULT 'shadow' CHECK(mode IN ('off','shadow','live')),
 daily_limit integer NOT NULL DEFAULT 10 CHECK(daily_limit BETWEEN 1 AND 30),
 live_since timestamptz, updated_by uuid, updated_at timestamptz NOT NULL DEFAULT now(),
 revision uuid NOT NULL DEFAULT gen_random_uuid(),
 CHECK((mode='live')=(live_since IS NOT NULL)), CHECK(mode<>'live' OR updated_by IS NOT NULL)
);
INSERT INTO public.qz_agent_auto_settings(page_id) VALUES('1325251320681332');
CREATE TABLE public.qz_agent_auto_decisions(
 page_id text NOT NULL CHECK(page_id='1325251320681332'),
 message_id text NOT NULL,sender_id text NOT NULL CHECK(sender_id ~ '^[0-9]{1,40}$'),
 mode text NOT NULL CHECK(mode IN ('shadow','live')),
 decision text NOT NULL CHECK(decision IN ('eligible','review','blocked','claimed')),
 reason text NOT NULL,rule_key text,reply text,
 outbox_id uuid REFERENCES public.qz_agent_messenger_outbox(id),
 evaluated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(page_id,message_id), FOREIGN KEY(page_id,message_id) REFERENCES public.qz_agent_messenger_inbox(page_id,message_id) ON DELETE CASCADE
);
CREATE INDEX qz_auto_decision_time_idx ON public.qz_agent_auto_decisions(page_id,evaluated_at DESC);
CREATE INDEX qz_auto_source_daily_idx ON public.qz_agent_messenger_outbox(page_id,created_at) WHERE source='auto';
ALTER TABLE public.qz_agent_auto_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.qz_agent_auto_decisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.qz_agent_auto_settings,public.qz_agent_auto_decisions FROM PUBLIC,anon,authenticated;
GRANT SELECT,UPDATE ON public.qz_agent_auto_settings TO authenticated;
GRANT SELECT ON public.qz_agent_auto_decisions TO authenticated;
GRANT SELECT,INSERT,UPDATE ON public.qz_agent_auto_settings,public.qz_agent_auto_decisions TO service_role;
CREATE POLICY qz_auto_settings_admin_read ON public.qz_agent_auto_settings FOR SELECT TO authenticated USING((SELECT public.qz_is_super_admin()));
CREATE POLICY qz_auto_settings_admin_update ON public.qz_agent_auto_settings FOR UPDATE TO authenticated USING((SELECT public.qz_is_super_admin())) WITH CHECK((SELECT public.qz_is_super_admin()) AND updated_by=(SELECT auth.uid()));
CREATE POLICY qz_auto_decisions_admin_read ON public.qz_agent_auto_decisions FOR SELECT TO authenticated USING((SELECT public.qz_is_super_admin()));

-- Exact complete message allowlist. No inference, dynamic prices or customer inputs in replies.
CREATE FUNCTION public.qz_agent_auto_rule(p_message text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $$
DECLARE k text; rule text; answer text;
BEGIN
 IF p_message IS NULL OR char_length(p_message)>160 OR char_length(btrim(p_message))=0 THEN RETURN jsonb_build_object('eligible',false,'reason','outside_allowlist'); END IF;
 -- Do not strip arbitrary punctuation in the middle: a second question must not pass.
 k:=lower(btrim(p_message));
 k:=regexp_replace(k,'[ً-ٟـٰ]','','g');
 k:=translate(k,'أإآىة','ااايه');
 k:=regexp_replace(k,'[[:space:]]+',' ','g');
 k:=btrim(regexp_replace(k,'[؟?!.,،[:space:]]+$',''));
 IF k IN ('هلا','هلا بيك','السلام عليكم','سلام عليكم','مرحبا','هاي','hello','hi') THEN
   rule:='greeting';answer:='هلا بيك 🌹 أني المساعد الآلي لكويزارد. تگدر تسألنا عن المنصة أو كتب اختصاصك أو شلون تسجل. إذا تحتاج أحد من الفريق، اكتب طلبك.';
 ELSIF k IN ('شنو كويزارد','شنو هو كويزارد','عرفني على كويزارد','what is quizard') THEN
   rule:='about';answer:='أني المساعد الآلي لكويزارد. كويزارد منصة تعليمية لبنوك الأسئلة والاختبارات؛ تختار اختصاصك وتراجع الكتب المتوفرة من داخل الموقع: https://quizardiq.com. إذا عندك سؤال ثاني، اكتب طلبك.';
 ELSIF k IN ('اكو اسئله حسب الاختصاص','هل الاسئله مرتبه حسب التخصص','هل الاسئله مرتبه حسب الاختصاص','اكو اسئله حسب التخصص') THEN
   rule:='specialty';answer:='أني المساعد الآلي لكويزارد. إي، الكتب وبنوك الأسئلة مرتبة حسب الاختصاص. اختار اختصاصك من الموقع حتى تشوف المحتوى المتوفر: https://quizardiq.com.';
 ELSIF k IN ('شلون اسجل','شلون اسجل حساب','كيف اسجل','كيف اسجل حساب','how to register','how to sign up') THEN
   rule:='register';answer:='أني المساعد الآلي لكويزارد. افتح https://quizardiq.com وسجل حسابك واختار اختصاصك، ثم راجع الخيارات الظاهرة بالموقع. إذا واجهتك مشكلة، اكتب طلبك حتى يراجعه الفريق.';
 ELSE
   RETURN jsonb_build_object('eligible',false,'reason','outside_allowlist');
 END IF;
 RETURN jsonb_build_object('eligible',true,'rule',rule,'reply',answer,'reason','exact_safe_rule');
END; $$;

CREATE FUNCTION public.qz_agent_auto_on_inbound() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
DECLARE cfg public.qz_agent_auto_settings; r jsonb; choice text; why text;
BEGIN
 IF NEW.page_id<>'1325251320681332' THEN RETURN NEW; END IF;
 SELECT * INTO cfg FROM public.qz_agent_auto_settings WHERE page_id=NEW.page_id;
 IF NOT FOUND OR cfg.mode='off' THEN RETURN NEW; END IF;
 r:=public.qz_agent_auto_rule(NEW.message_text);
 IF NEW.sender_id !~ '^[0-9]{1,40}$' THEN RETURN NEW; END IF;
 IF EXISTS(SELECT 1 FROM public.qz_agent_sales_leads WHERE page_id=NEW.page_id AND sender_id=NEW.sender_id AND is_test)
    OR NEW.message_text ILIKE '%Quizard AI Agent final webhook test%' THEN choice:='blocked';why:='test_conversation';
 ELSIF NEW.message_at<now()-interval '10 minutes' OR NEW.message_at>now() THEN choice:='blocked';why:='stale_or_future';
 ELSIF EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox WHERE page_id=NEW.page_id AND sender_id=NEW.sender_id AND message_id<>NEW.message_id) THEN choice:='review';why:='existing_conversation';
 ELSIF coalesce((r->>'eligible')::boolean,false) THEN choice:='eligible';why:='exact_safe_rule';
 ELSE choice:='review';why:='outside_allowlist'; END IF;
 INSERT INTO public.qz_agent_auto_decisions(page_id,message_id,sender_id,mode,decision,reason,rule_key,reply)
 VALUES(NEW.page_id,NEW.message_id,NEW.sender_id,cfg.mode,choice,why,CASE WHEN choice='eligible' THEN r->>'rule' END,CASE WHEN choice='eligible' THEN r->>'reply' END)
 ON CONFLICT DO NOTHING;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 -- Inbound delivery must survive optional automation errors; never send without a decision.
 RAISE WARNING 'Quizard auto decision failed: %',SQLSTATE;
 RETURN NEW;
END; $$;
CREATE TRIGGER qz_agent_auto_inbound AFTER INSERT ON public.qz_agent_messenger_inbox
FOR EACH ROW EXECUTE FUNCTION public.qz_agent_auto_on_inbound();

CREATE FUNCTION public.qz_agent_auto_configure(p_revision uuid,p_mode text,p_limit integer,p_confirm_live boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
DECLARE cfg public.qz_agent_auto_settings;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_mode IS NULL OR p_mode NOT IN ('off','shadow','live') OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 30 OR p_revision IS NULL OR (p_mode='live' AND p_confirm_live IS DISTINCT FROM true) THEN RAISE EXCEPTION 'Invalid settings or live confirmation required' USING ERRCODE='22023'; END IF;
 UPDATE public.qz_agent_auto_settings SET mode=p_mode,daily_limit=p_limit,live_since=CASE WHEN p_mode='live' THEN now() END,updated_by=auth.uid(),updated_at=now(),revision=gen_random_uuid()
 WHERE page_id='1325251320681332' AND revision=p_revision RETURNING * INTO cfg;
 IF NOT FOUND THEN RETURN jsonb_build_object('ok',false,'code','CONFLICT'); END IF;
 RETURN jsonb_build_object('ok',true,'settings',to_jsonb(cfg)-'updated_by'-'page_id');
END; $$;

CREATE FUNCTION public.qz_agent_auto_dashboard() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $$
DECLARE cfg public.qz_agent_auto_settings; result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 SELECT * INTO cfg FROM public.qz_agent_auto_settings WHERE page_id='1325251320681332';
 SELECT jsonb_build_object('settings',to_jsonb(cfg)-'updated_by'-'page_id',
 'summary',jsonb_build_object(
 'eligible',(SELECT count(*) FROM public.qz_agent_auto_decisions WHERE page_id=cfg.page_id AND decision='eligible'),
 'review',(SELECT count(*) FROM public.qz_agent_auto_decisions WHERE page_id=cfg.page_id AND decision IN ('review','blocked')),
 'sent_today',(SELECT count(*) FROM public.qz_agent_messenger_outbox WHERE page_id=cfg.page_id AND source='auto' AND status='sent' AND created_at>=date_trunc('day',now(),'UTC')),
 'attempts_today',(SELECT count(*) FROM public.qz_agent_messenger_outbox WHERE page_id=cfg.page_id AND source='auto' AND created_at>=date_trunc('day',now(),'UTC')),
 'unknown',(SELECT count(*) FROM public.qz_agent_messenger_outbox WHERE page_id=cfg.page_id AND source='auto' AND status IN ('pending','unknown'))),
 'items',(SELECT coalesce(jsonb_agg(to_jsonb(d) ORDER BY d.evaluated_at DESC),'[]'::jsonb) FROM (
   SELECT a.sender_id,a.mode,a.decision,a.reason,a.rule_key,a.reply,a.evaluated_at,o.status AS delivery_status
   FROM public.qz_agent_auto_decisions a LEFT JOIN public.qz_agent_messenger_outbox o ON o.id=a.outbox_id
   WHERE a.page_id=cfg.page_id ORDER BY a.evaluated_at DESC LIMIT 50) d),'loaded_at',now()) INTO result;
 RETURN result;
END; $$;

CREATE FUNCTION public.qz_agent_auto_simulate(p_message text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 RETURN public.qz_agent_auto_rule(p_message);
END; $$;

CREATE FUNCTION public.qz_agent_auto_claim(p_message_id text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
DECLARE cfg public.qz_agent_auto_settings; d public.qz_agent_auto_decisions; i public.qz_agent_messenger_inbox; st public.qz_agent_inbox_state; o public.qz_agent_messenger_outbox; r jsonb; why text;
BEGIN
 -- Serialize pilot reservations and settings changes; permissions below service role only.
 SELECT * INTO cfg FROM public.qz_agent_auto_settings WHERE page_id='1325251320681332' FOR UPDATE;
 IF NOT FOUND OR cfg.mode<>'live' OR cfg.live_since IS NULL THEN RETURN jsonb_build_object('code','NOT_LIVE'); END IF;
 SELECT * INTO d FROM public.qz_agent_auto_decisions WHERE page_id=cfg.page_id AND message_id=p_message_id FOR UPDATE;
 IF NOT FOUND OR d.mode<>'live' OR d.decision<>'eligible' OR d.outbox_id IS NOT NULL OR d.evaluated_at<cfg.live_since THEN RETURN jsonb_build_object('code','NOT_ELIGIBLE'); END IF;
 SELECT * INTO i FROM public.qz_agent_messenger_inbox WHERE page_id=cfg.page_id AND message_id=p_message_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','NOT_ELIGIBLE'); END IF;
 r:=public.qz_agent_auto_rule(i.message_text);
 IF NOT coalesce((r->>'eligible')::boolean,false) OR r->>'reply' IS DISTINCT FROM d.reply OR r->>'rule' IS DISTINCT FROM d.rule_key THEN why:='rule_changed';
 ELSIF i.message_at<=now()-interval '10 minutes' OR i.message_at>now() OR i.received_at<=now()-interval '2 minutes' THEN why:='stale_or_future';
 ELSIF EXISTS(SELECT 1 FROM public.qz_agent_sales_leads WHERE page_id=i.page_id AND sender_id=i.sender_id) THEN why:='human_or_test';
 ELSIF (SELECT count(*) FROM public.qz_agent_messenger_inbox WHERE page_id=i.page_id AND sender_id=i.sender_id)<>1 THEN why:='existing_conversation';
 ELSIF cfg.updated_by IS NULL OR NOT EXISTS(SELECT 1 FROM public.users WHERE id=cfg.updated_by AND role='admin') THEN why:='admin_missing';
 ELSIF (SELECT count(*) FROM public.qz_agent_messenger_outbox WHERE page_id=i.page_id AND source='auto' AND created_at>=date_trunc('day',now(),'UTC'))>=cfg.daily_limit THEN why:='daily_limit';
 ELSIF EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox WHERE page_id=i.page_id AND source='auto' AND status IN ('pending','unknown')) THEN why:='uncertain_delivery';
 END IF;
 IF why IS NULL THEN
   INSERT INTO public.qz_agent_inbox_state(page_id,sender_id) VALUES(i.page_id,i.sender_id) ON CONFLICT DO NOTHING;
   SELECT * INTO st FROM public.qz_agent_inbox_state WHERE page_id=i.page_id AND sender_id=i.sender_id FOR UPDATE;
   IF st.draft_text<>'' OR st.draft_reviewed OR st.last_read_received_at IS NOT NULL OR st.status_received_at IS NOT NULL OR st.status<>'open' THEN why:='human_or_test';
   ELSIF EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox WHERE page_id=i.page_id AND sender_id=i.sender_id) THEN why:='human_or_test';
   ELSIF (SELECT count(*) FROM public.qz_agent_messenger_inbox WHERE page_id=i.page_id AND sender_id=i.sender_id)<>1 THEN why:='existing_conversation';
   END IF;
 END IF;
 IF why IS NOT NULL THEN
   UPDATE public.qz_agent_auto_decisions SET decision='blocked',reason=why WHERE page_id=d.page_id AND message_id=d.message_id;
   RETURN jsonb_build_object('code','BLOCKED','reason',why);
 END IF;
 INSERT INTO public.qz_agent_messenger_outbox(page_id,sender_id,draft_revision,body,administrator_id,authorized_through,source)
 VALUES(i.page_id,i.sender_id,gen_random_uuid(),d.reply,cfg.updated_by,i.received_at,'auto') RETURNING * INTO o;
 UPDATE public.qz_agent_auto_decisions SET decision='claimed',reason='reserved',outbox_id=o.id WHERE page_id=d.page_id AND message_id=d.message_id;
 RETURN jsonb_build_object('code','CLAIMED','id',o.id,'sender',i.sender_id,'body',o.body);
END; $$;

CREATE FUNCTION public.qz_agent_auto_preflight(p_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $$
BEGIN
 RETURN EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox o JOIN public.qz_agent_auto_settings c ON c.page_id=o.page_id
 JOIN public.qz_agent_auto_decisions d ON d.outbox_id=o.id
 JOIN public.qz_agent_messenger_inbox i ON i.page_id=d.page_id AND i.message_id=d.message_id
 JOIN public.qz_agent_inbox_state s ON s.page_id=o.page_id AND s.sender_id=o.sender_id
 WHERE o.id=p_id AND o.source='auto' AND o.status='pending' AND c.mode='live' AND c.live_since<=d.evaluated_at AND i.message_at>now()-interval '10 minutes' AND i.message_at<=now()
 AND s.draft_text='' AND NOT s.draft_reviewed AND s.last_read_received_at IS NULL AND s.status_received_at IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.qz_agent_sales_leads l WHERE l.page_id=o.page_id AND l.sender_id=o.sender_id)
 AND NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox n WHERE n.page_id=o.page_id AND n.sender_id=o.sender_id AND n.message_id<>i.message_id));
END; $$;

REVOKE ALL ON FUNCTION public.qz_agent_auto_rule(text),public.qz_agent_auto_simulate(text),public.qz_agent_auto_on_inbound(),public.qz_agent_auto_configure(uuid,text,integer,boolean),public.qz_agent_auto_dashboard(),public.qz_agent_auto_claim(text),public.qz_agent_auto_preflight(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_auto_rule(text),public.qz_agent_auto_simulate(text),public.qz_agent_auto_configure(uuid,text,integer,boolean),public.qz_agent_auto_dashboard() TO authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_auto_rule(text),public.qz_agent_auto_claim(text),public.qz_agent_auto_preflight(uuid),public.qz_agent_auto_on_inbound() TO service_role;

CREATE OR REPLACE FUNCTION public.qz_agent_inbox_thread(p_sender text, p_limit integer DEFAULT 60, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_sender IS NULL OR p_sender !~ '^[0-9]{1,40}$' OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid conversation'; END IF;
 WITH stat AS (
  SELECT count(*) AS total,max(received_at) AS latest_received_at,max(message_at) AS latest_message_at
  FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender
 ), items AS (
  SELECT message_id,message_text,message_at,received_at FROM public.qz_agent_messenger_inbox
  WHERE page_id='1325251320681332' AND sender_id=p_sender
  ORDER BY received_at DESC,message_id DESC LIMIT p_limit OFFSET p_offset
 )
 SELECT jsonb_build_object('total',a.total,'latest_received_at',a.latest_received_at,'latest_message_at',a.latest_message_at,
   'status',CASE WHEN s.status='resolved' AND (s.status_received_at IS NULL OR a.latest_received_at>s.status_received_at) THEN 'open' ELSE coalesce(s.status,'open') END,
   'last_read_received_at',s.last_read_received_at,'draft_text',coalesce(s.draft_text,''),'draft_reviewed',coalesce(s.draft_reviewed,false),'draft_revision',s.draft_revision,'draft_approved_through',s.draft_approved_through,'updated_at',s.updated_at,
   'window_open',coalesce(a.latest_message_at>now()-interval '24 hours' AND a.latest_message_at<=now(),false),
   'outgoing',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.created_at ASC) FROM (SELECT id,body,status,created_at,finished_at,source FROM public.qz_agent_messenger_outbox WHERE page_id='1325251320681332' AND sender_id=p_sender ORDER BY created_at DESC LIMIT 100) o),'[]'::jsonb),
   'messages',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY received_at ASC,message_id ASC) FROM items i),'[]'::jsonb))
 INTO result FROM stat a LEFT JOIN public.qz_agent_inbox_state s ON s.page_id='1325251320681332' AND s.sender_id=p_sender;
 IF result->>'total'='0' THEN RAISE EXCEPTION 'Conversation unavailable'; END IF;
 RETURN result;
END; $function$
;
