CREATE TABLE public.qz_agent_sales_leads (
 page_id text NOT NULL CHECK (page_id='1325251320681332'),
 sender_id text NOT NULL CHECK (sender_id ~ '^[0-9]{1,40}$'),
 stage text NOT NULL DEFAULT 'new' CHECK (stage IN ('new','inquiry','interested','objection','ready_to_buy','payment_review','won','closed_lost','support')),
 speciality text CHECK (speciality IS NULL OR char_length(speciality) BETWEEN 1 AND 100),
 plan_interest text NOT NULL DEFAULT 'unknown' CHECK (plan_interest IN ('unknown','free','premium','platinum','standalone')),
 objection text NOT NULL DEFAULT 'none' CHECK (objection IN ('none','price','coverage','payment','timing','other')),
 follow_up_at timestamptz,
 is_test boolean NOT NULL DEFAULT false,
 won_at timestamptz,
 updated_by uuid,
 revision uuid NOT NULL DEFAULT gen_random_uuid(),
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(page_id,sender_id),
 CHECK ((stage='won')=(won_at IS NOT NULL)),
 CHECK (stage NOT IN ('won','closed_lost') OR follow_up_at IS NULL)
);
CREATE INDEX qz_sales_stage_idx ON public.qz_agent_sales_leads(page_id,is_test,stage);
CREATE INDEX qz_sales_follow_up_idx ON public.qz_agent_sales_leads(page_id,follow_up_at) WHERE follow_up_at IS NOT NULL;
ALTER TABLE public.qz_agent_sales_leads ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.qz_agent_sales_leads FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.qz_agent_sales_leads TO authenticated,service_role;
CREATE POLICY qz_sales_admin_read ON public.qz_agent_sales_leads FOR SELECT TO authenticated
 USING ((SELECT public.qz_is_super_admin()) AND page_id='1325251320681332');
CREATE POLICY qz_sales_admin_insert ON public.qz_agent_sales_leads FOR INSERT TO authenticated
 WITH CHECK ((SELECT public.qz_is_super_admin()) AND page_id='1325251320681332' AND updated_by=(SELECT auth.uid())
 AND EXISTS (SELECT 1 FROM public.qz_agent_messenger_inbox i WHERE i.page_id=qz_agent_sales_leads.page_id AND i.sender_id=qz_agent_sales_leads.sender_id));
CREATE POLICY qz_sales_admin_update ON public.qz_agent_sales_leads FOR UPDATE TO authenticated
 USING ((SELECT public.qz_is_super_admin()) AND page_id='1325251320681332')
 WITH CHECK ((SELECT public.qz_is_super_admin()) AND page_id='1325251320681332' AND updated_by=(SELECT auth.uid())
 AND EXISTS (SELECT 1 FROM public.qz_agent_messenger_inbox i WHERE i.page_id=qz_agent_sales_leads.page_id AND i.sender_id=qz_agent_sales_leads.sender_id));
-- The existing explicitly identified integration-test conversation must not count as a customer.
INSERT INTO public.qz_agent_sales_leads(page_id,sender_id,is_test)
 SELECT DISTINCT page_id,sender_id,true FROM public.qz_agent_messenger_inbox
 WHERE page_id='1325251320681332' AND message_text='Quizard AI Agent final webhook test — 2026-12-18'
 ON CONFLICT(page_id,sender_id) DO NOTHING;
COMMENT ON TABLE public.qz_agent_sales_leads IS 'Admin-reviewed commercial conversation metadata. No extra message text, name, phone, contact, payment credentials, or automatic follow-up. Won is an admin-marked outcome, not a financial transaction.';

CREATE FUNCTION public.qz_agent_sales_get(p_sender text) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $$
DECLARE v public.qz_agent_sales_leads%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_sender IS NULL OR p_sender !~ '^[0-9]{1,40}$' OR NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender) THEN RAISE EXCEPTION 'Unknown conversation' USING ERRCODE='22023'; END IF;
 SELECT * INTO v FROM public.qz_agent_sales_leads WHERE page_id='1325251320681332' AND sender_id=p_sender;
 IF NOT FOUND THEN RETURN jsonb_build_object('stage','new','speciality',NULL,'plan_interest','unknown','objection','none','follow_up_at',NULL,'is_test',false,'revision',NULL,'won_at',NULL); END IF;
 RETURN to_jsonb(v)-'updated_by'-'page_id'-'sender_id';
END; $$;

CREATE FUNCTION public.qz_agent_sales_save(p_sender text,p_revision uuid,p_stage text,p_speciality text,p_plan text,p_objection text,p_follow_up timestamptz,p_is_test boolean,p_verified boolean)
 RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
DECLARE v public.qz_agent_sales_leads%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_sender IS NULL OR p_sender !~ '^[0-9]{1,40}$' OR NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender) THEN RAISE EXCEPTION 'Unknown conversation' USING ERRCODE='22023'; END IF;
 IF p_stage IS NULL OR p_stage NOT IN ('new','inquiry','interested','objection','ready_to_buy','payment_review','won','closed_lost','support')
 OR p_plan IS NULL OR p_plan NOT IN ('unknown','free','premium','platinum','standalone')
 OR p_objection IS NULL OR p_objection NOT IN ('none','price','coverage','payment','timing','other')
 OR p_is_test IS NULL OR (p_stage='won' AND p_verified IS DISTINCT FROM true)
 OR (p_stage IN ('won','closed_lost') AND p_follow_up IS NOT NULL)
 OR (p_speciality IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.qz_subscription_specialties WHERE speciality=p_speciality AND enabled))
 OR (p_follow_up IS NOT NULL AND (NOT isfinite(p_follow_up) OR p_follow_up>now()+interval '1 year')) THEN
   RAISE EXCEPTION 'Invalid sales fields or confirmation missing' USING ERRCODE='22023';
 END IF;
 IF p_revision IS NULL THEN
  INSERT INTO public.qz_agent_sales_leads(page_id,sender_id,stage,speciality,plan_interest,objection,follow_up_at,is_test,won_at,updated_by)
  VALUES('1325251320681332',p_sender,p_stage,p_speciality,p_plan,p_objection,p_follow_up,p_is_test,CASE WHEN p_stage='won' THEN now() END,auth.uid())
  ON CONFLICT(page_id,sender_id) DO NOTHING RETURNING * INTO v;
 ELSE
  UPDATE public.qz_agent_sales_leads SET stage=p_stage,speciality=p_speciality,plan_interest=p_plan,objection=p_objection,follow_up_at=p_follow_up,is_test=p_is_test,
   won_at=CASE WHEN p_stage='won' THEN coalesce(won_at,now()) END,updated_by=auth.uid(),updated_at=now(),revision=gen_random_uuid()
  WHERE page_id='1325251320681332' AND sender_id=p_sender AND revision=p_revision RETURNING * INTO v;
 END IF;
 IF v.sender_id IS NULL THEN RETURN jsonb_build_object('ok',false,'code','CONFLICT'); END IF;
 RETURN jsonb_build_object('ok',true,'lead',to_jsonb(v)-'updated_by'-'page_id'-'sender_id');
END; $$;

CREATE FUNCTION public.qz_agent_sales_dashboard(p_filter text DEFAULT 'all',p_limit integer DEFAULT 25,p_offset integer DEFAULT 0) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_filter IS NULL OR p_filter NOT IN ('all','due','upcoming','test','new','inquiry','interested','objection','ready_to_buy','payment_review','won','closed_lost','support')
 OR p_limit IS NULL OR p_limit<1 OR p_limit>50 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid filter' USING ERRCODE='22023'; END IF;
 WITH latest AS MATERIALIZED (
  SELECT sender_id,max(message_at) AS latest_message_at FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' GROUP BY sender_id
 ), leads AS MATERIALIZED (
  SELECT i.sender_id,i.latest_message_at,coalesce(l.stage,'new') AS stage,l.speciality,coalesce(l.plan_interest,'unknown') AS plan_interest,
   coalesce(l.objection,'none') AS objection,l.follow_up_at,coalesce(l.is_test,false) AS is_test,l.won_at,
   (l.follow_up_at IS NOT NULL AND l.follow_up_at<=now() AND coalesce(l.stage,'new') NOT IN ('won','closed_lost')) AS due
  FROM latest i LEFT JOIN public.qz_agent_sales_leads l ON l.page_id='1325251320681332' AND l.sender_id=i.sender_id
 ), filtered AS MATERIALIZED (
  SELECT * FROM leads WHERE CASE WHEN p_filter='test' THEN is_test WHEN is_test THEN false WHEN p_filter='all' THEN true WHEN p_filter='due' THEN due WHEN p_filter='upcoming' THEN follow_up_at>now() ELSE stage=p_filter END
 ), batch AS (
  SELECT * FROM filtered ORDER BY due DESC,follow_up_at ASC NULLS LAST,latest_message_at DESC,sender_id LIMIT p_limit OFFSET p_offset
 ), counts AS (
  SELECT stage,count(*) AS n FROM leads WHERE NOT is_test GROUP BY stage
 )
 SELECT jsonb_build_object('summary',jsonb_build_object(
   'conversations', (SELECT count(*) FROM leads WHERE NOT is_test),
   'open', (SELECT count(*) FROM leads WHERE NOT is_test AND stage NOT IN ('won','closed_lost')),
   'ready', (SELECT count(*) FROM leads WHERE NOT is_test AND stage IN ('ready_to_buy','payment_review')),
   'due', (SELECT count(*) FROM leads WHERE NOT is_test AND due),
   'won', (SELECT count(*) FROM leads WHERE NOT is_test AND stage='won'),
   'lost', (SELECT count(*) FROM leads WHERE NOT is_test AND stage='closed_lost'),
   'test', (SELECT count(*) FROM leads WHERE is_test),
   'stage_counts', (SELECT coalesce(jsonb_object_agg(stage,n),'{}'::jsonb) FROM counts)
 ),'total',(SELECT count(*) FROM filtered),
 'items',(SELECT coalesce(jsonb_agg(to_jsonb(b) ORDER BY b.due DESC,b.follow_up_at ASC NULLS LAST,b.latest_message_at DESC,b.sender_id),'[]'::jsonb) FROM batch),
 'loaded_at',now()) INTO result;
 RETURN result;
END; $$;
REVOKE ALL ON FUNCTION public.qz_agent_sales_get(text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.qz_agent_sales_save(text,uuid,text,text,text,text,timestamptz,boolean,boolean) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.qz_agent_sales_dashboard(text,integer,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.qz_agent_sales_get(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_sales_save(text,uuid,text,text,text,text,timestamptz,boolean,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_sales_dashboard(text,integer,integer) TO authenticated;
