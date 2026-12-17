-- REVIEW-ONLY foundation. Do not apply to production until the gateway's
-- merchant-initiated recurring payment contract is confirmed and tested.
-- No triggers, charge workers, active authorizations or customer data.
BEGIN;
CREATE SCHEMA qz_billing_private;
REVOKE ALL ON SCHEMA qz_billing_private FROM PUBLIC, anon, authenticated;
CREATE TABLE qz_billing_private.renewal_authorizations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.users(id),
  source_checkout_id uuid NOT NULL REFERENCES public.qz_card_checkouts(request_id),
  speciality text NOT NULL CHECK (btrim(speciality) <> ''),
  plan_slug text NOT NULL CHECK (plan_slug IN ('premium','platinum')),
  months integer NOT NULL CHECK (months IN (3,6,12)),
  amount_iqd integer NOT NULL CHECK (amount_iqd > 0),
  currency text NOT NULL DEFAULT 'IQD' CHECK (currency = 'IQD'),
  provider text NOT NULL CHECK (provider IN ('alqaseh')),
  environment text NOT NULL CHECK (environment IN ('sandbox','production')),
  consent_version text NOT NULL CHECK (btrim(consent_version) <> ''),
  consented_at timestamptz NOT NULL,
  next_due_at timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','active','paused','cancelled')),
  -- Opaque reference only, never raw card details; final storage strategy
  -- depends on provider contract. Never expose it to browsers or logs.
  provider_mandate_ref text,
  cancelled_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (status <> 'active' OR nullif(btrim(provider_mandate_ref),'') IS NOT NULL),
  CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL))
);
CREATE UNIQUE INDEX renewal_one_open_authorization
ON qz_billing_private.renewal_authorizations(user_id,speciality)
WHERE status IN ('pending','active','paused');

CREATE TABLE qz_billing_private.renewal_cycles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  authorization_id uuid NOT NULL REFERENCES qz_billing_private.renewal_authorizations(id),
  due_at timestamptz NOT NULL,
  amount_iqd integer NOT NULL CHECK (amount_iqd > 0),
  currency text NOT NULL DEFAULT 'IQD' CHECK (currency = 'IQD'),
  checkout_request_id uuid UNIQUE REFERENCES public.qz_card_checkouts(request_id),
  status text NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','processing','unknown','paid','failed','cancelled')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (authorization_id,due_at),
  CHECK (status NOT IN ('processing','unknown','paid') OR checkout_request_id IS NOT NULL)
);
ALTER TABLE qz_billing_private.renewal_authorizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE qz_billing_private.renewal_cycles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA qz_billing_private FROM PUBLIC, anon, authenticated;
-- Intentionally no client policies or service-role API exposure.
-- A future backend-only integration must verify paid source checkout ownership,
-- consent, matching product/price/environment, and provider mandate before
-- activation; lock and recheck cancellation immediately before charging.
COMMIT;
