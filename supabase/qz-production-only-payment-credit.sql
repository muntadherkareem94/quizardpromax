-- Production-only payment confirmation and monetary upgrade credit. Preserve historical entitlements.
CREATE OR REPLACE FUNCTION public.qz_confirm_card_payment(p_request_id uuid, p_payment_id text, p_amount_iqd integer, p_currency text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_order public.qz_card_checkouts%ROWTYPE;
    v_now timestamptz := now();
    v_start timestamptz;
    v_book_months integer;
BEGIN
    IF auth.role() IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Backend-only operation';
    END IF;

    SELECT *
    INTO v_order
    FROM public.qz_card_checkouts
    WHERE request_id = p_request_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Checkout record not found';
    END IF;

    IF v_order.status = 'paid' THEN
        RETURN false;
    END IF;

    IF v_order.provider IS DISTINCT FROM 'alqaseh'
       OR v_order.alqaseh_environment IS DISTINCT FROM 'production'
       OR v_order.status <> 'pending'
       OR v_order.provider_payment_id
           IS DISTINCT FROM p_payment_id
       OR v_order.amount_iqd <> p_amount_iqd
       OR v_order.currency <> p_currency
       OR p_currency <> 'IQD'
    THEN
        RAISE EXCEPTION 'Payment verification mismatch';
    END IF;

    -- Serialize entitlement changes.
    PERFORM 1
    FROM public.users
    WHERE id = v_order.user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Purchase user not found';
    END IF;

    IF v_order.kind = 'book' THEN

        IF v_order.book_id IS NULL
           OR NOT EXISTS (
               SELECT 1
               FROM public.books b
               WHERE b.id::text = v_order.book_id
           )
        THEN
            RAISE EXCEPTION 'Purchased book not found';
        END IF;

        -- The duration was snapshotted before checkout.
        v_book_months := COALESCE(
            v_order.book_duration_months, 3
        );

        -- 12 is retained only for historical checkouts.
        -- New book checkout accepts 3, 6 and 9.
        IF v_book_months NOT IN (3, 6, 9, 12) THEN
            RAISE EXCEPTION 'Invalid book duration';
        END IF;

        INSERT INTO public.qz_user_book_licenses (
            user_id,
            book_id,
            granted_at,
            expires_at
        )
        VALUES (
            v_order.user_id,
            v_order.book_id,
            v_now,
            v_now + make_interval(months => v_book_months)
        )
        ON CONFLICT (user_id, book_id)
        DO UPDATE SET
            granted_at = EXCLUDED.granted_at,
            expires_at = EXCLUDED.expires_at;

    ELSIF v_order.kind = 'plan' THEN

        IF v_order.plan_slug NOT IN ('premium', 'platinum')
           OR v_order.months NOT IN (3, 6, 12)
        THEN
            RAISE EXCEPTION 'Invalid subscription product';
        END IF;

        -- Keep the previously repaired subscription logic.
        SELECT COALESCE(MAX(s.expires_at), v_now)
        INTO v_start
        FROM public.qz_user_plan_subscriptions s
        WHERE s.user_id = v_order.user_id
          AND s.speciality = v_order.speciality
          AND s.plan_slug = v_order.plan_slug
          AND s.starts_at <= v_now
          AND s.expires_at > v_now;

        v_start := GREATEST(v_start, v_now);

        INSERT INTO public.qz_user_plan_subscriptions (
            user_id,
            plan_slug,
            speciality,
            starts_at,
            expires_at
        )
        VALUES (
            v_order.user_id,
            v_order.plan_slug,
            v_order.speciality,
            v_start,
            v_start + make_interval(months => v_order.months)
        );

    ELSE
        RAISE EXCEPTION 'Unsupported payment product';
    END IF;

    UPDATE public.qz_card_checkouts
    SET status = 'paid',
        paid_at = v_now
    WHERE request_id = p_request_id;

    RETURN true;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.qz_confirm_plan_upgrade(p_request_id uuid, p_payment_id text, p_amount_iqd integer, p_currency text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_change public.qz_plan_upgrade_orders%ROWTYPE;
    v_checkout public.qz_card_checkouts%ROWTYPE;
    v_source public.qz_card_checkouts%ROWTYPE;
    v_previous public.qz_plan_upgrade_orders%ROWTYPE;

    v_now timestamptz;
    v_credit_basis integer;
    v_active_count integer;
    v_affected integer;
BEGIN
    IF auth.role() IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Trusted backend only';
    END IF;

    SELECT *
    INTO v_change
    FROM public.qz_plan_upgrade_orders
    WHERE request_id = p_request_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Upgrade not found';
    END IF;

    -- Serialize membership changes for this user.
    PERFORM 1
    FROM public.users
    WHERE id = v_change.user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'User not found';
    END IF;

    SELECT *
    INTO v_change
    FROM public.qz_plan_upgrade_orders
    WHERE request_id = p_request_id
    FOR UPDATE;

    SELECT *
    INTO v_checkout
    FROM public.qz_card_checkouts
    WHERE request_id = p_request_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Checkout not found';
    END IF;

    -- Duplicate provider notifications have no effect.
    IF v_change.status = 'paid'
       AND v_checkout.status = 'paid'
    THEN
        RETURN false;
    END IF;

    IF v_change.status <> 'pending'
       OR v_checkout.status <> 'pending'
       OR v_checkout.provider IS DISTINCT FROM 'alqaseh'
       OR v_checkout.alqaseh_environment IS DISTINCT FROM 'production'
       OR v_checkout.provider_payment_id
           IS DISTINCT FROM p_payment_id
       OR v_checkout.user_id <> v_change.user_id
       OR v_checkout.speciality <> v_change.speciality
       OR v_checkout.kind <> 'plan'
       OR v_checkout.plan_slug <> v_change.target_plan_slug
       OR v_checkout.months <> v_change.target_months
       OR v_checkout.amount_iqd <> v_change.net_iqd
       OR p_amount_iqd <> v_change.net_iqd
       OR v_checkout.currency <> 'IQD'
       OR p_currency <> 'IQD'
    THEN
        RAISE EXCEPTION 'Verified payment does not match upgrade';
    END IF;

    -- Enforce upgrade direction again at confirmation.
    IF v_change.source_plan_slug NOT IN ('premium', 'platinum')
       OR v_change.target_plan_slug NOT IN ('premium', 'platinum')
       OR v_change.target_months NOT IN (3, 6, 12)
       OR (
           v_change.source_plan_slug = 'platinum'
           AND v_change.target_plan_slug = 'premium'
       )
    THEN
        RAISE EXCEPTION 'Invalid plan transition';
    END IF;

    SELECT *
    INTO v_source
    FROM public.qz_card_checkouts
    WHERE request_id = v_change.source_paid_request_id;

    IF NOT FOUND
       OR v_source.status <> 'paid'
       OR v_source.provider IS DISTINCT FROM 'alqaseh'
       OR v_source.alqaseh_environment IS DISTINCT FROM 'production'
       OR v_source.user_id <> v_change.user_id
       OR v_source.speciality <> v_change.speciality
       OR v_source.kind <> 'plan'
       OR v_source.plan_slug <> v_change.source_plan_slug
       OR v_source.paid_at <> v_change.source_starts_at
       OR v_source.amount_iqd <>
          v_change.source_paid_amount_iqd
    THEN
        RAISE EXCEPTION 'Original payment mismatch';
    END IF;

    IF v_source.months NOT IN (3, 6, 12)
       OR v_change.target_months < v_source.months
       OR (
           v_change.target_plan_slug =
               v_change.source_plan_slug
           AND v_change.target_months <= v_source.months
       )
       OR (
           v_change.source_plan_months IS NOT NULL
           AND v_change.source_plan_months <>
               v_source.months
       )
    THEN
        RAISE EXCEPTION 'Duration upgrade is not permitted';
    END IF;

    -- Revalidate the previous term's complete value.
    SELECT *
    INTO v_previous
    FROM public.qz_plan_upgrade_orders
    WHERE request_id = v_change.source_paid_request_id;

    IF FOUND THEN
        IF v_previous.status <> 'paid'
           OR v_previous.target_plan_slug <>
              v_change.source_plan_slug
           OR v_previous.target_months <> v_source.months
           OR v_previous.user_id <> v_change.user_id
           OR v_previous.speciality <> v_change.speciality
           OR v_previous.activated_at IS DISTINCT FROM
              v_change.source_starts_at
        THEN
            RAISE EXCEPTION
                'Previous upgrade accounting mismatch';
        END IF;

        v_credit_basis := v_previous.gross_iqd;
    ELSE
        v_credit_basis := v_source.amount_iqd;
    END IF;

    IF v_credit_basis <= 0
       OR (
           v_change.source_credit_basis_iqd IS NOT NULL
           AND v_change.source_credit_basis_iqd <>
               v_credit_basis
       )
       OR v_change.credit_iqd < 0
       OR v_change.credit_iqd > v_credit_basis
       OR v_change.gross_iqd - v_change.credit_iqd <>
          v_change.net_iqd
    THEN
        RAISE EXCEPTION 'Upgrade credit mismatch';
    END IF;

    v_now := clock_timestamp();

    -- Exactly one active membership must remain.
    SELECT count(*)
    INTO v_active_count
    FROM public.qz_user_plan_subscriptions s
    WHERE s.user_id = v_change.user_id
      AND s.speciality = v_change.speciality
      AND s.starts_at <= v_now
      AND s.expires_at > v_now;

    IF v_active_count <> 1 THEN
        RAISE EXCEPTION
            'Membership changed while payment was pending';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.qz_user_plan_subscriptions s
        WHERE s.user_id = v_change.user_id
          AND s.speciality = v_change.speciality
          AND s.plan_slug = v_change.source_plan_slug
          AND s.starts_at = v_change.source_starts_at
          AND s.expires_at = v_change.source_expires_at
          AND s.starts_at <= v_now
          AND s.expires_at > v_now
    ) THEN
        RAISE EXCEPTION 'Original membership changed';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.qz_user_plan_subscriptions s
        WHERE s.user_id = v_change.user_id
          AND s.speciality = v_change.speciality
          AND s.starts_at > v_now
          AND s.expires_at > v_now
    ) THEN
        RAISE EXCEPTION 'Future membership conflict';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.qz_admin_plan_overrides o
        WHERE o.user_id = v_change.user_id
          AND o.starts_at <= v_now
          AND (
              o.expires_at IS NULL
              OR o.expires_at > v_now
          )
    ) THEN
        RAISE EXCEPTION 'Administrative override conflict';
    END IF;

    -- Prevent using the same original credit twice.
    IF EXISTS (
        SELECT 1
        FROM public.qz_plan_upgrade_orders o
        WHERE o.source_paid_request_id =
              v_change.source_paid_request_id
          AND o.request_id <> p_request_id
          AND o.status = 'paid'
    ) THEN
        RAISE EXCEPTION 'Credit already used';
    END IF;

    -- End the old term at the exact upgrade timestamp.
    UPDATE public.qz_user_plan_subscriptions
    SET expires_at = v_now
    WHERE user_id = v_change.user_id
      AND speciality = v_change.speciality
      AND plan_slug = v_change.source_plan_slug
      AND starts_at = v_change.source_starts_at
      AND expires_at = v_change.source_expires_at;

    GET DIAGNOSTICS v_affected = ROW_COUNT;

    IF v_affected <> 1 THEN
        RAISE EXCEPTION 'Could not end old subscription';
    END IF;

    -- Start the FULL new term immediately.
    INSERT INTO public.qz_user_plan_subscriptions (
        user_id,
        plan_slug,
        speciality,
        starts_at,
        expires_at
    )
    VALUES (
        v_change.user_id,
        v_change.target_plan_slug,
        v_change.speciality,
        v_now,
        v_now + make_interval(
            months => v_change.target_months
        )
    );

    UPDATE public.qz_card_checkouts
    SET status = 'paid',
        paid_at = v_now
    WHERE request_id = p_request_id;

    UPDATE public.qz_plan_upgrade_orders
    SET status = 'paid',
        activated_at = v_now
    WHERE request_id = p_request_id;

    RETURN true;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.qz_plan_change_quote(p_target_plan_slug text, p_months integer, p_create boolean DEFAULT false, p_max_amount_iqd integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_uid uuid := auth.uid();
    v_now timestamptz;
    v_speciality text;

    v_current public.qz_user_plan_subscriptions%ROWTYPE;
    v_active_count integer;

    v_source_request uuid;
    v_source_paid integer;
    v_source_months integer;
    v_source_count integer;
    v_previous public.qz_plan_upgrade_orders%ROWTYPE;
    v_credit_basis integer;

    v_target text := lower(btrim(p_target_plan_slug));
    v_gross integer;
    v_credit integer;
    v_net integer;

    v_request uuid;
    v_result jsonb;
BEGIN
    IF v_uid IS NULL
       OR auth.role() <> 'authenticated'
    THEN
        RAISE EXCEPTION 'Sign in required';
    END IF;

    IF v_target NOT IN ('premium', 'platinum')
       OR v_target IS NULL
       OR p_months NOT IN (3, 6, 12)
       OR p_months IS NULL
    THEN
        RAISE EXCEPTION 'Invalid upgrade selection';
    END IF;

    -- Serialise concurrent quote creation for a user.
    IF p_create THEN
        SELECT u.speciality INTO v_speciality
        FROM public.users u
        WHERE u.id = v_uid
        FOR UPDATE;
    ELSE
        SELECT u.speciality INTO v_speciality
        FROM public.users u
        WHERE u.id = v_uid;
    END IF;

    IF NOT FOUND
       OR NULLIF(btrim(v_speciality), '') IS NULL
    THEN
        RAISE EXCEPTION 'Account specialty not found';
    END IF;

    v_now := clock_timestamp();

    -- Administrative grants are not refundable
    -- monetary purchases.
    IF EXISTS (
        SELECT 1
        FROM public.qz_admin_plan_overrides o
        WHERE o.user_id = v_uid
          AND o.starts_at <= v_now
          AND (
              o.expires_at IS NULL
              OR o.expires_at > v_now
          )
    ) THEN
        RAISE EXCEPTION
            'Administratively assigned plans require support';
    END IF;

    -- Exactly one current subscription is required.
    SELECT count(*)
    INTO v_active_count
    FROM public.qz_user_plan_subscriptions s
    WHERE s.user_id = v_uid
      AND s.speciality = v_speciality
      AND s.starts_at <= v_now
      AND s.expires_at > v_now;

    IF v_active_count <> 1 THEN
        RAISE EXCEPTION
            'Exactly one active paid plan is required';
    END IF;

    SELECT s.*
    INTO v_current
    FROM public.qz_user_plan_subscriptions s
    WHERE s.user_id = v_uid
      AND s.speciality = v_speciality
      AND s.starts_at <= v_now
      AND s.expires_at > v_now;

    -- Scheduled future terms need separate handling.
    IF EXISTS (
        SELECT 1
        FROM public.qz_user_plan_subscriptions s
        WHERE s.user_id = v_uid
          AND s.speciality = v_speciality
          AND s.starts_at > v_now
          AND s.expires_at > v_now
    ) THEN
        RAISE EXCEPTION
            'Scheduled subscriptions must be resolved first';
    END IF;

    IF v_current.plan_slug NOT IN ('premium', 'platinum') THEN
        RAISE EXCEPTION 'Current plan cannot be upgraded';
    END IF;

    -- Locate the exact successful payment funding
    -- the active subscription.
    SELECT count(*)
    INTO v_source_count
    FROM public.qz_card_checkouts c
    WHERE c.user_id = v_uid
      AND c.speciality = v_speciality
      AND c.kind = 'plan'
      AND c.plan_slug = v_current.plan_slug
      AND c.status = 'paid'
      AND c.provider = 'alqaseh'
      AND c.alqaseh_environment = 'production'
      AND c.paid_at = v_current.starts_at;

    IF v_source_count <> 1 THEN
        RAISE EXCEPTION
            'Current plan payment cannot be uniquely identified';
    END IF;

    SELECT
        c.request_id,
        c.amount_iqd,
        c.months
    INTO
        v_source_request,
        v_source_paid,
        v_source_months
    FROM public.qz_card_checkouts c
    WHERE c.user_id = v_uid
      AND c.speciality = v_speciality
      AND c.kind = 'plan'
      AND c.plan_slug = v_current.plan_slug
      AND c.status = 'paid'
      AND c.provider = 'alqaseh'
      AND c.alqaseh_environment = 'production'
      AND c.paid_at = v_current.starts_at;

    -- Validate the original, unmodified duration.
    IF v_source_months IS NULL
       OR v_source_months NOT IN (3, 6, 12)
       OR v_source_paid IS NULL
       OR v_source_paid <= 0
       OR abs(extract(epoch FROM (
            v_current.expires_at -
            (
                v_current.starts_at +
                make_interval(months => v_source_months)
            )
       ))) > 1
    THEN
        RAISE EXCEPTION
            'Subscription dates require reconciliation';
    END IF;

    -- A lower tier is never an upgrade.
    IF v_current.plan_slug = 'platinum'
       AND v_target = 'premium'
    THEN
        RAISE EXCEPTION 'Downgrading is not allowed';
    END IF;

    -- A shorter duration is not allowed.
    IF p_months < v_source_months THEN
        RAISE EXCEPTION
            'Cannot reduce the subscription duration';
    END IF;

    -- Same tier and same period is not an upgrade.
    IF v_target = v_current.plan_slug
       AND p_months <= v_source_months
    THEN
        RAISE EXCEPTION
            'Choose a longer duration or higher plan';
    END IF;

    -- Previously upgraded subscriptions carry
    -- the FULL value of their purchased term:
    -- previous net cash payment + transferred credit.
    SELECT o.*
    INTO v_previous
    FROM public.qz_plan_upgrade_orders o
    WHERE o.request_id = v_source_request;

    IF FOUND THEN
        IF v_previous.status <> 'paid'
           OR v_previous.user_id <> v_uid
           OR v_previous.speciality <> v_speciality
           OR v_previous.target_plan_slug <> v_current.plan_slug
           OR v_previous.target_months <> v_source_months
           OR v_previous.activated_at <>
              v_current.starts_at
        THEN
            RAISE EXCEPTION
                'Previous upgrade requires reconciliation';
        END IF;

        v_credit_basis := v_previous.gross_iqd;
    ELSE
        v_credit_basis := v_source_paid;
    END IF;

    IF v_credit_basis IS NULL OR v_credit_basis <= 0 THEN
        RAISE EXCEPTION 'Invalid original subscription value';
    END IF;

    -- The current subscription's credit cannot
    -- have been consumed by another upgrade.
    IF EXISTS (
        SELECT 1
        FROM public.qz_plan_upgrade_orders o
        WHERE o.source_paid_request_id = v_source_request
          AND o.status = 'paid'
    ) THEN
        RAISE EXCEPTION 'Subscription credit already consumed';
    END IF;

    -- Look up the actual configured new plan price.
    IF NOT EXISTS (
        SELECT 1
        FROM public.qz_specialty_plans p
        WHERE p.speciality = v_speciality
          AND p.plan_slug = v_target
          AND p.enabled = true
    ) THEN
        RAISE EXCEPTION 'Selected plan unavailable';
    END IF;

    SELECT p.amount_iqd
    INTO v_gross
    FROM public.qz_specialty_plan_prices p
    WHERE p.speciality = v_speciality
      AND p.plan_slug = v_target
      AND p.months = p_months
      AND p.enabled = true;

    IF NOT FOUND OR v_gross IS NULL OR v_gross <= 0 THEN
        RAISE EXCEPTION 'New plan price unavailable';
    END IF;

    -- Exact unused value based on real timestamps.
    v_credit := round(
        v_credit_basis::numeric *
        extract(epoch FROM (
            v_current.expires_at - v_now
        )) /
        extract(epoch FROM (
            v_current.expires_at - v_current.starts_at
        ))
    )::integer;

    v_credit := least(
        v_credit_basis,
        greatest(0, v_credit)
    );

    v_net := v_gross - v_credit;

    IF v_net <= 0 THEN
        RAISE EXCEPTION
            'Credit covers the price; manual review required';
    END IF;

    IF p_create AND (
        p_max_amount_iqd IS NULL
        OR v_net > p_max_amount_iqd
    ) THEN
        RAISE EXCEPTION
            'Price changed; review your upgrade quote';
    END IF;

    v_result := jsonb_build_object(
        'current_plan', v_current.plan_slug,
        'current_months', v_source_months,
        'current_starts_at', v_current.starts_at,
        'current_expires_at', v_current.expires_at,
        'target_plan', v_target,
        'target_months', p_months,
        'speciality', v_speciality,
        'gross_iqd', v_gross,
        'credit_basis_iqd', v_credit_basis,
        'credit_iqd', v_credit,
        'net_iqd', v_net,
        'estimated_new_expires_at',
            v_now + make_interval(months => p_months)
    );

    IF NOT p_create THEN
        RETURN v_result;
    END IF;

    -- Avoid simultaneous unresolved upgrade checkouts.
    IF EXISTS (
        SELECT 1
        FROM public.qz_plan_upgrade_orders o
        WHERE o.user_id = v_uid
          AND o.speciality = v_speciality
          AND o.status IN ('created', 'pending')
    ) THEN
        RAISE EXCEPTION
            'An upgrade payment is already pending';
    END IF;

    v_request := pg_catalog.gen_random_uuid();

    INSERT INTO public.qz_card_checkouts (
        request_id,
        user_id,
        speciality,
        kind,
        plan_slug,
        months,
        amount_iqd,
        currency,
        status,
        provider,
        alqaseh_environment
    )
    VALUES (
        v_request,
        v_uid,
        v_speciality,
        'plan',
        v_target,
        p_months,
        v_net,
        'IQD',
        'created',
        'alqaseh',
        'production'
    );

    INSERT INTO public.qz_plan_upgrade_orders (
        request_id,
        user_id,
        speciality,
        source_plan_slug,
        source_plan_months,
        source_starts_at,
        source_expires_at,
        source_paid_request_id,
        source_paid_amount_iqd,
        source_credit_basis_iqd,
        target_plan_slug,
        target_months,
        gross_iqd,
        credit_iqd,
        net_iqd,
        quoted_at,
        quote_expires_at,
        status
    )
    VALUES (
        v_request,
        v_uid,
        v_speciality,
        v_current.plan_slug,
        v_source_months,
        v_current.starts_at,
        v_current.expires_at,
        v_source_request,
        v_source_paid,
        v_credit_basis,
        v_target,
        p_months,
        v_gross,
        v_credit,
        v_net,
        v_now,
        v_now + interval '15 minutes',
        'created'
    );

    RETURN v_result || jsonb_build_object(
        'request_id', v_request
    );
END;
$function$
;
