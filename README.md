# ProofPort

ProofPort is a supplier-owned workspace for Nigerian SMEs and contractors to organise business documents, track expiry dates and prepare for buyer-specific onboarding and procurement requirements.

**Promise:** organise your business documents, track expiry dates and prepare the evidence a specific buyer requests—without rebuilding the paperwork every time.

## Current application foundation

This branch contains the 0.5.0 supplier-readiness update built on the 0.4.0 cloud foundation:

- Email/password sign-up and sign-in, password-reset email requests and recovery-session password updates with Supabase Auth.
- A starter workspace and owner membership created when a new Auth user is created.
- Supplier business profile, operating details and Vendor Passport.
- Private document vault with issue/expiry dates and signed downloads.
- Month-by-month document renewal calendar and downloadable CSV task list covering expired and next-90-day documents.
- Procurement checklists, source/review date, heuristic document suggestions and document-to-requirement mapping.
- Explainable 0–100 supplier-readiness score based on profile completeness, five core evidence groups, document freshness and buyer-specific checklist mappings. It is an organisation aid, not a tender-eligibility decision.
- Expanded printable Vendor Passport with evidence register, buyer-preparation summary and provenance disclaimers.
- Multi-business accounts: workspace selector and owner-only business creation; each business has separate workspace-scoped documents and records.
- Rule-based procurement guidance plus a persistent Groq-powered conversational procurement assistant. Conversations can be reopened and continued, with private per-member history scoped to the active supplier workspace; the assistant uses prior messages and workspace metadata, not uploaded file bytes.
- ProofPort subscription metadata, server-side Paystack initialization and verification, signature-checked webhook handling and atomic payment finalisation. The current feature branch adds durable minimal webhook receipts, duplicate-delivery tracking and bounded retry/dead-letter state; the updated Edge Function is not yet deployed. Checkout remains fail-closed while provider credentials and owner-approved plan prices are absent.
- Activity records, CSV import/export, full ZIP backup and owner/admin restore of current document originals.
- PostgreSQL Row Level Security policies that scope every supplier record by workspace membership; viewers are read-only, editors can create/update, and only owners/admins can delete.
- A private Storage bucket with workspace-folder access policies, short-lived signed downloads and conservative MIME/size checks.

## Local development

Requirements: Node.js 22 or later and npm.

```bash
npm install
cp .env.example .env.local
# Set VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY in .env.local
npm run dev
```

The Supabase project must first have the migrations in `supabase/migrations/` applied. The 0.5.0 feature branch adds `proofport_subscriptions` and the `proofport_create_workspace` RPC; these are separate from the Commerce platform's `commerce_*` schema. The `service_role` or Supabase secret key must never be placed in a browser environment variable.

## Checks

```bash
npm run test:all

# Or run an individual check while developing:
npm run check
npm run test:unit
npm run build
npm run test:smoke
npm run test:origin
npm run test:onboarding
```

`npm run test:smoke` checks the source UI shell at desktop and mobile sizes. `npm run test:origin` starts Vite and tests the actual application module graph over HTTP in Chromium, but uses no real credentials; real Auth, Storage and cross-account workflow E2E still require a secured test account/environment. Do not treat its result as production browser verification.


### One-command automated acceptance

Run `npm run test:all` (also the default `npm test`) to execute the complete local automated sequence: JavaScript syntax checks, all Node unit tests, production build, desktop/mobile shell smoke tests, the Vite HTTP-origin browser test, and the mocked signup-to-first-business browser journey. GitHub Actions additionally performs `npm audit --audit-level=high` and Deno type-checks all four deployed ProofPort Edge Function entrypoints.

This is the one-command **automated** acceptance suite. It deliberately does not charge a card, send real email, create a real customer, call the Groq/Paystack providers, mutate live workspace data, or claim that a mock is a live integration. SQL regression scripts in `tests/*.sql` are rollback-only database integration tests and must be run against the designated ProofPort project after reviewing their transaction boundaries; external provider and real-device checks are listed in `tests/provider_acceptance.md`.

## Configurable checklist completion

Each buyer checklist can set its own planning target (1–100%), choose whether optional requirements are included in the progress denominator, and choose whether expiring-soon evidence counts toward planning progress. Defaults are deliberately strict: 100%, optional requirements excluded, and expiring-soon evidence not counted. Only an explicit human-reviewed **Matched** item counts by default. These settings do not certify documents, establish tender eligibility, or predict buyer acceptance.

## Security and pilot limitations

- The `proofport-documents` bucket is private. The app creates short-lived signed download URLs only after the signed-in user can read the matching object under RLS.
- The current upload validation allows PDF, JPEG, PNG, DOCX, XLSX and CSV files up to 10 MB. Malware scanning and content disarm/reconstruction are not implemented.
- The procurement assistant Edge Function uses JWT verification. `GROQ_API_KEY` must be configured as a server-side Supabase Function secret. The conversation-history feature adds private RLS-protected conversation and message tables; browser users can insert their own user messages but cannot forge assistant messages. The assistant receives recent turns and workspace metadata only; uploaded file bytes are not sent. Apply the new conversation migration and deploy the updated Edge Function before enabling this feature in an environment.
- `proofport_subscriptions` is a plan/status foundation. Paystack server-side initialization, transaction verification, signed webhook handling and atomic finalisation code are present. The current feature branch also records signed webhook receipts before provider verification, tracks duplicate deliveries and stores bounded retry/dead-letter states; the updated Edge Function has not been deployed, and there is no scheduled internal worker or operator replay/reconciliation UI yet. Checkout remains disabled while plan prices and Paystack secrets are missing. No live payment was accepted in this release. Automatic recurring billing, cancellation, proration, refunds, chargebacks and invoices are not implemented. Clients have read-only access to subscription metadata.
- Authentication and workspace RLS are implemented, but independent application security review, abuse/rate-limit controls, operational monitoring, retention/deletion policy and recovery drills remain release gates.
- Full ZIP backup contains the supplier profile, activity records, buyer checklists, document metadata and each document's current original file. Owner/admin restore merges records and documents into the active workspace, regenerates document IDs and replaces the supplier profile without deleting existing records. Earlier document versions are not included. Legacy metadata-only JSON exports restore profile, activity and checklist information only; they cannot recreate document metadata or original files. This is an application-level workspace backup, not a full PostgreSQL disaster-recovery snapshot.
- Email confirmation, password-reset delivery, SMTP and allowed redirect URLs must be configured for the active Preview host before external users can complete account recovery or invitations. Add the Preview origin to Supabase Auth URL Configuration; reset requests use the current app origin as `redirectTo`.
- Do not use this build to collect highly sensitive identity, banking or health documents. Begin pilots with synthetic or redacted files until the security review is complete.

ProofPort helps suppliers prepare and organise evidence. It does not authenticate source documents, certify compliance, decide tender eligibility, submit bids or guarantee buyer acceptance.

## Release policy

The 1 January 2027 target is a controlled pilot target only. Production remains disabled until the release gates in [LAUNCH_ROADMAP.md](./LAUNCH_ROADMAP.md) are met and the owner explicitly authorises production deployment.

## 0.6.0 provider configuration and checkout verification

The current branch uses Groq as the active AI provider; the OpenAI API integration is on hold and receives no requests. The Supplier, Business team and Consultant prices have been confirmed by the owner and are published. Paystack checkout remains fail-closed until test-mode credentials, webhook verification and sandbox acceptance are complete.

### Configure Supabase Edge Function secrets

In the Supabase Dashboard for the ProofPort project, open **Edge Functions → Secrets** and add these values directly there (never commit them to GitHub or place them in a `VITE_*` variable):

| Secret | Purpose |
|---|---|
| `GROQ_API_KEY` | Enables real Groq chat-completion answers in the procurement assistant. |
| `GROQ_MODEL` | Optional Groq model ID; defaults to `openai/gpt-oss-120b` hosted by Groq. |
| `PAYSTACK_SECRET_KEY` | Paystack server API key. Start with a test key (`sk_test_...`). |
| `PAYSTACK_WEBHOOK_SECRET` | Paystack webhook signing secret (`whsec_...`). |
| `PAYSTACK_MODE` | Set to `test` for the first integration pass. |
| `PAYSTACK_CALLBACK_URL` | Optional HTTPS return URL for the Preview app. |

Supabase injects its own Supabase API keys into Edge Functions; do not create new secrets with the reserved `SUPABASE_` prefix. Edge Function secrets are configured in the Supabase Dashboard or by the Supabase CLI. See [Supabase Edge Function secrets](https://supabase.com/docs/guides/functions/secrets).

### Owner-approved plan prices

The owner confirmed the live catalogue prices on 17 December 2026. The designated ProofPort Bistre catalogue already contains these active 30-day plans; no database mutation was needed:

| Plan | Approved price | `amount_minor` (kobo) |
|---|---:|---:|
| Supplier | ₦4,900 | 490000 |
| Business team | ₦14,900 | 1490000 |
| Consultant | ₦24,900 | 2490000 |

Do not change the production catalogue during sandbox testing. Keep checkout disabled until Paystack test-mode credentials, webhook verification and reconciliation acceptance pass. Never use a live Paystack secret in the Preview test flow.

### Configure Paystack

Set the webhook URL in Paystack's Developers → API configuration to:

`https://cszkhqmdfvhvyxfqpcyv.supabase.co/functions/v1/paystack-webhook`

Generate the signing secret, configure it in Supabase, and keep the Paystack API secret as well for server-side transaction verification. The webhook checks the raw body against `Paystack-Signature`, enforces the five-minute timestamp window, checks all `v1` signatures during key rotation, then independently calls Paystack's Verify Transaction API. It only activates a subscription when the reference, status, amount, currency and payer email match the pending server-side attempt. See [Paystack webhook signatures](https://paystack.com/docs/payments/webhooks/) and [Paystack payment verification](https://paystack.com/docs/payments/verify-payments/).

This integration currently provisions a fixed paid period after one successful verified transaction. It does **not** yet implement recurring automatic billing, cancellation, prorations, refunds, chargebacks, invoices or tax receipts. Keep it in test mode until all test transactions and webhook retries are verified.

### Test coverage

`npm run test:onboarding` runs a Playwright signup-to-first-business journey with a mocked Supabase service. `tests/onboarding_signup_flow.sql` separately exercises the actual Supabase Auth signup trigger, default workspace and plan creation, supplier profile, buyer checklist and cross-tenant isolation in a rollback transaction.

`tests/paystack-signature.test.js` tests valid current signatures, key rotation, altered body rejection, stale timestamp rejection, legacy signature fallback and unsigned requests. `tests/paystack_finalize_transaction.sql` provides a database finalizer integration script for an authorised test session; the external Paystack API and real webhook delivery must still be tested with the project's Paystack test credentials.


## Additional release gates

The Supabase security advisor currently flags leaked-password protection as disabled; this control is unavailable on the connected Supabase plan and remains an open release limitation. The `proofport_create_workspace` and `proofport_set_requirement_review` RPCs are intentionally callable by authenticated users only. Both use an empty search path and validate the signed-in actor and workspace membership before privileged writes. Their SECURITY DEFINER lint warnings are reviewed exceptions; do not revoke their required execution or weaken the underlying workspace checks solely to silence the advisory.

See [tests/provider_acceptance.md](./tests/provider_acceptance.md) for the test-mode setup and acceptance sequence.

## Buyer-specific submission packs

Each buyer checklist can export a ZIP containing the original files mapped to its requirements, an `INDEX.txt`, and a `requirements.csv`. The export uses the signed-in member's existing private Storage permissions, does not create public links, and stops if a file cannot be downloaded completely. Packs are limited to 50 MB total and 10 MB per original file. The index marks ProofPort's output as supplier-prepared material; it is not document verification, legal certification, or a guarantee of buyer acceptance.

## Document renewal planning

The Notifications workspace includes a month-by-month calendar built from the expiry dates recorded in the active private workspace. Selecting a calendar entry opens the matching document in the evidence vault. Suppliers can download a CSV task list containing every expired document and documents due within the next 90 days, with status and a suggested next action. Documents without a valid expiry date are excluded rather than assigned an invented date. The calendar and export are planning aids only; ProofPort does not renew documents or contact issuers.

## Supplier lifecycle and team workflows

- Real Supabase Auth signup/sign-in provisions a supplier profile, a starter workspace, owner membership and the founding free plan.
- Owners can create additional workspaces and switch between businesses. Workspace roles are enforced by PostgreSQL RLS.
- Browser/API users cannot directly insert, update or delete `workspace_members`; self-membership reads are tenant-scoped. Signup/workspace creation use restricted SECURITY DEFINER routines. Owners/admins manage colleagues through the JWT-verified proofport-manage-members Edge Function. It lists members, adds an existing account or sends a Supabase Auth invitation, changes roles and removes workspace access. Only the owner can appoint another admin; an admin cannot change the owner or another admin.
- Document replacements are stored at a new private Storage object path. PostgreSQL records immutable version history; old versions can be downloaded or restored as a new current version. Deleting a document deletes its stored versions.
- Database triggers create per-member activity alerts for document uploads/replacements/metadata changes, supplier profile changes, buyer checklists/requirements, evidence mappings/reviews and subscription changes. The daily pg_cron worker queues idempotent 30-day, 7-day and expired-document reminders with FOR UPDATE SKIP LOCKED, exponential retry and a five-attempt terminal failure state. Users can independently enable in-app and email notifications. Email-only events stay out of the in-app feed. Email jobs are durably queued, leased, retried and dead-lettered; the Resend worker is implemented but is not deployed or scheduled until a verified sender and secrets are configured. WhatsApp delivery is not implemented.
- Vendor Passports can be issued as immutable database snapshots and permanently revoked by an owner/admin. Each issue has a print action that uses the stored snapshot and shows its passport number and active/revoked status at export time. Revocation marks the ProofPort-issued record; it cannot recall a PDF that someone previously downloaded or printed.
- Buyer checklists retain their source/review date, document mappings and heuristic matching. Submission packs include mapped original files plus a requirements index.
- Full ZIP backup includes supplier profile, activity records, checklists, document metadata and the current original file for each document. Restore merges records and documents into the active workspace and replaces its business profile. Earlier document versions remain in the source workspace and are not included in portable ZIP backups.

### Lifecycle migration set

The lifecycle schema is tracked and applied to the connected Supabase project:

- 20261211154318_proofport_lifecycle.sql
- 20261211154347_proofport_lifecycle_hardening.sql
- 20261211155020_proofport_lifecycle_worker_access.sql

The migration set adds private version history, immutable Vendor Passport snapshots, the expiry queue/inbox, workspace activity notification triggers/preferences, checklist completion controls, Paystack receipt/retry metadata, workspace-scoped document fingerprint uniqueness, notification-preference FK indexing, general foreign-key indexes and server-role-only worker access. No commerce_* table or function was changed.

### Operational configuration and limits

- New-account team invitations use Supabase Auth email delivery. Configure SMTP/email delivery and an allowed invite redirect URL. The optional Edge Function secret PROOFPORT_INVITE_REDIRECT_URL can hold the approved redirect URL; never place a service-role key in the browser.
- Supabase Auth leaked-password protection remains disabled because this setting is unavailable on the currently connected plan. Do not represent it as enabled; reconsider only after a plan change is approved.
- The daily Supabase cron worker creates in-app expiry reminders. A separate Resend Edge Function now consumes the private email-delivery queue with provider idempotency keys, bounded retries and dead-letter replay. It is source-only/not deployed; `RESEND_API_KEY`, `PROOFPORT_EMAIL_FROM`, verified sender DNS and a secure scheduled invocation are still required. No real notification email has been sent. WhatsApp delivery is not implemented.
- Malware scanning/content disarm is not included in this pilot build. Do not accept highly sensitive source files until upload scanning, retention policy and an independent security review are complete.


## Duplicate document detection

Before a new evidence file or business-record attachment is accepted, ProofPort calculates a SHA-256 digest and compares it with same-size files already stored in the active workspace. Existing private files are downloaded only when their size matches the incoming file, and their digests are cached for the current browser session. Matching content is rejected even when filenames differ. The comparison is workspace-scoped and does not send document bytes to an external service. Existing fingerprints are persisted as private document metadata when inspected, and PostgreSQL enforces a unique fingerprint per workspace to prevent concurrent duplicate uploads. The browser check remains an early usability safeguard.


### Final reliability hardening (12 December 2026)

The applied ProofPort-only migrations now include:
- `20261212100000_proofport_webhook_recovery_leases` and `20261212101000_proofport_webhook_replay_attempt_floor` for atomic Paystack claims, leases, stale recovery and bounded operator replay.
- `20261212102000_proofport_notification_email_delivery` for independent in-app/email preferences and a private durable Resend delivery queue.
- `20261212103000_proofport_email_idempotency_window` and `20261212104000_proofport_notification_send_gate` for the 23-hour resend-safety window and final opt-in/current-address check before sending.
- `20261212105000_proofport_jwt_role_claim_checks` replaces deprecated role helper checks in ProofPort service-only privileged functions with the signed JWT role claim. A live catalog query now finds no ProofPort `SECURITY DEFINER` function still using `auth.role()`.

All 19 ProofPort SQL regression scripts were re-run after this hardening. The email queue test confirms opt-out after worker claim suppresses send and expired uncertain sends cannot be replayed after the provider idempotency window. The new workers remain source-only until external secrets are configured and the functions are deployed/scheduled.


### Public FAQ, pricing status and Help Centre

The public landing page includes a factual FAQ about matching, Vendor Passport limits, consultant access, accepted file types, notification availability, AI scope and payment status. It explicitly says no paid plans/prices or live charges are enabled. Signed-in users have a Help & Support page with shortcuts to the profile, vault, buyer checklists and Passport. These screens are included in the expanded desktop/mobile browser smoke tests; they are in the Git feature branch but not yet in the older Ready Vercel Preview.


### Configurable expiry reminder windows

Workspace members can select their own document expiry reminders: 90, 60, 30, 14, 7, 3 or 1 day(s) before expiry, and/or on the expiry date. Up to eight distinct windows (0–365 days) are allowed; an empty selection disables reminders for that member. Existing users retain the previous 30-day, 7-day and expiry-day defaults. The scheduled database worker builds the union of the workspace members' windows but filters each notification to the recipient's own saved preferences.


### CSV import/export regression coverage

The CSV import parser, DD/MM/YYYY/ISO date normaliser, duplicate fingerprint builder and spreadsheet-safe CSV cell exporter are isolated in `src/csv-import.js`. Node tests cover quoted commas/newlines/doubled quotes, malformed quoting, blank rows, the 20,000-row cap, impossible dates, duplicate matching and formula-prefix neutralisation. The app uses these same tested helpers for CSV import and export.


### One-command complete app + database acceptance

- `npm run test:all`: syntax, unit tests, production build, Playwright shell/HTTP-origin and mocked onboarding journey.
- `npm run test:db`: runs all 20 ProofPort database regressions from `tests/proofport_full_regression.sql` against the designated database using `PROOFPORT_DATABASE_URL` and `psql`.
- `npm run test:full`: runs both suites consecutively. Set `PROOFPORT_DATABASE_URL` to the direct database connection URL for the designated ProofPort project; it is read from the environment and never printed or committed. Use a restricted operator connection, never a frontend/publishable key.

The consolidated SQL file was run once against `cszkhqmdfvhvyxfqpcyv` through the connected Supabase database tool; all 20 sections completed without SQL exceptions. Mutating test sections use synthetic data within their own `BEGIN/ROLLBACK`; no customer records are changed. The DB suite is intentionally separate from GitHub CI because production database credentials are not stored in CI.
