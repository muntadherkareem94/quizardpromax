-- Private, identity-based exception to the Clinical Pharmacy suspension.
CREATE TABLE IF NOT EXISTS qz_private.clinical_pharmacy_allowlist (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  granted_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE qz_private.clinical_pharmacy_allowlist ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE qz_private.clinical_pharmacy_allowlist FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA qz_private TO anon, authenticated;
CREATE OR REPLACE FUNCTION qz_private.clinical_pharmacy_allowed()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $f$
  SELECT (SELECT auth.uid()) IS NOT NULL AND EXISTS (
    SELECT 1 FROM qz_private.clinical_pharmacy_allowlist a WHERE a.user_id=(SELECT auth.uid())
  );
$f$;
REVOKE ALL ON FUNCTION qz_private.clinical_pharmacy_allowed() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION qz_private.clinical_pharmacy_allowed() TO anon, authenticated;
CREATE OR REPLACE FUNCTION public.qz_catalog_specialty_available(p_speciality text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO ''
AS $f$
 SELECT CASE WHEN lower(btrim(coalesce(p_speciality,'')))='clinical pharmacy'
   THEN qz_private.clinical_pharmacy_allowed()
   ELSE true END;
$f$;
CREATE OR REPLACE FUNCTION public.qz_can_access_book(p_book_id text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_mode text;
    v_book_speciality text;
    v_user uuid := auth.uid();
    v_override_plan text;
    v_override_speciality text;
BEGIN
    IF v_user IS NULL THEN
        RETURN false;
    END IF;

    SELECT COALESCE(r.access_mode, b.access_level), b.speciality
    INTO v_mode,v_book_speciality
    FROM public.books b
    LEFT JOIN public.qz_book_rules r
        ON r.book_id = b.id::text
    WHERE b.id::text = p_book_id
      AND public.qz_catalog_specialty_available(b.speciality)
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN false;
    END IF;

    -- Restricted catalog: only identities on the private allowlist reach this branch.
    IF lower(btrim(coalesce(v_book_speciality,''))) = 'clinical pharmacy' THEN
        RETURN true;
    END IF;

    -- Full access for Super Admin.
    IF public.qz_is_super_admin() THEN
        RETURN true;
    END IF;

    -- Independently granted individual books.
    IF EXISTS (
        SELECT 1
        FROM public.qz_user_book_licenses l
        WHERE l.user_id = v_user
          AND l.book_id = p_book_id
          AND (
              l.expires_at IS NULL
              OR l.expires_at > now()
          )
    ) THEN
        RETURN true;
    END IF;

    -- Standalone purchases and claimed free books.
    IF EXISTS (
        SELECT 1
        FROM public.user_purchases p
        WHERE p.user_id = v_user
          AND p.book_id::text = p_book_id
          AND (
              p.expires_at IS NULL
              OR p.expires_at > now()
          )
    ) THEN
        RETURN true;
    END IF;

    -- New independent Super Admin book grants.
    IF EXISTS (
        SELECT 1
        FROM public.qz_manual_book_grants g
        WHERE g.user_id = v_user
          AND g.book_id = p_book_id
          AND g.revoked_at IS NULL
          AND g.starts_at <= now()
          AND (
              g.expires_at IS NULL
              OR g.expires_at > now()
          )
    ) THEN
        RETURN true;
    END IF;

    -- Free books belong to their own specialty.
    IF v_mode = 'free' THEN
        RETURN EXISTS (
            SELECT 1
            FROM public.books b
            JOIN public.users u
                ON u.id = v_user
            WHERE b.id::text = p_book_id
              AND NULLIF(BTRIM(u.speciality), '') IS NOT NULL
              AND LOWER(BTRIM(u.speciality)) =
                  LOWER(BTRIM(b.speciality))
        );
    END IF;

    -- Manual plan selected by Super Admin.
    -- Free override suspends plan access, not book licenses.
    SELECT o.plan_slug, o.speciality
    INTO v_override_plan, v_override_speciality
    FROM public.qz_admin_plan_overrides o
    WHERE o.user_id = v_user
      AND o.starts_at <= now()
      AND (
          o.expires_at IS NULL
          OR o.expires_at > now()
      )
    ORDER BY o.starts_at DESC
    LIMIT 1;

    IF FOUND THEN
        IF v_override_plan = 'free' THEN
            RETURN false;
        END IF;

        RETURN EXISTS (
            SELECT 1
            FROM public.qz_specialty_plan_books m
            WHERE m.speciality = v_override_speciality
              AND m.book_id = p_book_id
              AND (
                  (
                      m.tier = 'premium'
                      AND v_override_plan IN ('premium','platinum')
                  )
                  OR (
                      m.tier = 'platinum'
                      AND v_override_plan = 'platinum'
                  )
              )
        );
    END IF;

    -- Current specialty-specific paid subscriptions.
    IF EXISTS (
        SELECT 1
        FROM public.qz_user_plan_subscriptions s
        JOIN public.qz_specialty_plan_books m
            ON m.speciality = s.speciality
           AND m.book_id = p_book_id
        WHERE s.user_id = v_user
          AND s.speciality IS NOT NULL
          AND s.starts_at <= now()
          AND s.expires_at > now()
          AND (
              (
                  m.tier = 'premium'
                  AND s.plan_slug IN ('premium','platinum')
              )
              OR (
                  m.tier = 'platinum'
                  AND s.plan_slug = 'platinum'
              )
          )
    ) THEN
        RETURN true;
    END IF;

    -- No legacy Premium or global-plan fallback.
    RETURN false;
END;
$function$;
CREATE OR REPLACE FUNCTION public.get_chapters_for_book_with_access(p_book_id uuid)
 RETURNS SETOF chapter_with_access_status
 LANGUAGE sql
 SECURITY DEFINER
AS $function$
  select
    c as chapter_data,
    (
      (c.is_free)
      or (EXISTS (SELECT 1 FROM public.books b WHERE b.id=c.book_id AND lower(btrim(b.speciality))='clinical pharmacy') AND public.qz_can_access_book(c.book_id::text))
      or ((select b.access_level from public.books b where b.id = c.book_id) = 'free')
      or (
        exists (
          select 1 from public.user_purchases up
          where up.book_id = c.book_id and up.user_id = auth.uid()
        )
      )
      or (
        (select u.account_type from public.users u where u.id = auth.uid()) = 'premium'
      )
    ) as has_access
  from
    public.chapters as c
  where
    c.book_id = p_book_id
    AND EXISTS (SELECT 1 FROM public.books b WHERE b.id=c.book_id AND public.qz_catalog_specialty_available(b.speciality));
$function$;
CREATE OR REPLACE FUNCTION public.qz_my_book_access_scoped()
 RETURNS TABLE(book_id text, has_access boolean, access_mode text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT
        a.book_id::text AS book_id,

        CASE
            WHEN lower(btrim(coalesce(b.speciality,''))) = 'clinical pharmacy' THEN a.has_access IS TRUE
            WHEN COALESCE(
                r.access_mode,
                b.access_level
            ) = 'free'
            AND COALESCE(
                NULLIF(btrim(b.speciality), ''),
                ''
            ) <> COALESCE(
                NULLIF(btrim(u.speciality), ''),
                ''
            )
            THEN
                -- Free access does not cross specialties.
                -- Preserve an explicitly granted,
                -- unexpired individual book license.
                a.has_access IS TRUE
                AND EXISTS (
                    SELECT 1
                    FROM public.qz_user_book_licenses l
                    WHERE l.user_id = u.id
                      AND l.book_id::text = a.book_id::text
                      AND (
                          l.expires_at IS NULL
                          OR l.expires_at > now()
                      )
                )

            ELSE a.has_access IS TRUE
        END AS has_access,

        COALESCE(
            r.access_mode,
            b.access_level,
            a.access_mode
        )::text AS access_mode

    FROM public.qz_my_book_access() a

    JOIN public.books b
        ON b.id::text = a.book_id::text

    JOIN public.users u
        ON u.id = auth.uid()

    LEFT JOIN public.qz_book_rules r
        ON r.book_id::text = b.id::text

    WHERE auth.uid() IS NOT NULL;
$function$;
