# Al-Qaseh production activation checklist

This branch prepares the existing direct Al-Qaseh integration for both sandbox and production. It **does not** change the live payment environment until the server is explicitly configured.

## Before the switch
- Obtain Al-Qaseh confirmation that the merchant account and settlement wallet are active and approved for production (not a temporary wallet).
- Production API history returned HTTP 200 using merchant credentials; a 1,000 IQD unpaid checkout opened on the production hosted page with merchant QUIZARD. Live payment and settlement remain unverified.
- Put the production Client ID and Client Secret into Supabase Edge Function secrets, **never** in GitHub or public JavaScript.
- Set the following Supabase secrets:
  - `ALQASEH_ENVIRONMENT=production` (set only after deployment and release checks)
  - `ALQASEH_PRODUCTION_API_URL=https://api.alqaseh.com/v1`
  - `ALQASEH_PRODUCTION_PAY_URL=https://pay.alqaseh.com/pay/`
  - `ALQASEH_PRODUCTION_CLIENT_ID=<production client ID>`
  - `ALQASEH_PRODUCTION_CLIENT_SECRET=<production client secret>`
- Confirm `QUIZARD_RETURN_URL=https://quizardiq.com/payment-result.html`, HTTPS.
- Redeploy **all** Al-Qaseh Edge Functions that import `_shared/alqaseh.ts`: `alqaseh-start-checkout`, `alqaseh-start-book-checkout`, `alqaseh-start-plan-upgrade`, `alqaseh-verify-payment`, `alqaseh-payment-webhook`.
- Check deployed webhook function is public to Al-Qaseh (`verify_jwt = false`); it validates the payment via the authenticated payment-history API.
- Test a low-value real payment only after merchant activation; verify order ID, amount, currency, settlement status, subscription activation and refunds.

## Rollback
Keep existing sandbox credentials separate. Do not switch verification back to sandbox while live payments are pending; pause new checkouts first and reconcile outstanding payments.

## Important
The production URLs were verified by the merchant's local tests. Before activation, reconcile outstanding sandbox orders and review production-only entitlement handling and the existing public sandbox test endpoints. No live API keys were committed. Production data must not be inserted into HTML, GitHub, frontend JS, or test logs.
