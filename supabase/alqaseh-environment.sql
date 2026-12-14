-- Track payment environment independently of the currently configured gateway.
ALTER TABLE public.qz_card_checkouts ADD COLUMN IF NOT EXISTS alqaseh_environment text CHECK (alqaseh_environment IN ('sandbox', 'production'));
-- Existing Al-Qaseh checkouts were created using the deployed UAT adapter.
UPDATE public.qz_card_checkouts SET alqaseh_environment = 'sandbox' WHERE provider = 'alqaseh' AND alqaseh_environment IS NULL;
