# Quizard recurring billing — development checkpoint

Status: NOT ENABLED. No existing student is enrolled. This branch is not deployed.

## Verified production architecture (2026-12-17)
- Deployed qi-start-checkout and qi-payment-webhook return HTTP 410 (retired sandbox).
- alqaseh-start-checkout uses hosted payment contexts; shared adapter sends transaction_type Retail with one-hour checkout token. This token is NOT proven to be a reusable card authorization.
- qz_card_checkouts stores the server-side order snapshot. qz_confirm_card_payment accepts verified pending Al-Qaseh production payments, locks entitlement changes and is idempotent on a paid checkout.
- qz_user_plan_subscriptions records speciality, plan and start/end dates. Current cron jobs check expiry, not renewals.
- The present start-checkout rejects an active subscription; do not bypass this guard for normal user checkouts.

## Provider gate (blocking)
Ask Al-Qaseh for merchant-level recurring/MIT enablement, hosted first-payment opt-in and reusable mandate reference, server-to-server recurring charge API, supported cards, authenticated webhook/status lookup, idempotency/reconciliation, mandate cancellation, pricing and sandbox test fixtures. Their public payment context docs do not establish this contract. Do not reuse a hosted payment token. Never handle PAN/CVV. Qi docs describe recurrent token payments but the current Qi functions are retired; a new production integration would need separate authorization and testing.

## Draft foundation
See auto-renewal-foundation.sql. It is intentionally outside migrations; not executed. Private, RLS-enabled tables for explicit consent and one renewal cycle per due date. No workers or payment endpoints. The final adapter and encrypted/token-vault storage depend on the verified gateway contract.

## Required launch flow
1. Unchecked opt-in at checkout: exact price, interval, next date and how to cancel. Arabic/English consent version. Existing subscribers are off by default; gift/manual grants excluded.
2. Activate only after provider mandate confirmed AND initial payment verified; link it to the correct user, specialty, checkout, price, interval and environment. No client access to payment reference.
3. Send seven-day notice; pause rather than charge a higher or changed price without new explicit agreement.
4. Schedule one cycle per due date, atomically claim it, verify current entitlement, consent, amount and cancellation, and create one server-side order. Reconcile unknown/timeouts before any retry; reuse provider idempotency identifier where supported. No duplicate renewal when upgrade/manual payment already covers cycle.
5. Verify provider result server-side (order, amount, IQD, identity, status, environment), then use existing settlement logic only after integration review; account for already-scheduled future subscriptions. Advance next date from verified entitlement, not an unverified redirect. Failed payment never extends access; send notice and allow manual checkout.
6. Profile: renewal status, amount/date, cancel at any time before processing; preserve prepaid access. Pause or revoke old consent on upgrade, specialty/price change, cancellation or refund. Never charge old consent on new plan.

## Before production
Sandbox tests: initial consent/decline, success, cancellation before due, failure, timeout reconciliation, duplicate jobs/webhooks, upgrade collision, price change, cross-user access denial, test/live isolation, expiry handling. Review RLS and logs for leaks. Deploy behind a disabled-by-default backend flag. No live charge without explicit customer consent and merchant capability verification.
