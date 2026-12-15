CREATE TABLE IF NOT EXISTS public.qz_meta_event_delivery (
 event_id text PRIMARY KEY, event_name text NOT NULL CHECK(event_name IN ('CompleteRegistration','InitiateCheckout','Purchase')),
 status text NOT NULL CHECK(status IN ('sending','sent','failed')),
 attempts integer NOT NULL DEFAULT 1 CHECK(attempts BETWEEN 1 AND 3),
 updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.qz_meta_event_delivery ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.qz_meta_event_delivery FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT,UPDATE ON public.qz_meta_event_delivery TO service_role;
