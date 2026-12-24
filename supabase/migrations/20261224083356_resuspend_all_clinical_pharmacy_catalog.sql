-- Suspend the entire Clinical Pharmacy catalog, including the existing private exceptions.
-- Keep all books, history, prices, and the dormant allowlist intact for later restoration.
CREATE OR REPLACE FUNCTION public.qz_catalog_specialty_available(p_speciality text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO ''
AS $f$
 SELECT lower(btrim(coalesce(p_speciality,''))) <> 'clinical pharmacy';
$f$;

UPDATE public.qz_book_rules r
SET standalone_enabled=false, updated_at=now()
FROM public.books b
WHERE b.id::text=r.book_id AND b.speciality='Clinical Pharmacy' AND r.standalone_enabled;

UPDATE public.qz_subscription_specialties SET enabled=false WHERE speciality='Clinical Pharmacy';
UPDATE public.qz_specialty_plans SET enabled=false WHERE speciality='Clinical Pharmacy' AND enabled;
