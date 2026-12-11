# ProofPort 0.6.0 provider and release acceptance checklist

Use only a dedicated Preview/test environment. Do not run these steps against production until the project owner explicitly approves production credentials and release.

## Before enabling provider-backed features

- [ ] In Supabase Edge Function Secrets, add `GROQ_API_KEY` and optionally `GROQ_MODEL=openai/gpt-oss-120b`.
- [ ] Add Paystack test credentials as `PAYSTACK_SECRET_KEY=sk_test_...`, `PAYSTACK_WEBHOOK_SECRET=whsec_...`, and `PAYSTACK_MODE=test`.
- [ ] Add an HTTPS `PAYSTACK_CALLBACK_URL` on the Preview host if a fixed callback is required.
- [ ] In Paystack's API configuration, set the webhook URL to `https://cszkhqmdfvhvyxfqpcyv.supabase.co/functions/v1/paystack-webhook`.
- [ ] In `public.proofport_plan_catalog`, set the approved NGN price in kobo and activate only the plan being tested. Keep all other plans inactive.
- [ ] Confirm Supabase Auth email confirmation and redirect URLs are set for the Preview URL.
- [ ] Enable leaked-password protection in Supabase Auth security settings.
- [ ] Do not copy provider secrets into GitHub, Vercel `VITE_*` variables, browser storage, or chat messages.

## AI acceptance

- [ ] With no Groq secret, confirm the Edge Function fails closed and the UI provides local rules-based guidance.
- [ ] Add the Groq API key to Supabase Function Secrets.
- [ ] Sign in as a user with access to a synthetic test workspace and submit a query about the exact supplier metadata in that workspace.
- [ ] Confirm the function returns a non-empty response from the Groq Chat Completions API.
- [ ] Confirm the answer references only supplied workspace metadata and clearly describes document matches as suggestions, not verification.
- [ ] Confirm the function does not send file bytes or private document contents to the AI provider.
- [ ] Confirm another authenticated tenant receives 403 for a workspace they do not belong to.

## Paystack test-mode acceptance

- [ ] Confirm the plan screen disables inactive/empty-price plans.
- [ ] Configure one approved test amount in NGN kobo and activate only that plan.
- [ ] Sign in as the workspace owner/admin and initialize checkout. Confirm the browser receives only Paystack's hosted HTTPS checkout URL.
- [ ] Complete a Paystack test payment. Confirm the return URL alone leaves the plan pending until server verification/webhook processing.
- [ ] Confirm the webhook accepts a valid, fresh `Paystack-Signature` and rejects a missing, altered, malformed, or stale signature.
- [ ] Confirm the handler calls Paystack's Verify Transaction API and checks `data.status=success`, reference, amount, currency, and customer email against the pending attempt.
- [ ] Replay the same event and confirm the subscription is not extended twice.
- [ ] Confirm an amount/currency/customer mismatch does not activate a plan.
- [ ] Confirm another workspace cannot read this workspace's attempts.
- [ ] Repeat with a failed/abandoned test checkout; no plan should activate.

## Signup and tenant isolation acceptance

- [ ] Run `npm run test:onboarding` in CI; it mocks Supabase to exercise the public CTA, signup form, first-business selector, free plan, profile editor, and profile save.
- [ ] Run `tests/onboarding_signup_flow.sql` in the Supabase SQL editor; this tests the real Auth signup trigger and owner-scoped writes in a rollback transaction.
- [ ] Run `tests/rls_isolation.sql`, `tests/proofport_portfolio_isolation.sql`, and `tests/security_storage_policies.sql`.
- [ ] Verify bucket is private, upload limit is 10 MB, MIME types are constrained, tenant folder is required, uploads are owner/admin/member, downloads require membership, and delete is owner/admin.
- [ ] Verify viewers can read but cannot update business metadata or documents.

## Explicit not-yet-live items

- Real Groq responses remain unverified until the secret is set and a signed-in test request is made. OpenAI is intentionally not called; its integration is on hold.
- Real Paystack API checkout and webhook delivery remain unverified until test credentials and approved prices are configured.
- Recurring automatic billing, refunds, invoices, cancellation, and tax receipts are not in this integration.
- Production deployment remains a separately approved action.
