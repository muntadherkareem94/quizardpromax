CREATE OR REPLACE FUNCTION public.qz_agent_conversation_catalog(p_speciality text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE result jsonb;
BEGIN
 IF current_user NOT IN ('service_role','postgres') THEN RAISE EXCEPTION 'Service only' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.qz_subscription_specialties WHERE speciality=p_speciality AND enabled) THEN RAISE EXCEPTION 'Specialty unavailable' USING ERRCODE='22023'; END IF;
 WITH catalog AS MATERIALIZED (
 SELECT b.id,b.title,coalesce(r.access_mode,b.access_level) AS mode,
        r.standalone_enabled,r.standalone_duration_months,r.standalone_price_iqd,r.standalone_price_6m_iqd,r.standalone_price_9m_iqd,r.standalone_price_12m_iqd,
        (SELECT m.tier FROM public.qz_specialty_plan_books m WHERE m.book_id=b.id::text AND m.speciality=p_speciality LIMIT 1) AS tier,
        b.speciality AS book_speciality
 FROM public.books b LEFT JOIN public.qz_book_rules r ON r.book_id=b.id::text
 WHERE b.access_level IS DISTINCT FROM 'test'
 AND (b.speciality=p_speciality OR EXISTS (SELECT 1 FROM public.qz_specialty_plan_books m WHERE m.book_id=b.id::text AND m.speciality=p_speciality))
 ), counts AS (
 SELECT q.book_id,count(*) AS questions FROM public.questions q JOIN catalog c ON c.id=q.book_id GROUP BY q.book_id
 ), books AS (
 SELECT c.id,c.title,coalesce(n.questions,0) AS questions,c.mode,c.tier,
 CASE WHEN c.standalone_enabled IS TRUE THEN c.standalone_price_iqd END AS standalone_price_iqd,
 CASE WHEN c.standalone_enabled IS TRUE THEN c.standalone_duration_months END AS standalone_duration_months,
 CASE WHEN c.standalone_enabled IS TRUE THEN c.standalone_price_6m_iqd END AS standalone_price_6m_iqd,
 CASE WHEN c.standalone_enabled IS TRUE THEN c.standalone_price_9m_iqd END AS standalone_price_9m_iqd,
 CASE WHEN c.standalone_enabled IS TRUE THEN c.standalone_price_12m_iqd END AS standalone_price_12m_iqd,
 c.mode='free' AND c.book_speciality=p_speciality AS free_access
 FROM catalog c LEFT JOIN counts n ON n.book_id=c.id
 ), rates AS (
 SELECT p.plan_slug,p.months,p.amount_iqd FROM public.qz_specialty_plan_prices p
 JOIN public.qz_specialty_plans s ON s.speciality=p.speciality AND s.plan_slug=p.plan_slug
 WHERE p.speciality=p_speciality AND p.enabled AND s.enabled AND p.amount_iqd>0
 AND EXISTS (SELECT 1 FROM books b WHERE b.tier='premium' OR (p.plan_slug='platinum' AND b.tier='platinum'))
 )
 SELECT jsonb_build_object('speciality',p_speciality,'loaded_at',now(),
 'specialties',(SELECT coalesce(jsonb_agg(s.speciality ORDER BY s.speciality),'[]'::jsonb) FROM public.qz_subscription_specialties s WHERE s.enabled),
 'books',(SELECT coalesce(jsonb_agg(to_jsonb(b) ORDER BY b.title),'[]'::jsonb) FROM books b),
 'rates',(SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.plan_slug,r.months),'[]'::jsonb) FROM rates r)) INTO result;
 RETURN result;
END
$function$
;
REVOKE ALL ON FUNCTION public.qz_agent_conversation_catalog(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_conversation_catalog(text) TO service_role;
