CREATE OR REPLACE FUNCTION public.qz_catalog_specialty_available(p_speciality text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO ''
AS $f$
  SELECT CASE WHEN lower(btrim(coalesce(p_speciality,''))) = 'clinical pharmacy'
    THEN coalesce((SELECT enabled FROM public.qz_subscription_specialties WHERE speciality='Clinical Pharmacy'),false)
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
    v_user uuid := auth.uid();
    v_override_plan text;
    v_override_speciality text;
BEGIN
    IF v_user IS NULL THEN
        RETURN false;
    END IF;

    SELECT COALESCE(r.access_mode, b.access_level)
    INTO v_mode
    FROM public.books b
    LEFT JOIN public.qz_book_rules r
        ON r.book_id = b.id::text
    WHERE b.id::text = p_book_id
      AND public.qz_catalog_specialty_available(b.speciality)
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN false;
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

CREATE OR REPLACE FUNCTION public.get_dashboard_books()
 RETURNS SETOF book_with_access_status
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT
        b AS book_data,
        public.qz_can_access_book(b.id::text) AS has_access

    FROM public.books b

    WHERE public.qz_catalog_specialty_available(b.speciality)
      AND (
        public.qz_can_access_book(b.id::text)

        OR EXISTS (
            SELECT 1
            FROM public.user_purchases p
            WHERE p.user_id = auth.uid()
              AND p.book_id = b.id
        )

        OR (
            b.access_level <> 'purchasable'
            AND (
                b.speciality = (
                    SELECT u.speciality
                    FROM public.users u
                    WHERE u.id = auth.uid()
                )

                OR b.linked_specialties @> ARRAY[
                    (
                        SELECT u.speciality
                        FROM public.users u
                        WHERE u.id = auth.uid()
                    )
                ]::text[]
            )
        ));
$function$;

CREATE OR REPLACE FUNCTION public.get_all_store_books()
 RETURNS SETOF books
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  RETURN QUERY
  SELECT *
  FROM public.books
  WHERE access_level IN ('premium', 'purchasable', 'free') AND public.qz_catalog_specialty_available(speciality);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_store_catalog()
 RETURNS TABLE(id uuid, created_at timestamp with time zone, title text, description text, speciality text, image text, access_level text)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  return query
  select
    b.id,
    b.created_at,
    b.title,
    b.description,
    b.speciality,
    b.image,
    b.access_level
  from public.books as b
  where b.access_level in ('premium', 'purchasable') AND public.qz_catalog_specialty_available(b.speciality);
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_store_items_for_user()
 RETURNS SETOF books
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    user_account_type text;
    user_id_val uuid := auth.uid();
BEGIN
    -- Get the current user's account type
    SELECT account_type INTO user_account_type FROM users WHERE id = user_id_val;

    -- Return the list of books that the user is eligible to purchase
    RETURN QUERY
    SELECT * FROM books
    WHERE
        -- Rule 1: The book must be sellable (either 'premium' or 'purchasable').
        access_level IN ('premium', 'purchasable')
        AND public.qz_catalog_specialty_available(speciality)

        -- Rule 2: The user must NOT already have an active purchase for it.
        AND id NOT IN (
            SELECT book_id FROM user_purchases
            WHERE user_id = user_id_val AND (expires_at IS NULL OR expires_at > now())
        )

        -- Rule 3: If the user is already 'premium', do NOT show them 'premium' books to buy again.
        AND NOT (user_account_type = 'premium' AND access_level = 'premium');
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

CREATE OR REPLACE FUNCTION public.qz_my_book_access()
 RETURNS TABLE(book_id text, has_access boolean, access_mode text, standalone_price_iqd integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT
        b.id::text,
        public.qz_can_access_book(b.id::text),

        CASE
            WHEN e.mode = 'free'
             AND NOT e.same_specialty
             AND (
                 e.claimed
                 OR e.licensed
                 OR e.manually_granted
                 OR public.qz_is_super_admin()
             )
            THEN 'claimed_free'
            ELSE e.mode
        END::text,

        r.standalone_price_iqd

    FROM public.books b

    LEFT JOIN public.qz_book_rules r
        ON r.book_id = b.id::text

    LEFT JOIN public.users u
        ON u.id = auth.uid()

    CROSS JOIN LATERAL (
        SELECT
            COALESCE(
                r.access_mode,
                b.access_level
            )::text AS mode,

            (
                NULLIF(
                    LOWER(BTRIM(COALESCE(u.speciality, ''))),
                    ''
                ) IS NOT NULL
                AND LOWER(BTRIM(COALESCE(u.speciality, ''))) =
                    LOWER(BTRIM(COALESCE(b.speciality, '')))
            ) AS same_specialty,

            EXISTS (
                SELECT 1
                FROM public.user_purchases p
                WHERE p.user_id = auth.uid()
                  AND p.book_id::text = b.id::text
                  AND (
                      p.expires_at IS NULL
                      OR p.expires_at > now()
                  )
            ) AS claimed,

            EXISTS (
                SELECT 1
                FROM public.qz_user_book_licenses l
                WHERE l.user_id = auth.uid()
                  AND l.book_id = b.id::text
                  AND (
                      l.expires_at IS NULL
                      OR l.expires_at > now()
                  )
            ) AS licensed,

            EXISTS (
                SELECT 1
                FROM public.qz_manual_book_grants g
                WHERE g.user_id = auth.uid()
                  AND g.book_id = b.id::text
                  AND g.revoked_at IS NULL
                  AND g.starts_at <= now()
                  AND (
                      g.expires_at IS NULL
                      OR g.expires_at > now()
                  )
            ) AS manually_granted
    ) e WHERE public.qz_catalog_specialty_available(b.speciality);
$function$;

CREATE OR REPLACE FUNCTION public.qz_claim_free_book(p_book_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_user_id uuid := auth.uid();
    v_is_free boolean;
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;

    -- Check the book's actual server-side access rule.
    SELECT COALESCE(r.access_mode, b.access_level) = 'free'
    INTO v_is_free
    FROM public.books b
    LEFT JOIN public.qz_book_rules r
        ON r.book_id = b.id::text
    WHERE b.id = p_book_id AND public.qz_catalog_specialty_available(b.speciality);

    IF NOT COALESCE(v_is_free, false) THEN
        RAISE EXCEPTION 'This book is not available for free'
            USING ERRCODE = '42501';
    END IF;

    -- Serialize claims for this user/book pair.
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtext(v_user_id::text),
        pg_catalog.hashtext(p_book_id::text)
    );

    -- An existing permanent claim is returned unchanged.
    IF EXISTS (
        SELECT 1
        FROM public.user_purchases
        WHERE user_id = v_user_id
          AND book_id = p_book_id
          AND expires_at IS NULL
    ) THEN
        RETURN jsonb_build_object(
            'status', 'already_claimed',
            'book_id', p_book_id::text
        );
    END IF;

    -- Convert an earlier time-limited purchase to permanent.
    UPDATE public.user_purchases
    SET expires_at = NULL
    WHERE user_id = v_user_id
      AND book_id = p_book_id;

    -- Otherwise create the permanent entitlement.
    IF NOT FOUND THEN
        INSERT INTO public.user_purchases (
            user_id,
            book_id,
            expires_at
        )
        VALUES (
            v_user_id,
            p_book_id,
            NULL
        );
    END IF;

    RETURN jsonb_build_object(
        'status', 'claimed',
        'book_id', p_book_id::text
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.qz_request_specialty_purchase(p_kind text, p_plan_slug text DEFAULT NULL::text, p_months integer DEFAULT NULL::integer, p_book_id text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_user uuid := auth.uid();
    v_speciality text := NULL;
    v_price integer;
    v_existing uuid;
    v_id uuid;
BEGIN
    IF v_user IS NULL THEN
        RAISE EXCEPTION 'Sign in required';
    END IF;

    IF p_kind = 'plan' THEN
        IF p_plan_slug NOT IN ('premium','platinum')
           OR p_months NOT IN (3,6,12)
           OR p_book_id IS NOT NULL THEN
            RAISE EXCEPTION 'Invalid plan selection';
        END IF;

        SELECT NULLIF(trim(u.speciality),'')
        INTO v_speciality
        FROM public.users u
        WHERE u.id = v_user;

        IF v_speciality IS NULL THEN
            RAISE EXCEPTION 'Account specialty must be set';
        END IF;

        SELECT pp.amount_iqd INTO v_price
        FROM public.qz_specialty_plan_prices pp
        JOIN public.qz_specialty_plans sp
          ON sp.speciality = pp.speciality
         AND sp.plan_slug = pp.plan_slug
        JOIN public.qz_subscription_specialties c
          ON c.speciality = pp.speciality
        WHERE pp.speciality = v_speciality
          AND pp.plan_slug = p_plan_slug
          AND pp.months = p_months
          AND pp.enabled
          AND sp.enabled
          AND c.enabled
          AND pp.amount_iqd > 0
          AND EXISTS (
              SELECT 1
              FROM public.qz_specialty_plan_books m
              WHERE m.speciality = pp.speciality
                AND (
                    m.tier = 'premium'
                    OR (
                        p_plan_slug = 'platinum'
                        AND m.tier = 'platinum'
                    )
                )
          );

    ELSIF p_kind = 'book' THEN
        IF p_book_id IS NULL
           OR p_plan_slug IS NOT NULL
           OR p_months IS NOT NULL THEN
            RAISE EXCEPTION 'Invalid book selection';
        END IF;

        SELECT r.standalone_price_iqd INTO v_price
        FROM public.qz_book_rules r
        JOIN public.books b ON b.id::text = r.book_id
        WHERE r.book_id = p_book_id
          AND public.qz_catalog_specialty_available(b.speciality)
          AND r.standalone_enabled
          AND r.access_mode <> 'free'
          AND r.standalone_price_iqd > 0;
    ELSE
        RAISE EXCEPTION 'Invalid purchase type';
    END IF;

    IF v_price IS NULL THEN
        RAISE EXCEPTION 'This offer is unavailable';
    END IF;

    SELECT id INTO v_existing
    FROM public.qz_purchase_requests
    WHERE user_id = v_user
      AND status = 'pending'
      AND kind = p_kind
      AND plan_slug IS NOT DISTINCT FROM p_plan_slug
      AND months IS NOT DISTINCT FROM p_months
      AND book_id IS NOT DISTINCT FROM p_book_id
      AND speciality IS NOT DISTINCT FROM v_speciality
    LIMIT 1;

    IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;

    INSERT INTO public.qz_purchase_requests (
        user_id, kind, plan_slug, months, book_id,
        speciality, expected_price_iqd
    )
    VALUES (
        v_user, p_kind, p_plan_slug, p_months,
        p_book_id, v_speciality, v_price
    )
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_dashboard_stats()
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
WITH history AS MATERIALIZED (
  SELECT h."questionId"::text AS question_id,
         lower(coalesce(h."lastResult", '')) AS last_result
  FROM public."userQuestionHistory" h
  WHERE h."userId" = (SELECT auth.uid())
),
book_stats AS (
  SELECT q.book_id::text AS id, count(q.id) AS total,
         count(q.id) FILTER (WHERE h.last_result = 'correct') AS correct,
         count(q.id) FILTER (WHERE h.last_result = 'wrong') AS wrong
  FROM public.questions q
  LEFT JOIN history h ON h.question_id = q.id::text
  WHERE q.book_id IS NOT NULL AND (SELECT auth.uid()) IS NOT NULL
    AND EXISTS (SELECT 1 FROM public.books b WHERE b.id=q.book_id AND public.qz_catalog_specialty_available(b.speciality))
  GROUP BY q.book_id
),
allowed_books AS MATERIALIZED (
  SELECT b.id
  FROM public.books b
  WHERE (SELECT auth.uid()) IS NOT NULL
    AND public.qz_can_access_book(b.id::text)
    AND (b.access_level IS DISTINCT FROM 'test' OR (SELECT public.qz_is_super_admin())
      OR EXISTS (SELECT 1 FROM public.users u WHERE u.id = (SELECT auth.uid())
        AND u.role = 'specialty_admin' AND u.speciality = b.speciality))
),
discipline_stats AS (
  SELECT q.discipline_id::text AS id, count(q.id) AS total,
         count(q.id) FILTER (WHERE h.last_result = 'correct') AS correct,
         count(q.id) FILTER (WHERE h.last_result = 'wrong') AS wrong
  FROM public.questions q
  JOIN public.chapters c ON c.id = q.chapter_id AND c.book_id = q.book_id
                       AND c.discipline_id = q.discipline_id
  JOIN allowed_books b ON b.id = q.book_id
  LEFT JOIN history h ON h.question_id = q.id::text
  WHERE q.discipline_id IS NOT NULL
  GROUP BY q.discipline_id
)
SELECT jsonb_build_object(
  'bookStats', coalesce((SELECT jsonb_object_agg(id,
    jsonb_build_object('total',total,'correct',correct,'wrong',wrong)) FROM book_stats),'{}'::jsonb),
  'disciplineStats', coalesce((SELECT jsonb_object_agg(id,
    jsonb_build_object('total',total,'correct',correct,'wrong',wrong)) FROM discipline_stats),'{}'::jsonb)
);
$function$;

CREATE OR REPLACE FUNCTION public.qz_agent_conversation_catalog(p_speciality text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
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
 WHERE b.access_level IS DISTINCT FROM 'test' AND public.qz_catalog_specialty_available(b.speciality)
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
$function$;

CREATE POLICY qz_catalog_availability_books ON public.books AS RESTRICTIVE FOR SELECT TO anon, authenticated USING (public.qz_catalog_specialty_available(speciality));

CREATE POLICY qz_catalog_availability_chapters ON public.chapters AS RESTRICTIVE FOR SELECT TO anon, authenticated USING (EXISTS (SELECT 1 FROM public.books b WHERE b.id=chapters.book_id));

CREATE POLICY qz_catalog_availability_questions ON public.questions AS RESTRICTIVE FOR SELECT TO anon, authenticated USING (EXISTS (SELECT 1 FROM public.books b WHERE b.id=questions.book_id));

CREATE POLICY qz_catalog_availability_disciplines ON public.disciplines AS RESTRICTIVE FOR SELECT TO anon, authenticated USING (public.qz_catalog_specialty_available(speciality));

UPDATE public.qz_subscription_specialties SET enabled=false WHERE speciality='Clinical Pharmacy';
UPDATE public.qz_specialty_plans SET enabled=false WHERE speciality='Clinical Pharmacy';
UPDATE public.qz_book_rules r SET standalone_enabled=false, updated_at=now() FROM public.books b WHERE b.id::text=r.book_id AND b.speciality='Clinical Pharmacy' AND r.standalone_enabled;