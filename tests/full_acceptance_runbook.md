# ProofPort full acceptance run

Use this sequence when the current feature branch has a Ready Preview. It is designed to collect a complete test result in one run without treating mocked tests as live provider verification.

## 1. Automated application suite

Run once from the repository root:

```bash
npm ci
npm run test:all
```

The command fails immediately if any of these fail:
- JavaScript syntax checks.
- Node unit/domain tests for readiness, expiry, checklist completion, document hashing, ZIP backup/restore, AI response parsing, webhook signature and retry logic.
- Vite production build.
- Chromium shell checks at desktop and small mobile viewports.
- Vite HTTP-origin navigation and signup/sign-in mode checks.
- Mocked signup-to-first-business browser journey, including profile persistence, synthetic private-file upload, workspace membership actions, Vendor Passport issue/revoke, buyer checklist mapping/review, submission pack export, ZIP backup/restore, and password recovery UX.

GitHub Actions also runs the dependency vulnerability audit and Deno type-checks all ProofPort Edge Functions.

## 2. Database and tenant-isolation suite

The SQL scripts in `tests/*.sql` are rollback-only integration tests. Run them only after confirming each script is wrapped in a transaction ending in `ROLLBACK`; never replace the rollback with a commit. They use synthetic users and records. They cover signup provisioning, tenant/RLS isolation, private Storage policy checks, workspace membership, document lifecycle, Passport revocation, checklist rules, document hash uniqueness, requirement review history, AI quota, webhook receipt idempotency/retry, payment finalisation and notification preferences.

The SQL suite must run against the ProofPort project reference `cszkhqmdfvhvyxfqpcyv` only. Do not modify `commerce_*` tables. Do not reset, truncate, delete existing records or apply destructive schema changes.

## 3. Preview end-to-end acceptance

Use synthetic or redacted test files and two dedicated test accounts. The test must cover: registration and confirmation; login/logout and persistence after a fresh browser session; first-business onboarding and second workspace creation; business profile editing; upload, download, preview, replacement, version history and restore-as-new-version; duplicate file detection including a different filename and same-workspace concurrency; expiry status, renewal calendar and reminders; buyer checklist settings, matching, human review and readiness score; Vendor Passport issue/print/revoke; readiness report and buyer submission ZIP; notifications/preferences; consultant access and cross-workspace denial; CSV/ZIP export and restore; AI success and tenant denial; plan/entitlement enforcement; and Paystack test checkout/webhook replay and failure cases.

Do not use a customer’s real sensitive documents. No live payment may be made during acceptance.

## 4. External-provider acceptance

Complete the provider checklist in `tests/provider_acceptance.md`. Real Auth email requires verified sender DNS, Resend/Supabase SMTP and redirect allow-list. AI requires `GROQ_API_KEY`. Paystack requires test credentials, webhook secret and an owner-approved test amount. These must be configured directly in the provider/Supabase dashboard, never committed or shared in Git.

Malware scanning requires an approved scanner and documented data-processing path before files are transmitted to a third party. Real-device Android acceptance and independent security/privacy review remain separate sign-off gates.

## 5. Result labels

Report each area as one of:
- COMPLETE AND VERIFIED
- IMPLEMENTED, EXTERNAL CONFIGURATION REQUIRED
- PARTIALLY COMPLETE
- NOT IMPLEMENTED
- BLOCKED

A green automated test suite does not by itself establish live email, AI, payment, malware scanning, external notification, legal or production readiness.
