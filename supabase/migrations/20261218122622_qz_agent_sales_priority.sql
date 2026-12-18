CREATE OR REPLACE FUNCTION public.qz_agent_sales_dashboard(p_filter text DEFAULT 'all'::text, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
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
  SELECT *,CASE WHEN is_test THEN 7 WHEN stage IN ('won','closed_lost') THEN 6 WHEN stage='payment_review' THEN 0 WHEN due THEN 1 WHEN stage IN ('ready_to_buy','support') THEN 2 WHEN stage IN ('objection','interested') THEN 3 WHEN stage='inquiry' THEN 4 ELSE 5 END AS priority_rank FROM filtered ORDER BY priority_rank ASC,due DESC,follow_up_at ASC NULLS LAST,latest_message_at DESC,sender_id LIMIT p_limit OFFSET p_offset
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
 'items',(SELECT coalesce(jsonb_agg(to_jsonb(b) ORDER BY b.priority_rank ASC,b.due DESC,b.follow_up_at ASC NULLS LAST,b.latest_message_at DESC,b.sender_id),'[]'::jsonb) FROM batch b),
 'loaded_at',now()) INTO result;
 RETURN result;
END; $function$
