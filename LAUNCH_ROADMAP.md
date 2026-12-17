# ProofPort — 1 January 2027 launch roadmap

## Owner pricing approval update — 17 December 2026

The owner has explicitly approved the existing 30-day NGN prices: Supplier ₦4,900; Business team ₦14,900; Consultant ₦24,900. PR #10 merged the public pricing display and updated test assertions into the feature branch. The live catalogue already reflects these active prices; no database or subscription/payment records were changed. Pricing approval is complete. Paystack provider configuration and sandbox acceptance remain open, so no live charges may be taken yet.


## Post-merge verification update — 17 December 2026

PR #7 (visual identity) and PR #9 (billing approval guard and audit corrections) are merged into `feature/proofport-foundation-2027-launch`. Current feature-branch HEAD: `775a255c1b0f28cedfa3a356540c7766653b84cd`.

GitHub Actions run #547 passed the full app/Playwright suite, Deno checks and dependency audit, as well as the isolated local Supabase migration rebuild and rollback-only SQL regressions. The latest Vercel Preview for the feature branch is **READY** at https://jumptask-clone-fh39bjamh-victor-35bc.vercel.app/; the page and both ProofPort wordmark assets return HTTP 200. The page also displays the owner-approved prices (₦4,900, ₦14,900 and ₦24,900 per 30 days) and the no-live-charges notice. This is a Preview deployment only.

The source-side Paystack checkout approval gate is merged but not deployed to the hosted Supabase function; the live initializer remains v5. The catalogue still has three active paid plan rows, an existing active Supplier subscription and a successful Paystack attempt. The mode of that payment remains unknown; the owner has since confirmed all three active prices. Owner price approval is complete. Do not enable live paid checkout or perform charges until provider mode, webhook verification, sandbox replay/reconciliation and an authorised backend rollout are completed.

The daily expiry-notification worker is active and its latest run succeeded. Paystack recovery and email-delivery workers remain unscheduled; real Auth email, Groq request, Resend email, cloud restore drill, malware scanning, legal/support identity, retention/deletion policy, independent security review, real multi-account/device acceptance and customer pilots remain open.


## Stage reconciliation — 17 December 2026

The repository and infrastructure audit is complete. The approved identity and responsive UI refresh has been integrated into the working feature branch. The hosted Bistre database is now verified as ProofPort-only: the Commerce tables/RPCs/private schema are absent, ProofPort public tables have RLS enabled, and its document bucket is private. The working branch's previous full CI run and isolated database regression job passed; the new merged head still needs a fresh CI run and Preview verification.

The product workflows are substantially implemented, but ProofPort is **not launch-ready**. Open gates are real Auth email acceptance; Groq provider acceptance; scheduled Paystack recovery and notification-email delivery; Paystack test/live mode verification and rollout of the new fail-closed checkout guard; malware scanning; policy/legal/support content; account deletion and retention; a cloud restore drill; monitoring and incident response; independent security review; real two-account and consultant access testing; mobile-device acceptance; and customer interviews/pilots.

The live plan catalogue contains the three owner-approved active 30-day NGN prices and one active Supplier subscription plus a successful Paystack attempt record. The payment mode is not verified by the metadata inspected. Preserve existing records; price approval is complete, but Paystack test/live mode, webhook configuration and sandbox acceptance remain open. The checkout guard is source-only until a separately authorised Edge Function deployment.


## Product

A vendor-owned supplier document wallet for Nigerian SMEs and contractors that repeatedly prepare onboarding and procurement documentation.

## Current cloud application baseline (0.8 feature branch)

ProofPort is now an authenticated Vite application using Supabase Auth, workspace membership and PostgreSQL Row Level Security. The implemented foundations include multi-business workspaces, supplier profiles, private document storage, version history, expiration tracking, in-app renewal notifications, Vendor Passport snapshots, buyer checklists, evidence-to-requirement matching, readiness scoring, printed reports, submission-pack ZIP export, CSV portability, full workspace ZIP backup and owner/admin restore, AI assistance over authorised workspace metadata, and a Paystack checkout/webhook foundation. The hosted paid plan rows are active at owner-confirmed prices; the fail-closed checkout guard is merged in source but not deployed to the hosted function.

The working code and Supabase project are separate from Commerce and Aivanta product logic. Preview is the only authorised app deployment target. The current feature branch has passing GitHub Actions checks and a Ready Vercel Preview. This is not production-ready: SMTP delivery, malware scanning, external notifications, an independent security review, operational recovery drills, Paystack provider configuration and live payment acceptance remain open; the owner-approved prices are published.

## Milestones

### Phase 1 — Repository foundation
- Move the prototype into this repository with a single source of truth for application JavaScript.
- Add repeatable setup instructions, lint/syntax checks and CI.
- Preserve the existing supplier workflows and document the test limitations.
- Establish a staging/preview environment before any production deployment.

### Phase 2 — Customer validation
- Interview at least 15 target suppliers.
- Recruit at least 5 supervised pilot businesses.
- Observe document collection and procurement-readiness workflows.
- Confirm which buyer requirements recur and which outputs recipients actually accept.
- Do not infer institutional endorsement from user-generated checklists or passports.

### Phase 3 — Production security and reliability

Implemented foundations: Supabase Auth/session handling, workspace roles, RLS tenant isolation tests, private document storage and signed access, version history, audit events for requirement reviews, bounded upload MIME/size checks, CSV portability and full ZIP workspace backup/restore.

Still required before accepting sensitive customer documents: configure and test email confirmation/password-reset/invitation SMTP; define and test retention and account deletion; add malware scanning/content disarm; complete an independent security and privacy review; run real backup-restore and incident-recovery drills; verify monitoring and alerting; and complete real-device browser acceptance. Supabase leaked-password protection is currently unavailable on the connected plan.

### Phase 4 — Customer-ready workflow

The guided onboarding, business profile, buyer checklists, requirement mapping, supplier-prepared Passport, print reports, submission-pack export and in-app expiration notifications are implemented. Remaining work: verify real Auth email delivery; build and test opt-in external email notifications and preferences; publish reviewed privacy/terms/support information; and establish a staffed support and incident-response process. Do not describe user-supplied files as independently verified.

### Phase 5 — Controlled launch
- Start with a small cohort and explicit pilot terms.
- Monitor errors, failed uploads, recovery outcomes and support requests.
- Expand only after the first cohort completes the core workflow successfully.
- Announce paid plans only after willingness-to-pay validation and production controls are in place.

## Release gates

A public launch involving real business documents remains blocked. Current evidence and gaps:

| Gate | Status | Evidence / remaining work |
|---|---|---|
| Authentication and authorization | **PARTIAL** | Supabase Auth sessions and server/database permissions exist; real confirmation, reset and invitation email delivery needs SMTP setup and acceptance. |
| Tenant isolation | **IMPLEMENTED AND TESTED** | SQL tests cover tenant/workspace isolation, consultant membership and role restrictions. Re-run against a dedicated test tenant before launch. |
| Private document storage | **IMPLEMENTED AND TESTED** | Private bucket, signed URLs, MIME/size restrictions and role-based Storage policies are in place; malware scanning and independent security review are still absent. |
| Malware scanning | **NOT IMPLEMENTED** | Choose and configure a scanner and content-disarm strategy without silently sending customer files to an unapproved third party. |
| Deletion, retention and recovery | **PARTIAL** | Workspace clear and ZIP restore paths exist; define retention/deletion policy, full account deletion, and complete real recovery drills. |
| Privacy notice and terms | **NOT COMPLETE** | Publish reviewed policies with the operator identity, contact channel, retention and processing details. |
| Browser/mobile acceptance | **PARTIAL** | CI runs shell, HTTP-origin and mocked onboarding checks; real Auth/storage multi-account E2E and Android device acceptance remain. |
| Backup restoration | **PARTIAL** | Full ZIP backup/restore is implemented and mock-flow tested; no independent restore/DR drill against disposable cloud data has been recorded. |
| Monitoring/support/incident response | **NOT COMPLETE** | Define owners, alerting, escalation and customer support channel. |
| Customer validation | **NOT COMPLETE** | Complete the supplier interviews and supervised pilot described in PILOT_KIT.md. |

## Launch promotion

**Founding Supplier Programme** — invite a limited first cohort to guided early access, with a direct feedback channel and early-adopter benefits. Do not promise security, verification, buyer acceptance or features that are not shipped. Any promotional offer and eligibility terms must be published clearly before launch.

## Working rule

Ship small, test each change, use preview before production, and report exact commits and test evidence. Never label a mock, local-only or simulated test as a production integration or end-to-end verification.
