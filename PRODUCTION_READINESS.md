# ProofPort production-readiness report

## Owner-approved pricing merged and verified — 17 December 2026

- PR #10 (publish owner-approved prices) merged into `feature/proofport-foundation-2027-launch` as `775a255c1b0f28cedfa3a356540c7766653b84cd`.
- The public Plans section now shows Supplier **₦4,900**, Business team **₦14,900**, and Consultant **₦24,900**, each per 30 days. It retains the **No live charges enabled** notice.
- The latest Vercel Preview is **READY** at https://jumptask-clone-fh39bjamh-victor-35bc.vercel.app/ . Direct HTTP checks returned 200 for the page and both ProofPort wordmark assets; the page response contains all three approved prices and the no-live-charges notice. The stable branch alias https://jumptask-clone-git-feature-proofport-foundat-9bdfc0-victor-35bc.vercel.app/ also returned 200 and contains all three prices.
- GitHub Actions run #557 (`50116805555`) passed both jobs on the PR source tree: dependency audit, all six Deno Edge Function checks, complete Playwright/application suite, isolated local Supabase migration rebuild, and rollback-only SQL regressions. The source tree is the same as the merged application commit.
- Post-merge GitHub Actions run #559 (`50117299854`) was in progress when this report was written; it is a second verification of the merged commit.
- Supabase catalogue rows already matched these owner-confirmed prices; no catalogue, subscription, payment-attempt or webhook data was changed.

PR #10 did not deploy or alter the hosted Paystack function, and no real payment or Production promotion was performed. The hosted `paystack-initialize` is still v5; the source-side fail-closed guard remains undeployed. Test credentials/mode, webhook secret verification, sandbox transaction/replay/reconciliation, and a separately authorised function rollout remain open.

---

## Owner pricing approval update — 17 December 2026

The owner has explicitly confirmed the three existing NGN catalogue prices:
- Supplier: **₦4,900 per 30 days**.
- Business team: **₦14,900 per 30 days**.
- Consultant: **₦24,900 per 30 days**.

The live ProofPort catalogue already contains these prices as active 30-day plans, so no catalogue/customer/payment-row mutation was needed. Pricing approval is no longer a blocker. Paystack remains a separate launch gate: test credentials and webhook secret/mode must be configured and verified; the checkout approval flag must only be enabled for a test-mode flow during sandbox acceptance; and webhook, idempotency, reconciliation and failure/recovery tests must pass before any live enablement. Do not infer that approval of prices authorises a live charge or a Production release.


## Post-merge verification update — 17 December 2026

This section supersedes earlier 17 December statements below wherever they say the latest Preview, full CI, or UI merge is still pending.

- PR #7 (approved responsive visual identity) merged into `feature/proofport-foundation-2027-launch` as `948985dbc2b74fc41aeb6f00368ccb6a4335ab3a`.
- PR #9 (fail-closed paid checkout guard, public SVG asset fix, and audit corrections) merged into the same feature branch as `b94b6817eca9193193166131fc1fe9be72ebce6f`.
- Latest verified feature-branch Vercel Preview: **READY**. The stable branch Preview URL is https://jumptask-clone-git-feature-proofport-foundat-9bdfc0-victor-35bc.vercel.app/ . It was checked against branch application source commit `b94b6817eca9193193166131fc1fe9be72ebce6f` and returned HTTP 200 for the page and both wordmark assets.
- Live HTTP checks on the latest Preview returned 200 for the application page, `/brand-mark.svg`, and `/brand-mark-dark.svg`. Vite rewrites the favicon to its hashed `/assets/icon-DE_Ln52-.svg` path.
- GitHub Actions ProofPort checks run #547 (`50110279112`) completed successfully on PR #9 head `1ada3709f736b5a26e49be4425c09c9c0cd8d6fd`: dependency security audit, Deno type-check of all six Edge Functions, Playwright browser installation and complete application test suite, plus an isolated local Supabase stack rebuilt from committed migrations and rollback-only SQL regressions. This checks the same source tree now merged at `b94b6817eca9193193166131fc1fe9be72ebce6f`.
- The local syntax/unit/build run also passed: `npm run check`, 84/84 Node unit tests, and `npm run build`. The CI app job is the authoritative full browser-suite evidence.
- The live Supabase Security Advisor still reports two WARN findings for the intentionally callable `SECURITY DEFINER` functions `proofport_create_workspace` and `proofport_set_requirement_review`, plus leaked-password protection disabled. The two RPC findings require continued source/permission review; do not revoke these RPCs blindly because they support owner workspace creation and audited requirement review. Performance Advisor reports 23 INFO-level unused-index observations; do not drop indexes solely from this snapshot.
- The active daily `proofport-expiry-notification-worker` last ran successfully at 07:15 UTC on 17 December 2026. There is still no scheduled Paystack-recovery or email-delivery worker; `pg_net` is not installed.
- The source checkout guard is merged, but the hosted `paystack-initialize` Edge Function remains v5. The guard is **not active in the hosted function** until an authorised function deployment occurs. The three paid catalogue rows remain active at owner-confirmed prices (Supplier ₦4,900, Business team ₦14,900, Consultant ₦24,900 per 30 days), with one existing active Supplier subscription and one succeeded Paystack attempt; the payment mode and provider configuration remain unknown. Preserve all existing payment/subscription records.

No Production deployment or alias promotion, hosted Edge Function deployment, plan-catalogue mutation, customer-data change, real payment, or email send was performed.

---


## Current verification addendum — 17 December 2026

This addendum supersedes older snapshots below wherever they conflict. It records the state verified during the 17 December review; historical notes are retained as an audit trail.

### Project and deployment boundary

- Repository: `veerex758/Jumptask-clone`.
- Working branch: `feature/proofport-foundation-2027-launch`.
- Design/brand refresh from the approved `design/proofport-premium-ui-20261214` branch has been merged locally into the working branch. The new ProofPort SVG wordmarks and favicon are included. The merge is not a Production promotion.
- Supabase: `supabase-bistre-mirror` (`cszkhqmdfvhvyxfqpcyv`), status `ACTIVE_HEALTHY`.
- The latest Vercel Preview before the current local changes was `READY` at commit `68c208a8eda2955322da9a00bafaade9e5ac46fc` and returned HTTP 200. The current local branch now contains the design merge and a billing safety change; a new Preview build and its browser acceptance are still required after the branch push.
- Production remains locked. No Production deployment, alias promotion, real-money transaction, database reset, or destructive data operation was performed during this review.

### Hosted Supabase isolation and security observations

The hosted database was checked directly after migration `20261216045440_proofport_bistre_commerce_isolation`:

- Zero `public.commerce_*` tables, zero Commerce public RPCs, and no `commerce_private` schema remain in the ProofPort project.
- The public schema contains 24 ProofPort tables; every one reported Row Level Security enabled.
- `proofport-documents` is the only application Storage bucket observed. It is private, has a 10 MiB limit, and allows PDF, JPEG, PNG, DOCX, XLSX and CSV MIME types. The inspected policies scope document access to workspace membership and restrict deletion to workspace owners/admins.
- Six ProofPort Edge Functions report `ACTIVE`: `procurement-assistant` v11, `paystack-webhook` v6, `proofport-manage-members` v4, `paystack-initialize` v5, `paystack-webhook-recovery` v1 and `proofport-email-delivery` v1.
- `pg_cron` and `supabase_vault` are installed; `pg_net` is not. The only ProofPort cron job observed is `proofport-expiry-notification-worker` (active, daily). No scheduled Paystack recovery or email-delivery job was observed. The Vault secret-name query returned no ProofPort/Groq/Paystack/Resend entries; this does not inspect Supabase Edge Function secrets.

### Billing safety finding

The live `proofport_plan_catalog` currently has three paid NGN plans marked `is_active=true` (Supplier ₦4,900, Business team ₦14,900, Consultant ₦24,900, each 30 days). The hosted database also contains one active Supplier subscription and one successful Paystack payment-attempt record. The safe metadata inspected here does not identify whether that payment was test-mode or live-mode. Existing subscription, payment-attempt and webhook records were not modified.

Owner approval of the prices was confirmed on 17 December 2026. Live-payment/provider configuration is still unverified. A fail-closed guard has been added to the working source: `paystack-initialize` now requires `PROOFPORT_BILLING_CHECKOUT_ENABLED=true` before it can create a new checkout attempt. Missing or ambiguous values remain disabled. This source change is **not yet deployed** to the hosted Edge Function; the currently deployed version is still v5. Do not treat the guard as effective in the hosted environment until the owner authorises and the updated function is deployed. Do not enable the flag until test credentials and webhook configuration are verified; only use a test secret while performing sandbox acceptance. Existing paid subscription records remain unchanged.

### Verification results

- Local after merging the design work and adding the billing guard: JavaScript syntax checks passed; all 84 Node unit tests passed; Vite production build passed.
- `npm run test:all` was started locally but the browser stage could not run because this disposable shell did not have the Python Playwright package/browser installed. This is an environment limitation, not a passing result.
- GitHub Actions for the previous remote branch head `68c208a8eda2955322da9a00bafaade9e5ac46fc` passed both jobs: the application job completed dependency audit, Deno type checks for all six Edge Functions, Playwright browser install and the complete automated test suite; the database job rebuilt an isolated local Supabase database from migrations and passed rollback-only SQL regressions. That result predates the local design merge and billing-guard changes; CI must run again on the pushed working head.
- Current Vercel Preview verification is for the previous head only. The updated merged branch needs its own Preview deployment and desktop/mobile browser acceptance.

### Product-stage status at this review

| Stage | Status | Current evidence / remaining work |
|---|---|---|
| 1. Repository and architecture audit | **COMPLETE** | Correct repository, branch, Supabase project, Vercel project, migration ledger, hosted schema, functions and existing tests inspected. |
| 2. Database foundation and tenant isolation | **IMPLEMENTED; SECURITY ACCEPTANCE OPEN** | Hosted Commerce separation and RLS/private Storage are verified. Repeat live two-account and consultant boundary tests with controlled accounts; retain independent security review. |
| 3. Core product workflows | **IMPLEMENTED; CUSTOMER ACCEPTANCE OPEN** | Onboarding, workspace/business profiles, private vault, expiry lifecycle, checklists, requirement matching and readiness calculations exist with automated coverage. Real Auth/email and dummy-file app acceptance remain. |
| 4. Advanced product workflows | **IMPLEMENTED/PARTIAL** | Vendor Passport, reports, renewal planner, notifications, CSV/ZIP portability and AI assistant exist. Real AI provider acceptance, email scheduling/provider delivery, cloud restore drill and complete report export acceptance remain. |
| 5. Commercial systems | **PARTIAL; PROVIDER ACCEPTANCE REQUIRED** | Owner has confirmed the active 30-day NGN prices. Paystack gate is in source but not deployed; test credentials/mode, sandbox transaction, webhook/replay/reconciliation, and recovery scheduling remain open. |
| 6. Security and privacy | **PARTIAL** | RLS/private storage and several hardening controls are present. Malware scanning, leaked-password protection (plan-limited), deletion/retention policy, independent review and legal/privacy/support content remain. |
| 7. Automated QA | **PR CI GREEN; POST-MERGE CHECK RUNNING** | GitHub Actions run #557 passed dependency audit, all six Deno checks, full Playwright/app suite, isolated migration rebuild and rollback-only SQL regressions. Post-merge run #559 was still in progress. |
| 8. User experience | **DESIGN AND PRICING PUBLISHED; PREVIEW VERIFIED** | PR #7 brand refresh and PR #10 approved pricing are merged. Preview returns HTTP 200 and visibly shows the three 30-day prices plus no-live-charges notice; physical Android-device acceptance remains open. |
| 9. Preview deployment | **READY; HTTP CHECKS PASSED** | Latest feature-branch Preview is READY at commit `775a255c1b0f28cedfa3a356540c7766653b84cd`; page, both wordmarks and public pricing copy verified by HTTP. Preview only; no Production promotion. |
| 10. Production readiness | **NO-GO** | External configuration, owner approvals, customer acceptance, security review and recovery/operations evidence remain outstanding. |

### Release decision

**NO-GO for public/commercial launch.** Preserve the existing subscription and payment history. Do not make real charges, enable paid checkout, schedule external delivery workers, deploy the new billing guard to the shared hosted project, or promote Production until the owner explicitly approves the relevant prices/provider configuration and the release gates are demonstrated.

---

**Assessment date:** 13 December 2026
**Repository:** `veerex758/Jumptask-clone`  
**Current work branch:** `feature/proofport-foundation-2027-launch`
**Working rule:** Preview-only validation. Do not merge, promote or deploy to Production without owner authorisation.

> **Status note (13 December 2026):** This report has older, time-stamped delivery notes further below. Their branch names, pull-request states, CI run IDs and Edge Function deployment statements are historical. The latest snapshot and the updated current-status tables above take precedence. The product remains **NO-GO for unrestricted commercial launch** until the external configuration, operational and owner-approval gates are satisfied.

## Executive assessment

ProofPort has a substantial working SaaS foundation: authenticated workspaces, database-enforced tenant isolation, private evidence storage, document lifecycle/versioning, buyer checklists and requirement reviews, Vendor Passports, readiness outputs, workspace activity and expiry notifications, backup/restore, metadata-scoped AI integration and a Paystack billing foundation.

It is **not ready for an unrestricted commercial launch or for sensitive customer documents**. The most important remaining gates are real Auth email delivery, malware scanning, independent security review, real backup/recovery drills, monitoring and support ownership, approved pricing and provider credentials, scheduled payment-webhook recovery, real provider configuration, and real-device/customer acceptance.

The ProofPort database historically shared an infrastructure project with an unused Commerce schema. The 16 December 2026 ProofPort-only isolation migration removed the empty Commerce objects after its row-count guard; the 17 December live catalog check found zero Commerce public tables/RPCs and no `commerce_private` schema. Commerce remains in its separate Supabase project. No Aivanta code or data was changed.

## Current delivery record

| Item | Current state |
|---|---|
| Feature branch | `feature/proofport-foundation-2027-launch`; application-code baseline commit `b663fc53f37ad4ca69d3f13cf28d30259e302a63` (subsequent branch commits updated documentation only) |
| Pull requests | #1, #4, #5 and #6 are merged; #2 and #3 are closed without merge. GitHub reports no open PRs. |
| Latest branch changes | Hosted ProofPort index migration reconciliation; Supabase `@supabase/server` secret-key auth for payment/email workers; self-contained worker dependencies; explicit Deno npm configuration in CI; latest source deployments below |
| Database | Supabase project `supabase-bistre-mirror` (`cszkhqmdfvhvyxfqpcyv`). Latest ProofPort migration `20261213121957_proofport_ai_fk_covering_indexes` is applied and matches the repository filename. |
| CI evidence | GitHub Actions run [#49110149411](https://github.com/veerex758/Jumptask-clone/actions/runs/49110149411) passed on `62ac3aca4bd9f7d2b3569ab4fa3284df9bd4a080` (the current application-code baseline is unchanged): npm audit (zero high-severity findings), six Edge Function Deno checks, 77 unit tests, production build, desktop/mobile shell checks, HTTP-origin checks, mocked signup/onboarding and isolated database regressions. |
| Latest Ready Preview | [Stable branch Preview alias](https://jumptask-clone-git-feature-proofport-foundat-9bdfc0-victor-35bc.vercel.app/) is the Preview alias returned by Vercel for this branch; the latest inspected deployment was `READY` at commit `62ac3aca4bd9f7d2b3569ab4fa3284df9bd4a080`. Its Preview `VITE_SUPABASE_URL` was verified to match the designated ProofPort project. A real authenticated browser journey against the deployed URL has not been performed. |
| Active Edge Functions | `paystack-webhook` v6; `paystack-webhook-recovery` v1; `proofport-email-delivery` v1; `paystack-initialize` v5; `procurement-assistant` v11; `proofport-manage-members` v4. All six report `ACTIVE`. |
| Production | No Vercel Production deployment or promotion was performed in this work. Production release remains locked pending explicit owner authorisation; no real-money charges were made. |

PRs #1, #4, #5 and #6 are merged; #2 and #3 are closed without merge. No PR is currently open. The latest engineering changes are committed directly to the designated ProofPort feature branch; this report does not authorise a Production release.

## Feature completion matrix

Statuses refer to the implementation and evidence available in the repository/connected environment; a working screen alone is not treated as verification.

| Product area | Status | Evidence / open work |
|---|---|---|
| Registration, login, logout, sessions | **IMPLEMENTED AND TESTED** | Supabase Auth session flow and mocked signup/onboarding CI. |
| Email confirmation, password reset, invitations | **IMPLEMENTED, EXTERNAL CONFIGURATION REQUIRED** | App flows exist; SMTP, verified sender domain, Auth redirect allow-list and real inbox acceptance are not completed. Resend was selected earlier, but domain/key setup is pending. |
| First-business provisioning | **IMPLEMENTED AND TESTED** | Auth trigger provisions starter workspace, owner membership and supplier profile; SQL onboarding test exists. |
| Multiple businesses / consultant access | **IMPLEMENTED AND TESTED** | Workspace membership and role enforcement; SQL tenant and consultant isolation tests. |
| Supplier profile | **IMPLEMENTED** | Supplier details persist in workspace-scoped profile. Real-customer acceptance remains open. |
| Private document vault | **IMPLEMENTED AND TESTED** | Private bucket, RLS/Storage policies, signed access, MIME/size validation and workspace paths. Malware scanning and independent security review are absent. |
| Document versions / replacement | **IMPLEMENTED AND TESTED** | Immutable version records and restore-as-new-version behaviour have lifecycle test coverage. |
| Duplicate document detection | **IMPLEMENTED; MANUAL ACCEPTANCE PENDING** | SHA-256 same-byte matching at all upload entry points, persisted fingerprints and a PostgreSQL workspace-scoped unique index that blocks concurrent duplicate document writes. Identical content remains allowed in separate workspaces. User must complete the dummy-file app acceptance test. |
| Expiry and renewal tracking | **IMPLEMENTED AND TESTED** | Date-based status; daily in-app worker schedules 30-day, 7-day and expired alerts with idempotency and bounded retry. |
| Renewal calendar and task export | **COMPLETE; USER-ACCEPTED** | Prior manual acceptance was confirmed. |
| Buyer checklists | **IMPLEMENTED** | Create/edit/duplicate/delete, requirements, deadline, source and status; live buyer-notice accuracy remains customer-owned. |
| Requirement matching and reviews | **IMPLEMENTED AND TESTED** | Rule/metadata mapping, evidence status and reason, human review overrides, membership checks and audit events. A review is not issuer verification. |
| Configurable checklist completion | **IMPLEMENTED; DATABASE-VERIFIED** | 1–100% target, optional requirement inclusion and expiring-soon planning option. Additive schema migration and rollback-only SQL integration test. Strict default is 100% / optional off / expiring-soon off. |
| Readiness dashboard | **IMPLEMENTED** | Uses saved profile, evidence and requirement data. Opportunity-specific completion is a planning metric, not a tender-eligibility guarantee. |
| Vendor Passport | **IMPLEMENTED AND TESTED** | Immutable snapshots, print/PDF workflow, revocation and access isolation tests. Downloaded/printed copies cannot be recalled. |
| Readiness reports | **IMPLEMENTED** | Print-friendly saved-data reporting; a separate PDF-generation/real-browser acceptance test is still required. |
| Submission packs | **IMPLEMENTED** | User-reviewed ZIP with mapped original files and index/CSV; bounded size, provenance disclaimers and private Storage access. |
| CSV import/export | **IMPLEMENTED** | CSV parsing/export with input limits and spreadsheet-formula neutralisation. |
| Full workspace ZIP backup | **IMPLEMENTED; CLOUD RECOVERY DRILL OPEN** | Includes profile, activity, checklists, metadata and current originals. Limits: 1,000 documents plus manifest, 20,000 activity records, 500 checklists, 50 MB total. Historical document versions and PostgreSQL point-in-time recovery are not included. |
| Owner/admin backup restore | **IMPLEMENTED; CLOUD RECOVERY DRILL OPEN** | Merges into active workspace, regenerates document IDs, replaces profile, leaves existing records in place. Not a substitute for a full disaster-recovery backup. |
| AI assistant | **IMPLEMENTED, EXTERNAL CONFIGURATION REQUIRED** | Authenticated server-side Groq function, workspace metadata context, usage accounting/quota. Real answers require `GROQ_API_KEY`; current assistant does not read original document contents. |
| AI quota | **IMPLEMENTED AND TESTED** | Atomic quota of 20 requests per user/workspace/hour. |
| Subscription catalogue | **PRICES APPROVED; PAYMENT ACCEPTANCE OPEN** | Owner has confirmed Supplier ₦4,900, Business team ₦14,900 and Consultant ₦24,900 for 30 days; the live catalogue already matches. One active Supplier subscription and one successful Paystack attempt record exist. Preserve history; do not infer test/live mode from those records. |
| Paystack checkout | **IMPLEMENTED; PROVIDER ACCEPTANCE REQUIRED** | Hosted initializer v5 is active. The source guard requires `PROOFPORT_BILLING_CHECKOUT_ENABLED=true`, but is not deployed yet. Test credentials/mode, webhook verification, sandbox checkout and replay/reconciliation are unverified. |
| Paystack webhook signatures | **IMPLEMENTED AND UNIT-TESTED** | Raw-body signature, timestamp window and key rotation verification. |
| Payment finalisation | **IMPLEMENTED AND DATABASE-TESTED** | Transaction is independently verified with Paystack before atomic finalisation; duplicate successful reference protection exists. No external provider sandbox acceptance recorded. |
| Durable webhook queue / retries / DLQ / replay | **IMPLEMENTED; LIVE SCHEDULING AND PROVIDER ACCEPTANCE OPEN** | Signed receipt ledger, deduplication, bounded retries, terminal failure, lease recovery and operator replay are covered by SQL regressions. Paystack webhook v6 and recovery worker v1 are active in Supabase; the recovery worker uses `@supabase/server` secret-key authentication. No recovery schedule was created, Paystack secrets were not runtime-verified, and sandbox reconciliation has not been tested. |
| Notifications and activity | **IMPLEMENTED; EMAIL SCHEDULING AND PROVIDER ACCEPTANCE OPEN** | In-app alerts and expiry reminders work with user read/dismiss preferences. Per-user in-app/email channels are distinct. Durable Resend queue supports leases, bounded retries, dead-letter and replay; `proofport-email-delivery` v1 is active with secret-key authentication but is not scheduled or invoked. Resend credentials/sender domain and real delivery acceptance remain unverified. WhatsApp is not implemented. |
| Security / tenant isolation | **IMPLEMENTED AND TESTED, REVIEW REQUIRED** | RLS/storage/role tests and workspace-scoped server paths exist. An independent security review is still mandatory. |
| Leaked-password protection | **BLOCKED BY PLAN** | Supabase Auth setting is unavailable on the currently connected plan. Do not claim it is enabled. |
| SECURITY DEFINER lint warnings | **REVIEWED EXCEPTIONS** | `proofport_create_workspace` and `proofport_set_requirement_review` must be callable by authenticated users. They use an empty search_path and explicit actor/workspace checks. Do not revoke/disable these flows merely to silence the linter. |
| Malware scanning / content disarm | **NOT IMPLEMENTED** | Select and approve a scanner/provider and data-processing path before customer files are sent outside the project. |
| Privacy notice / terms / support | **NOT COMPLETE** | Need legal/operator identity, contact details, retention and processing choices, and review. No fabricated company information or contact address has been inserted. |
| Monitoring / incident response | **NOT COMPLETE** | Monitoring, escalation, support owner and recovery runbooks need setup and drills. |
| Performance / load testing | **PARTIAL** | Schema and query/index reviews exist; production-like load, concurrency and large-workspace tests remain. |
| Desktop/mobile real-device acceptance | **PARTIAL** | CI shell and browser-origin smoke checks exist; connected live browser and Android physical-device acceptance have not been performed. |
| Preview deployment | **READY; HTTP CHECK PASSED** | Vercel Preview at commit `2fc7040...` reached Ready and returned HTTP 200. A real authenticated customer journey still requires dedicated test accounts and external configuration. |
| Production release | **LOCKED** | No production deployment, paid activation or customer charging performed. |

## Database changes in this delivery

Migration `20261211205700_proofport_document_fingerprint_uniqueness` adds a nullable `content_sha256` column to `public.documents`, a lowercase SHA-256 format check, and a partial unique index on `(workspace_id, content_sha256)`. Existing files remain unhashed until inspected; the migration did not read, download or change stored document bytes. The application persists fingerprints during same-size duplicate checks, while the unique index protects concurrent uploads. Separate workspaces may store the same file.

Migration `20261211204909_proofport_webhook_receipt_hardening` adds bounded receipt-attempt fields, retry status/metadata, a retry index, service-role-only receipt registration and retry-state RPCs, and an idempotent Paystack finaliser. It does not itself deploy the Edge Function.

Migration `20261211210048_proofport_workspace_activity_notifications` extends the inbox for activity events as well as expiry reminders, adds database triggers across documents, profiles, checklists, requirements, human reviews and subscriptions, and adds per-user in-app preferences. The expiry worker respects each user's preference. Migration `20261211210546_proofport_notification_preferences_user_idx` adds the supporting index on the preferences table's Auth user foreign key. The test `tests/proofport_activity_notifications.sql` verified a subscribed member receives events, an opted-out member does not, and opting out stops new events. The entire synthetic Auth/workspace/document setup was rolled back.

Migration `20261211203749_proofport_checklist_completion_rules` adds only these columns to `public.procurement_checklists`:

- `minimum_completion_percent integer NOT NULL DEFAULT 100`, constrained to 1–100.
- `include_optional_requirements boolean NOT NULL DEFAULT false`.
- `allow_expiring_soon boolean NOT NULL DEFAULT false`.

The migration is applied on the connected ProofPort database and matches its recorded migration version. The existing checklist row was verified to retain the strict defaults. The test script `tests/proofport_checklist_completion_rules.sql` creates synthetic Auth/workspace/checklist data and rolls it all back; it was executed successfully. No Commerce/Aivanta schema was changed.

Migration `20261213121957_proofport_ai_fk_covering_indexes` was applied to the designated Preview Supabase project after confirming the Preview URL. It adds three indexes on ProofPort-owned AI-message and notification-delivery foreign-key columns only; it changes no rows and touches no Commerce objects. The repository migration was renamed to this exact hosted ledger version to keep future fresh builds aligned.

## CI and security checks

GitHub Actions workflow now runs:
1. `npm audit --audit-level=high`
2. JavaScript syntax checks and unit tests
3. Vite production build (not deployment)
4. Playwright shell smoke tests
5. Real HTTP-origin app smoke tests
6. Mocked signup-to-first-business onboarding journey

The latest branch run [#49109485265](https://github.com/veerex758/Jumptask-clone/actions/runs/49109485265) passed on commit `b663fc53f37ad4ca69d3f13cf28d30259e302a63`. It reported zero high-severity npm audit findings, successful Deno type-checks for all six Edge Function entrypoints, 77 passing unit tests, successful Vite production build, desktop/mobile shell checks at 1440×1000, 390×844 and 360×800, HTTP-origin checks at desktop/mobile widths, mocked signup/onboarding acceptance and isolated local PostgreSQL migration/regression tests.

Performance advisor initially identified three ProofPort unindexed foreign-key paths on AI-message and notification-delivery tables. The additive migration `20261213121957_proofport_ai_fk_covering_indexes` has now applied the three matching indexes; those three warnings disappeared on the subsequent advisor check. Remaining unused-index findings were not used as a reason to drop any index, and no Commerce index was changed.

Supabase security warnings observed:
- Leaked-password protection disabled due to plan availability.
- Two authenticated SECURITY DEFINER functions were inspected directly: `proofport_create_workspace` and `proofport_set_requirement_review`. Both use an empty `search_path`, fully-qualified table references and `auth.uid()`; workspace creation requires an authenticated actor, while requirement review additionally checks workspace membership and linked evidence before marking matched. They remain intentionally callable and were not changed merely to silence a warning.
- Performance advisor lists unused-index informational findings across the shared database, including ProofPort and Commerce objects. No index was removed from either product. The missing notification-preference user foreign-key index was added because it supports user-delete cascade lookups even though the new index has little use on the fresh/low-volume table.

## Deployment and access notes

The current Vercel Preview `https://jumptask-clone-m5m25k56n-victor-35bc.vercel.app/` is Ready at code baseline `b663fc53f37ad4ca69d3f13cf28d30259e302a63`. The Preview `VITE_SUPABASE_URL` was verified as `https://cszkhqmdfvhvyxfqpcyv.supabase.co`. Vercel password and SSO protections are disabled; application authentication and RLS must protect workspace data. Supabase reports all six ProofPort Edge Functions active: `paystack-webhook` v6 (`verify_jwt=false`, Paystack HMAC checked in-handler), `paystack-webhook-recovery` v1 and `proofport-email-delivery` v1 (`verify_jwt=false`, `@supabase/server` `auth: 'secret'` checks the `apikey` credential), plus the existing authenticated v5/v11/v4 functions. Recovery and email workers are deployed but not scheduled or triggered. No payment or email test was sent during this work. A direct authenticated end-to-end browser test against the deployed Preview remains outstanding.

## External configuration and owner decisions still required

1. **Email delivery:** verify a Resend sender domain, configure Supabase custom SMTP/redirect allow-list, confirm `RESEND_API_KEY` and `PROOFPORT_EMAIL_FROM` are present, configure approved Vault-backed scheduling for the already-deployed `proofport-email-delivery` worker, then test Auth emails and notification delivery.
2. **AI:** configure `GROQ_API_KEY` and optionally a supported model in Supabase Edge Function secrets; then test success, quota exhaustion and provider failure.
3. **Payments:** approve plan prices and commercial terms, configure Paystack test credentials/webhook secret, test sandbox transactions and webhook retries, reconcile records, then separately authorise production payment activation. No pricing has been invented.
4. **Malware scanning:** choose a scanner and data-processing arrangement before any third-party transfer of customer files.
5. **Legal/support:** provide the legal operator name, support contact, privacy/retention choices and reviewed policy text.
6. **Recovery/operations:** run a disposable-workspace backup restore and recovery drill, configure monitoring/alerting and define incident response.
7. **Scheduling:** verify/enable the required `pg_net` support, store the approved Supabase secret key in Vault, and configure schedules for the already-deployed Paystack recovery and Resend workers. No key is stored in Git or browser code; no schedule was created in this delivery.
8. **Acceptance:** perform manual duplicate-file checks and real Auth/storage/Android tests using synthetic or redacted files.

## Release decision

**NO-GO for unrestricted public/commercial launch today.** Continue controlled engineering/preview work only. Do not upload highly sensitive customer documents, activate subscriptions, charge customers, merge the draft PR chain, or deploy to Production until the release gates above are resolved and the owner explicitly authorises release.


## Consolidated acceptance and recovery work (2026-12-12)

Working branch: `feature/proofport-full-acceptance` (PR #4 draft, targets the checklist-completeness branch). This branch adds a single `npm run test:all` / `npm test` command. CI now includes dependency audit, Deno checks for all six ProofPort Edge Function entrypoints, full Node unit tests, Vite production build, Chromium desktop/mobile shell smoke checks, HTTP-origin browser checks and the mocked signup-to-first-business journey.

The full baseline SQL suite (17 existing rollback/read-only tests) was executed against the designated ProofPort project. New rollback SQL tests also passed for Paystack lease claim, active-lease duplicate protection, stale-lease recovery, retry exhaustion and operator replay; and for email-only notification preferences, email queue leasing, retry/dead-letter/replay and sent-state persistence. The synthetic email test used an `.invalid` address and did not send a message. The security catalog test confirms the new email-delivery table has RLS, explicit authenticated deny, no authenticated table privileges and service-role-only queue functions.

Applied additive ProofPort-only migrations:
- `20261212100000_proofport_webhook_recovery_leases`
- `20261212101000_proofport_webhook_replay_attempt_floor`
- `20261212102000_proofport_notification_email_delivery`

Added code:
- `supabase/functions/paystack-webhook-recovery/index.ts` for leased scheduled Paystack retry/recovery.
- `supabase/functions/proofport-email-delivery/index.ts` for opt-in Resend notification delivery with provider idempotency and bounded retries.
- Edge Function source is **not deployed** and no external email/payment requests were made.
- Current Paystack webhook deployed in Supabase is still older than the new branch source. The live endpoint has not been replaced.
- Supabase currently has `pg_cron` and Vault but no `pg_net` extension and no ProofPort Vault secrets; therefore neither the Paystack recovery worker nor Resend delivery worker is scheduled. The existing expiry-notification cron remains active.
- No Auth SMTP, Groq API key or Paystack test secrets were configured.

The branch Preview is currently buildable and CI is configured to run the comprehensive local suite, but a green mocked browser journey is not equivalent to live sign-up/email, storage, provider, or Android device acceptance. No real customer records, sensitive documents, paid plan activation or payment were used.

Current launch decision remains **NO-GO** until provider secrets/sender DNS, actual signed-in end-to-end acceptance, payment sandbox, malware scanning decision, legal/support content, independent review, operations/recovery drills and owner approval gates are met.


## One-command acceptance and latest delivery (12 December 2026)

PR #4: [Add one-command full ProofPort acceptance suite](https://github.com/veerex758/Jumptask-clone/pull/4), draft and unmerged, based on the checklist-completeness feature branch. Current work branch is `feature/proofport-full-acceptance`, head SHA `2fc7040edeb21dd1959cf3162f23f4291aaa0352`.

Use `npm run test:all` or `npm test` to execute syntax checks, all Node tests, the Vite build, Chromium desktop/mobile smoke, HTTP-origin smoke and the mocked signup-to-business journey. CI adds an npm dependency audit and Deno type-checks all six Edge Function entrypoints. Both push and PR workflows passed on the current head.

All 17 previously existing SQL regression scripts were executed on the designated ProofPort project (rollback-only for data-mutating tests; otherwise read-only). Two further database regressions passed:
- `tests/paystack_webhook_recovery_claim.sql`: concurrency-safe claim, duplicate receipt while processing, expired lease recovery, bounded retry exhaustion, operator replay and re-claim.
- `tests/proofport_notification_email_queue.sql`: distinct opt-in channels, email-only notification, disabled-channel exclusion, durable lease, retry, dead-letter, replay and sent-state update. The test uses an `.invalid` synthetic email and sends nothing.

Additive ProofPort migrations applied:
- `20261212100000_proofport_webhook_recovery_leases`
- `20261212101000_proofport_webhook_replay_attempt_floor`
- `20261212102000_proofport_notification_email_delivery`

The latest Preview URL is `https://jumptask-clone-9way3157m-victor-35bc.vercel.app/`, deployment is Ready at the branch head, and HTTP status is 200. This is not a Production deployment.

The email/Paystack worker source is present and type-checked but not deployed. No ProofPort Vault secrets exist, `pg_net` is not enabled, the plan catalogue remains inactive/unpriced, and no real Resend, Groq or Paystack requests have been made. Current release decision stays **NO-GO** until external provider configuration, live real-account acceptance, malware scanning, legal/support, independent review, operations and owner approvals are completed.


### Resend retry safety-window control (12 December 2026)

Migration `20261212103000_proofport_email_idempotency_window` adds `last_provider_attempt_at` and a service-role-only pre-send gate. The Resend worker records every provider attempt before sending. If the last uncertain attempt is older than 23 hours, the queue entry is moved to failed/operator-review and neither automatic retry nor manual replay is permitted. This keeps the retry path inside Resend's published 24-hour idempotency-key retention window. The SQL regression now tests both a permitted retry inside the window and refusal to resend/replay after 24 hours. Migration dry-run, application and rollback-only regression passed. Resend itself has not been configured or called.


## Final database/security regression update (12 December 2026)

The current feature branch is `feature/proofport-full-acceptance`. After the earlier consolidated acceptance run, two more additive ProofPort migrations were applied and tested:
- `20261212103000_proofport_email_idempotency_window`
- `20261212104000_proofport_notification_send_gate`
- `20261212105000_proofport_jwt_role_claim_checks`

The email send gate now rechecks user opt-in and current profile email immediately before a Resend request. It blocks an uncertain send/replay when the prior provider attempt exceeds the 23-hour safety window (inside the documented Resend 24-hour idempotency retention). Both conditions are covered by the rollback SQL test; no message was sent.

The signed-JWT role migration updated 11 ProofPort privileged functions. The full 19-script ProofPort SQL suite was rerun afterward: AI quota, signup provisioning, Paystack finalisation, webhook receipt, billing grants, expanded business profile, checklist rules, document fingerprint uniqueness, FK indexes, document/Passport/expiry lifecycle, membership security, consultant portfolio isolation, requirement reviews, notifications, RLS, Storage/service grants, Paystack worker lease/replay and the Resend email queue/send-gate tests. All scripts executed without SQL errors; data-changing scripts use synthetic data inside rollback transactions. No Commerce/Aivanta tables were modified.

A catalog query now returns **zero** ProofPort `SECURITY DEFINER` functions that still reference deprecated `auth.role()`. Supabase Security Advisor continues to report the two intentionally authenticated RPCs (`proofport_create_workspace` and `proofport_set_requirement_review`) and the plan-limited leaked-password protection warning; their access checks were inspected, and the latter requires an owner-approved plan decision.

The current app Preview remains the Ready deployment from `3fe273b982555f1138ceb76e0d85d84c11bd28bf` (`https://jumptask-clone-doc3kq5y2-victor-35bc.vercel.app/`) and returned HTTP 200. The user-facing frontend had no changes after that preview commit; later commits are database/Edge Function source and operational documentation. The two new service workers and updated Paystack webhook remain undeployed and unscheduled until secrets, test-mode acceptance and Vault/pg_net setup are complete.


## Public experience and Help Centre (12 December 2026)

The landing page now includes a public FAQ and Plans section describing current scope and explicitly stating that plan prices/live card charges are not enabled. The signed-in application includes a Help & Support screen with guided shortcuts to profile, evidence vault, checklists and Vendor Passport plus pilot FAQs. No unverified support email, fake testimonials, legal operator identity or invented plan prices were published. The new screens are included in browser smoke and onboarding acceptance checks. They are committed to `feature/proofport-full-acceptance` but have not reached the current Ready Preview because Vercel rejected another build at the Hobby 100-deployments/24-hour API cap. Use the Git branch and CI evidence for the latest UI source; the older Preview does not contain these Help/FAQ additions.


## Configurable expiry alert windows (12 December 2026)

New migrations `20261212106000_proofport_configurable_expiry_alert_windows` and `20261212107000_proofport_expiry_worker_projection_fix` add per-member alert windows and the corrected dynamic expiry-job projection. The notification page offers 90/60/30/14/7/3/1 days before expiry and the expiry day; up to eight unique windows between 0 and 365 days are supported. Empty selection disables expiry reminders. Existing preferences default to the previous [30,7,0] schedule. The worker generates jobs for the union of member selections and sends each notification only to members who chose that window. New rollback SQL regression `tests/proofport_expiry_alert_preferences.sql` passed using two synthetic members in one workspace with different windows; it verified that neither member receives an alert outside their selection. Lifecycle, activity notifications, email queue and Storage/security regressions were rerun successfully after the change.


## CSV import/export unit coverage (12 December 2026)

Refactored the app's CSV parser, date normaliser, duplicate fingerprint and safe exporter cell encoding into `src/csv-import.js`, and added `tests/csv-import.test.js`. The one-command unit suite now directly exercises the same functions called by the app. Tests cover quoting/commas/multiline/doubled quotes, unmatched quotes, blank lines, 20,000-row limit, strict ISO and DD/MM/YYYY validation, duplicate matching across reference/non-reference records, and spreadsheet formula neutralisation. The full CI workflow is running on the commit containing this change; report its result separately when available.


## Consolidated database regression runner (12 December 2026)

All 20 SQL regression scripts are now concatenated, in their existing order and with their original transaction boundaries, in `tests/proofport_full_regression.sql`. The combined 92.7 KB script was executed once against the designated ProofPort project; it completed without SQL exceptions and returned the final configurable expiry-window assertions. A safe psql wrapper `tests/run-proofport-db-regressions.sh` and npm scripts `test:db` and `test:full` were added. To run both application and database suites on an operator workstation use `PROOFPORT_DATABASE_URL=<direct ProofPort DB connection> npm run test:full`; the URL is read only from the environment, is never echoed or committed, and must never be a publishable/browser key. GitHub Actions continues to run the app suite without any production DB credentials.

---

## Current-state reconciliation and release gates (13 December 2026)

This section supersedes earlier statements in this document about the active branch, PR merge state, CI setup, migration filenames, Preview deployment, and plan-catalogue status. Historical entries above are retained as an audit trail.

### Repository and completed engineering changes

- Active repository: `veerex758/Jumptask-clone`.
- Active working branch: `feature/proofport-foundation-2027-launch`.
- Current feature-branch commit at the start of this addendum: `18be5d1c8000c159af1580cb4d88d59d91913390`.
- PR #5, `test: verify Paystack duplicate finalization is idempotent`, was merged into this feature branch as `b9e9582d7f97d4cd434bf48f1e22336716cd4ba1`. It adds rollback-only Paystack duplicate-finalisation checks and a local-only Supabase regression workflow. The SQL runner now refuses non-loopback hosts.
- PR #6, `perf: add covering indexes for ProofPort AI and notification foreign keys`, was merged into this feature branch as `18be5d1c8000c159af1580cb4d88d59d91913390`. It adds three ProofPort-only composite foreign-key indexes and exact schema assertions. Neither PR changed `main`.

### Validation evidence

- PR #5 checks passed, including a fresh isolated Supabase local stack, replay of repository migrations, rollback-only SQL regressions and teardown (GitHub Actions run #49011234245, attempt 3). Its post-merge run #49082108819 also completed successfully.
- PR #6 checks passed before merge (GitHub Actions run #49082216281): application checks, dependency audit, Edge Function type-check, browser suite, isolated local Supabase migration rebuild and all synthetic rollback-only database regressions.
- On the merge commit, application checks passed in run #49082433948. The post-merge database job was still being finalised at the time of this update; use the live Actions run for its final conclusion.
- The latest Vercel Preview for the feature branch is deployment `dpl_2o3mcDM6StpsVEETXcwWfs55N7B7`, reported READY, URL: https://jumptask-clone-3tnr69hxi-victor-35bc.vercel.app/. This is a Preview, not Production.
- The Preview `VITE_SUPABASE_URL` was read from Vercel environment metadata and its host matched the designated ProofPort project `cszkhqmdfvhvyxfqpcyv.supabase.co`.

### Database history and change boundary

The hosted Supabase project `cszkhqmdfvhvyxfqpcyv` is named `supabase-bistre-mirror`. It contains both ProofPort and Commerce migration history/tables. The 35 ProofPort migration files that correspond to migrations already recorded in Supabase now have exact matching version/name filenames in the repository. Nine filenames were aligned to the recorded versions without changing their SQL contents and without modifying the hosted migration ledger.

PR #6 adds one further, not-yet-applied ProofPort migration: `20261213080000_proofport_ai_fk_covering_indexes.sql`. It creates:
- `proofport_ai_messages(conversation_id, workspace_id)`
- `proofport_ai_messages(workspace_id, user_id)`
- `proofport_notification_deliveries(workspace_id, user_id)`

These indexes cover the three foreign keys identified by the Supabase Performance Advisor. The migration passed isolated local replay and its read-only assertions passed in PR CI. **It has not been applied to the hosted Supabase project.** The live advisor may continue to report these missing indexes until an appropriately isolated hosted environment is confirmed and the migration is authorised/applied.

Do not run `supabase db push` from this ProofPort repository against the current shared project: the hosted ledger also contains Commerce migrations that are intentionally absent from this repository. No hosted SQL, migration, storage object or customer record was changed during this update. No Commerce/Aivanta tables or data were modified.

### Live security and infrastructure observations

- `proofport-documents` is a private bucket with a 10 MiB upload limit. Its Storage policies scope reads to workspace members and deletes to workspace owners/admins.
- RLS is enabled on the reviewed ProofPort and Commerce tables. Webhook receipt rows are not directly readable/writable by anonymous or authenticated roles; worker RPCs are restricted to service-role execution.
- The server-side AI request quota is set to 20 requests per user/workspace per hour.
- `pg_cron` and `supabase_vault` are installed; `pg_net` is not. The daily ProofPort expiration-notification cron is active. No scheduled Paystack recovery or email-delivery worker was found.
- Deployed Edge Functions include `paystack-initialize`, `paystack-webhook`, `procurement-assistant` and `proofport-manage-members`. The deployed Procurement Assistant source matches the feature branch. The deployed Paystack webhook is older than the current branch implementation. The `paystack-webhook-recovery` and `proofport-email-delivery` functions exist in repository source but are not deployed.
- Supabase Security Advisor reports leaked-password protection disabled. It also flags two authenticated SECURITY DEFINER RPCs: `proofport_create_workspace` and `proofport_set_requirement_review`. Source inspection confirms both use an empty search path and validate the authenticated actor; workspace creation binds ownership to `auth.uid()`, while requirement review checks membership role and requirement/workspace association. Keep the Advisor warning visible and retain regression coverage.
- The live plan catalogue currently contains active 30-day NGN entries: Supplier ₦4,900, Team ₦14,900 and Consultant ₦24,900. Owner approval of these prices has not been independently confirmed. Do not enable live charging or initiate real transactions until the owner confirms the prices and provider settings.

### Remaining release blockers

| Area | Current state |
|---|---|
| Authentication security | Leaked-password protection is disabled in Supabase Auth; enable and verify it in the designated project. |
| Email and account recovery | SMTP/delivery acceptance is not verified with a real controlled account. |
| AI provider | Real Groq request/tenant-scope acceptance still requires provider credentials and controlled testing. |
| Paystack | Sandbox acceptance, webhook-secret verification and reconciliation have not been demonstrated in this run. The currently deployed webhook is behind repository source. |
| Durable workers | Recovery/email worker source is not deployed; `pg_net` and schedules are not configured. |
| Pricing and subscriptions | Prices are active in the catalogue, but owner approval is unconfirmed; full subscription lifecycle, renewals, cancellations and provider reconciliation still need demonstrated end-to-end acceptance. |
| Document safety | Malware scanning is not implemented/verified. |
| Data recovery | A documented, tested backup/restore and disaster-recovery drill remains outstanding. |
| Operations and legal | Monitoring/incident response, independently reviewed security, accurate legal/privacy/terms and a verified support operation remain release gates. |
| Customer acceptance | Real signed-in acceptance, cross-tenant attack tests, and current Android/iOS/desktop device testing remain outstanding. |
| Live infrastructure | Confirm a dedicated/isolated Preview Supabase target before deploying any database migration or Edge Function. Do not use the current shared ProofPort/Commerce project as a migration target without an approved isolation plan. |

### Release decision

**NO-GO for public/commercial launch.** The feature branch now has stronger local CI, migration-history alignment, and a tested additive index migration. These are engineering improvements, not proof of live provider readiness or production security. No production deployment, hosted database migration, Edge Function deployment, live payment, or real-money charge was performed. Keep Production locked until each applicable release gate is demonstrated and the owner authorises release.


## Security, malware scanning and privacy controls (18 December 2026)

- The authenticated workspace-creation and requirement-review RPC signatures are retained as SECURITY INVOKER public wrappers. Their elevated write implementations are placed in the non-exposed proofport_rpc schema, where SECURITY DEFINER helpers keep an empty search_path, fully-qualified table references, and explicit auth.uid() / workspace membership checks. Database regression checks assert the wrapper/helper modes and anonymous denial.
- Uploaded files are staged in the private proofport-quarantine bucket. The application calls proofport-scan-document; only a clean ClamAV result publishes the file into proofport-documents. Missing scanner configuration, outages, unknown results and infected files fail closed. The separate ClamAV container service is included in services/proofport-malware-scanner; production deployment and real EICAR acceptance still require a reachable HTTPS host and two Edge Function secrets.
- Workspace owners/admins can configure retention windows (30–3,650 days) for documents, activity records and checklists. Age is measured from the stored record creation timestamp. NULL means retain until manually deleted. The scheduled worker is separate and must be deployed and scheduled using supabase/operations/schedule_proofport_retention_worker.sql. It does not purge payment or audit history.
- Account deletion requires a recent password re-authentication and typed confirmation. It refuses deletion when the account owns a workspace with other members or still belongs to a workspace owned by another team. Sole-member workspaces and files are removed via the Storage API before the Auth user is deleted. Payment and audit actor references are set NULL so historical records can remain without the deleted account foreign key.
- Supabase Auth leaked-password protection remains an Auth-project setting, not an application feature. The ProofPort Supabase organization is currently on the Free plan; Supabase lists this HaveIBeenPwned-backed control as unavailable on Free and included on Pro and above. It cannot be enabled on the current plan. Do not represent the database advisor warning as resolved. A plan change requires explicit approval; no upgrade was made.
- The code-level and database checks in this branch are an internal security review, not an independent external penetration test or compliance certification. A separate third-party assessment remains recommended before public launch.


## AI document analysis and usage accounting (18 December 2026)

- The assistant accepts up to four explicitly selected files per message. It checks tenant membership, requires a matching clean ClamAV scan record, verifies SHA-256 against the scanned object, and requests bounded text extraction from the authenticated private document service. No document contents or document filenames are sent to Groq by default; unselected document libraries are summarized only by a count.
- PDF, DOCX, XLSX and CSV selectable text are supported. PDF text extraction is limited to 6 MB and 25 pages; Office ZIP expansion is capped per entry and CSV/Office output is limited to 12,000 characters per file. Scanned-image PDFs and images are not OCR'd and are not represented as analyzed. Text extracted from documents is untrusted data and is protected against prompt-injection instructions in the model system prompt.
- Document extraction runs in the same private Node/ClamAV service rather than in the Supabase Edge Function. Supabase Edge Functions have a 256 MB worker memory limit and a 2-second CPU budget; CPU-heavy parsing inside the hosted Edge Function risks resource-limit failures. See the current Supabase limits: https://supabase.com/docs/guides/functions/limits.
- AI usage reservations are atomic per workspace and user. Reservations count while active; failed pre-delivery requests are released; saved replies are settled as completed. Expired reservations are released on the next claim. Existing historical usage rows remain completed.
- Workspace creation is account-owned, not workspace-member-count based: Free accounts may own one workspace; accounts with an active paid workspace subscription may own up to five. A per-user advisory transaction lock makes the check atomic across devices.
- Live Groq provider responses still require the migrations and updated function to be deployed and the user to run the in-app "Test Groq connection" action. Automated unit/type checks do not prove that the live secret, model and provider account are valid.

## Live security and AI rollout status (18 December 2026)

The following changes have been applied to the ProofPort production database:

- `proofport_create_workspace(text)` is now a `SECURITY INVOKER` wrapper around a non-exposed helper. Free accounts can own one workspace; accounts with an active paid supplier/team/consultant workspace can own up to five. The check uses a transaction advisory lock. The clean document Storage insert policy was verified unchanged.
- AI usage reservations and settlement are live. Existing usage remains counted as completed history. New requests reserve quota after context loading; failed requests release it; saved answers consume it. Reserve and settle RPCs are service-role-only.
- `proofport_set_requirement_review(...)` is now a `SECURITY INVOKER` wrapper around a private workspace-checked helper. The database security advisor no longer reports authenticated-executable `SECURITY DEFINER` functions.

The current security advisor still reports leaked-password protection disabled. This is an Auth-project plan/configuration feature and has not been enabled or upgraded.

The procurement assistant is deployed as Edge Function version 16 with JWT verification enabled. It now supports metadata-only workspace context by default, a non-billable Groq connectivity diagnostic, and explicit per-message document selection. The private scanner host, scan-ledger migration and scan Edge Function are not yet deployed. Until then, selected-document analysis returns a fail-closed error and does not transmit file contents to Groq. No real Groq provider response has been confirmed through a signed-in browser session in this release.

The ClamAV + private text-extraction container, HTTPS reverse proxy, and synthetic EICAR acceptance script are in the repository. No host was provisioned and the real EICAR test has not run because no connected container host or Docker runtime was available. Keep the existing direct document upload policy active until the service is hosted, secrets are configured and the coordinated quarantine migration/Edge Function cutover is ready.
