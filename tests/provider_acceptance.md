# ProofPort 0.6.0 provider and release acceptance checklist

Use only a dedicated Preview/test environment. Do not run these steps against production until the project owner explicitly approves production credentials and release.

## Before enabling provider-backed features

- [ ] In Supabase Edge Function Secrets, add `GROQ_API_KEY` and optionally `GROQ_MODEL=openai/gpt-oss-120b`.
- [ ] Add Paystack test credentials as `PAYSTACK_SECRET_KEY=sk_test_...`, `PAYSTACK_WEBHOOK_SECRET=whsec_...`, and `PAYSTACK_MODE=test`. Never use `sk_live_...` in the Preview test flow.
- [ ] Add an HTTPS `PAYSTACK_CALLBACK_URL` on the Preview host if a fixed callback is required.
- [ ] In Paystack's API configuration, set the webhook URL to `https://cszkhqmdfvhvyxfqpcyv.supabase.co/functions/v1/paystack-webhook`.
- [ ] Only after confirming `PAYSTACK_SECRET_KEY` is a test key and `PAYSTACK_MODE=test`, set `PROOFPORT_BILLING_CHECKOUT_ENABLED=true` in Supabase Edge Function Secrets for sandbox acceptance. Keep the flag unset/false for live charging until a separate production release authorisation.
- [x] Owner-approved production prices are already active in the ProofPort catalogue: Supplier ₦4,900, Business team ₦14,900, Consultant ₦24,900; all are 30-day plans. Do not mutate production catalogue rows for sandbox testing.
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

- [ ] Confirm the plan screen displays the three owner-approved 30-day prices and still rejects inactive/empty-price plans.
- [ ] Use the approved catalogue amount with `PAYSTACK_MODE=test` and a `sk_test_...` key in the dedicated Preview test flow. Do not change the live catalogue.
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
- Owner-approved prices are confirmed and published. Real Paystack API checkout and webhook delivery remain unverified until test credentials, the fail-closed gate and sandbox acceptance are complete.
- Recurring automatic billing, refunds, invoices, cancellation, and tax receipts are not in this integration.
- Production deployment remains a separately approved action.

## Supplier lifecycle and team membership acceptance

- [ ] With two synthetic accounts, confirm signup creates a profile, starter workspace, owner membership and default free plan.
- [ ] Confirm an owner can create a second workspace and only their own memberships appear in the workspace selector.
- [ ] Confirm a non-owner cannot invite/manage team members; owners/admins can list members; only owner can assign admin; admin cannot modify owner or another admin.
- [ ] Confirm new-user invite email is delivered through configured Supabase Auth SMTP and the invite redirect returns to the correct app host.
- [ ] Upload a document, replace it at a new private path, verify version increments, download an earlier version and restore it as a new current version.
- [ ] Run tests/proofport_lifecycle.sql in a rollback-only session; expect version=2, two history rows, passport revoked, zero cross-tenant rows, worker queue not selectable by authenticated and the expected in-app expiry alert.
- [ ] Confirm the scheduled proofport-expiry-notification-worker job is active and runs daily. Confirm in-app notifications can be marked read/dismissed by their own user only.
- [ ] Issue a Vendor Passport, verify the snapshot is immutable, revoke it as owner/admin, and confirm it remains as a revoked audit record.
- [ ] Export a full ZIP backup, inspect backup.json and original files, restore it to a test workspace, and verify records/checklists/document mappings are remapped correctly.
- [ ] Enable leaked-password protection in Supabase Auth. Keep real sensitive files out of pilot until malware scanning/content disarm and independent review are completed.

The browser onboarding suite uses mocked Supabase APIs; it is not a substitute for a real signed-in browser run with two real test accounts and test files.


## Workspace membership authorization

- [ ] Run tests/proofport_membership_security.sql: authenticated users can read their own membership rows but cannot directly insert, update or delete workspace membership rows.
- [ ] Confirm proofport_create_workspace can create a second workspace for the signed-in user and grants that user the owner role.
- [ ] Confirm all member invitations, role changes and removals are performed through the JWT-verified proofport-manage-members Edge Function; never expose service-role credentials in the browser.

## Snapshot printing and destructive workspace controls

- [ ] Print an issued Vendor Passport and confirm the printout uses its stored snapshot, shows its unique Passport number and status at export time, and is marked supplier-generated.
- [ ] Revoke a Passport and confirm the next printout clearly shows REVOKED. Previously printed or downloaded copies cannot be recalled.
- [ ] Confirm only owner/admin roles can run the destructive clear-workspace control.


## Opt-in workspace notification email acceptance

- [ ] Verify the sender domain in Resend and set `RESEND_API_KEY` and `PROOFPORT_EMAIL_FROM` in Supabase Edge Function Secrets.
- [ ] Configure Supabase Auth SMTP and allowed redirect URLs for registration, password recovery and member invitations.
- [ ] Deploy `proofport-email-delivery` only after the sender configuration is confirmed; it authenticates service-role invocations and reads only queued notification metadata.
- [ ] Configure a protected scheduler invocation using a service-role secret stored in Supabase Vault. Do not put the service key in Git, Vercel public variables or browser code.
- [ ] Create two synthetic workspace members: one with in-app only, one with email only. Confirm the first gets only the in-app item and the second receives one email delivery job.
- [ ] Confirm successful Resend response persists provider message ID and sent state; repeat the same worker call and confirm no second message is sent for the same queue item.
- [ ] Simulate rate-limit/5xx/timeouts and verify bounded retries, expired lease recovery and terminal failure state. Replay only with the operator-only RPC.
- [ ] Test disabled email preference suppresses queued sends and that a user can opt out again.
- [ ] Test delivery only to the current account email and ensure notification messages contain no document contents or private signed URLs.
- [ ] Verify Resend delivered/bounced/complained webhooks before claiming final delivered status. The current worker records provider acceptance, not mailbox delivery.

No actual Resend email has been sent from the current build. The queue schema and rollback tests are implemented and applied; the Edge Function and scheduler remain external-configuration/release tasks.


### Resend idempotency expiry safeguard

- [ ] Confirm the worker sends a stable per-delivery `Idempotency-Key` to Resend and persists the last provider-attempt timestamp before each send.
- [ ] Confirm ambiguous sends can be retried only within a 23-hour safety window, shorter than Resend's documented 24-hour idempotency-key retention.
- [ ] Confirm stale uncertain sends are moved to terminal operator review instead of being automatically resent or manually replayed after the idempotency window.


### Final send-boundary checks

- [ ] Change the email preference to off after a queue item is claimed but before the provider call; confirm the final database gate changes the job to `suppressed` and sends nothing.
- [ ] Change the account email after claim; confirm the worker uses the current profile email returned by the final gate rather than the stale address from its claim snapshot.
- [ ] Confirm the sender attempt timestamp is written before the provider call. Any ambiguous request older than 23 hours must move to operator review and cannot be automatically resent or manually replayed.

The database regression for these controls passed using synthetic rows and rollback. External email delivery remains unconfigured.


## Public Help Centre acceptance

- [ ] Check the public FAQ accurately describes document matching, Passport status, consultant access, file restrictions, notifications, AI scope and payment status.
- [ ] Confirm Plans displays Supplier ₦4,900, Business team ₦14,900 and Consultant ₦24,900 per 30 days, while clearly stating that no live charges are enabled.
- [ ] Confirm signed-in Help & Support shortcuts open the profile/settings, evidence vault, buyer checklists and Vendor Passport pages.
- [ ] Publish a real operator identity, reviewed Privacy Policy/Terms, and staffed support contact before commercial launch. The current app intentionally does not invent these details; a support mailbox and formal response process remain unconfigured.


### Configurable expiry windows

- [ ] In one workspace, configure one member for 14 days and expiry day and another for 30 days only.
- [ ] Create synthetic documents whose expiry dates trigger each window and run the expiry worker.
- [ ] Confirm each member receives only the alerts they selected and that an empty array disables that member's expiry alerts.
- [ ] Confirm existing users retain [30, 7, 0] defaults and can change settings from Notifications.
- [ ] Confirm repeated worker runs do not create duplicate reminders for the same member/document/window/expiry date.

The rollback database regression for per-member windows passed; actual scheduled production notification delivery still requires the worker configuration described above.


### CSV import acceptance

- [ ] Import a synthetic CSV with quoted commas, embedded line breaks and doubled quote characters.
- [ ] Confirm a valid record is imported and malformed date/amount/type rows are skipped with an accurate count.
- [ ] Confirm same-reference and same-content suspected duplicates are flagged for confirmation.
- [ ] Confirm a different workspace currency is rejected rather than silently converted.
- [ ] Confirm spreadsheet formula prefixes are neutralised in exported files.
- [ ] Confirm over-5 MB files and over-20,000-row input are rejected.

The shared parser, normaliser, fingerprint and safe CSV exporter helpers have automated unit tests in the one-command CI suite. Real workspace CSV import still needs acceptance in a fresh Preview.
