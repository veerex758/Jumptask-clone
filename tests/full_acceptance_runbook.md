# ProofPort full acceptance run

Use this sequence when the current feature branch has a Ready Preview. It is designed to collect a complete test result in one run without treating mocked tests as live provider verification.

## 1. Automated application suite

Run once from the repository root:

```bash
npm install --no-audit --no-fund
npm run test:all
```

The command fails immediately if any of these fail:
- JavaScript syntax checks.
- Node unit/domain tests for readiness, expiry, checklist completion, document hashing, ZIP backup/restore, AI response parsing, webhook signature and retry logic.
- Vite production build.
- Chromium shell checks at desktop and small mobile viewports.
- Vite HTTP-origin navigation and signup/sign-in mode checks.
- Mocked signup-to-first-business browser journey, including profile persistence, synthetic private-file upload, workspace membership actions, Vendor Passport issue/revoke, buyer checklist mapping/review, submission pack export, ZIP backup/restore, and password recovery UX.

GitHub Actions also runs `npm audit --audit-level=high` and Deno type-checks all six ProofPort Edge Function entrypoints, including the Paystack recovery and Resend delivery workers.

## 2. Database and tenant-isolation suite

The SQL scripts in `tests/*.sql` are rollback-only integration tests. The current regression set has 19 scripts and is run against the designated Supabase project; Run them only after confirming each script is wrapped in a transaction ending in `ROLLBACK`; never replace the rollback with a commit. They use synthetic users and records. They cover signup provisioning, tenant/RLS isolation, private Storage policy checks, workspace membership, document lifecycle, Passport revocation, checklist rules, document hash uniqueness, requirement review history, AI quota, webhook receipt idempotency/retry, Paystack lease/recovery and dead-letter replay, payment finalisation, in-app notification preferences, and opt-in email queue leases/retry/dead-letter/replay. The email queue test uses a synthetic `.invalid` address and never sends an email. Uncertain Resend sends are blocked after the 23-hour safety window, and the final send gate rechecks the current opt-in preference and current account email.

The SQL suite must run against the ProofPort project reference `cszkhqmdfvhvyxfqpcyv` only. Do not modify `commerce_*` tables. Do not reset, truncate, delete existing records or apply destructive schema changes.

## 3. Preview end-to-end acceptance

Use synthetic or redacted test files and two dedicated test accounts. The test must cover: registration and confirmation; login/logout and persistence after a fresh browser session; first-business onboarding and second workspace creation; business profile editing; upload, download, preview, replacement, version history and restore-as-new-version; duplicate file detection including a different filename and same-workspace concurrency; expiry status, renewal calendar and reminders; buyer checklist settings, matching, human review and readiness score; Vendor Passport issue/print/revoke; readiness report and buyer submission ZIP; notifications/preferences; consultant access and cross-workspace denial; CSV/ZIP export and restore; AI success and tenant denial; plan/entitlement enforcement; and Paystack test checkout/webhook replay and failure cases.

Do not use a customer’s real sensitive documents. No live payment may be made during acceptance.

## 4. External-provider acceptance

Complete the provider checklist in `tests/provider_acceptance.md`. Real Auth email requires verified sender DNS, Resend/Supabase SMTP and redirect allow-list. Opt-in workspace notification emails additionally require `RESEND_API_KEY`, `PROOFPORT_EMAIL_FROM`, the deployed `proofport-email-delivery` function and a securely scheduled invocation. The source is implemented, but no real message has been sent and the worker is not deployed/scheduled. AI requires `GROQ_API_KEY`. Paystack requires test credentials, webhook secret and an owner-approved test amount. These must be configured directly in the provider/Supabase dashboard, never committed or shared in Git.

Malware scanning requires an approved scanner and documented data-processing path before files are transmitted to a third party. Real-device Android acceptance and independent security/privacy review remain separate sign-off gates.

## 5. Result labels

Report each area as one of:
- COMPLETE AND VERIFIED
- IMPLEMENTED, EXTERNAL CONFIGURATION REQUIRED
- PARTIALLY COMPLETE
- NOT IMPLEMENTED
- BLOCKED

A green automated test suite does not by itself establish live email, AI, payment, malware scanning, external notification, legal or production readiness.


### Public FAQ and Help Centre checks

The responsive shell test also verifies that the public FAQ and Plans sections render, that all three owner-approved prices (₦4,900, ₦14,900 and ₦24,900 per 30 days) are visible and the copy states live charges are disabled, and that the signed-in Help Centre and its navigation entry exist at desktop/tablet/mobile widths. The mocked onboarding browser test opens Help & Support and exercises shortcuts to the evidence vault, buyer checklists and Vendor Passport. The Vite HTTP-origin test checks the same page sections exist in the served document. These are UI/navigation checks, not real customer support delivery or a deployed Preview acceptance test.


### Configurable expiry alert acceptance

The Notifications page includes eight supported expiry reminder windows (90, 60, 30, 14, 7, 3, 1 and expiry day). The browser test confirms the existing [30, 7, 0] default selection. The database test `tests/proofport_expiry_alert_preferences.sql` uses two synthetic members in one workspace with different selected windows and verifies each sees only their selected reminder types; the transaction rolls back. The live expiry worker schedules the union of workspace members' windows, then filters notifications by each recipient's own preference. The alert window array is constrained to no more than eight unique values between 0 and 365; empty array disables reminders.


### CSV portability tests

The one-command suite includes Node tests for the exact CSV helpers used by the app: quoted CSV fields (including newlines and escaped quotes), unmatched quote rejection, blank-row handling, row cap, ISO and DD/MM/YYYY date validation, duplicate fingerprints, cell quoting and spreadsheet formula neutralisation.


### One-command complete app + database acceptance

- `npm run test:all`: syntax, unit tests, production build, Playwright shell/HTTP-origin and mocked onboarding journey.
- `npm run test:db`: runs all 20 ProofPort database regressions from `tests/proofport_full_regression.sql` against the designated database using `PROOFPORT_DATABASE_URL` and `psql`.
- `npm run test:full`: runs both suites consecutively. Set `PROOFPORT_DATABASE_URL` to the direct database connection URL for the designated ProofPort project; it is read from the environment and never printed or committed. Use a restricted operator connection, never a frontend/publishable key.

The consolidated SQL file was run once against `cszkhqmdfvhvyxfqpcyv` through the connected Supabase database tool; all 20 sections completed without SQL exceptions. Mutating test sections use synthetic data within their own `BEGIN/ROLLBACK`; no customer records are changed. The DB suite is intentionally separate from GitHub CI because production database credentials are not stored in CI.
