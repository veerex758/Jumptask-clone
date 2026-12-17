# ProofPort 0.8 — supplier workflow, backup reliability and checklist completion

## Architecture

- Vite builds the browser app; src/main.js owns real Supabase Auth email/password sessions.
- The Auth signup trigger provisions a profile, starter workspace, owner membership and founding free plan.
- Workspace creation uses the authenticated proofport_create_workspace RPC. Workspace switching uses the current user's own memberships.
- Owners/admins use the JWT-verified proofport-manage-members Edge Function to list members, invite an existing or new Auth account, change member/viewer/admin roles and remove membership. Only the owner can appoint admins. The service-role credential is never sent to the browser.
- app.js persists supplier profiles, business activity, document metadata, checklists, requirements and mappings in the active workspace. RLS and composite workspace foreign keys enforce tenant isolation.
- Original documents live in the private proofport-documents bucket. Each replacement uses a new object path. Database triggers automatically increment documents.version_number and record an immutable row in proofport_document_versions. Previous files remain private and can be downloaded or restored as a new version.
- Issued Vendor Passports are immutable JSON snapshots in proofport_vendor_passports. Owner/admin revocation is permanent and attributed to the signed-in actor.
- The daily pg_cron schedule invokes proofport_private.run_expiry_notification_worker(100). The worker enqueues idempotent 30-day, 7-day and expired alerts, claims with FOR UPDATE SKIP LOCKED, creates a per-user in-app notification, retries with backoff, and moves repeatedly failing jobs to failed.
- Full backups are ZIP files containing backup.json plus the current original object for every document. Restore uses a bounded ZIP parser with CRC/path validation, re-uploads originals into the selected private workspace and remaps document IDs. Previous historical versions are not exported; restored originals start at version 1.

## Applied database migrations

| Migration | Scope |
|---|---|
| 20261211000015_proofport_core.sql | Profiles, workspaces, memberships, supplier profiles, documents, activity, checklists, RLS, signup trigger, private Storage bucket and policies |
| 20261211000036_proofport_fk_indexes.sql | Composite-FK and ownership indexes |
| 20261211000456_auth_user_workspace_cascade.sql | Auth user/workspace deletion behavior |
| 20261211000858_proofport_role_policies.sql | Viewer/editor/owner permissions |
| 20261211000919_proofport_role_policy_cleanup.sql | One policy per table command |
| 20261211154318_proofport_lifecycle.sql | Document version history, immutable Vendor Passports, notifications and scheduled worker |
| 20261211154347_proofport_lifecycle_hardening.sql | Explicit client deny for worker queue and indexes on lifecycle FKs |
| 20261211155020_proofport_lifecycle_worker_access.sql | Service-role schema usage/execute for the private expiry worker |
| 20261211203749_proofport_checklist_completion_rules.sql | Per-checklist completion target, optional-requirement inclusion and expiring-soon planning policy |
| 20261211204909_proofport_webhook_receipt_hardening.sql | Durable signed webhook receipt metadata, bounded retry/dead-letter state and idempotent payment finaliser |
| 20261211205700_proofport_document_fingerprint_uniqueness.sql | Nullable document SHA-256 fingerprints and workspace-scoped unique index |
| 20261211210048_proofport_workspace_activity_notifications.sql | Workspace activity notifications, per-user in-app preferences, event triggers and expiry-worker preference filtering |
| 20261211210546_proofport_notification_preferences_user_idx.sql | Index notification preference Auth user foreign key |

The designated Supabase project is the ProofPort Bistre project. On 16 December 2026, the guarded `proofport_bistre_commerce_isolation` migration removed the empty Commerce-only tables, public RPC wrappers and `commerce_private` schema after checking that the named Commerce tables contained no rows. A follow-up live catalog query confirmed zero `commerce_*` public tables, zero Commerce public RPCs and no `commerce_private` schema. Commerce remains on its separate Supabase project; historical migration-ledger entries are retained for audit history.

## Verification evidence

- Live SQL tests passed during this delivery; mutating tests used explicit BEGIN/ROLLBACK and read-only tests made no writes:
  - tests/onboarding_signup_flow.sql: signup trigger, owner workspace, free plan, supplier profile, checklist/requirements and cross-tenant isolation.
  - tests/rls_isolation.sql: tenant data and Storage reads, viewer own-profile read, viewer write rejection.
  - tests/proofport_portfolio_isolation.sql: consultant multi-workspace access and tenant visibility.
  - tests/security_storage_policies.sql: private bucket, MIME/size restrictions, role-scoped Storage policies, subscription/payment/AI guardrails.
  - tests/proofport_lifecycle.sql: v1→v2 history, Vendor Passport revocation, cross-tenant passport/version isolation, notification job access denial and actual in-app expiry alert creation.
  - tests/proofport_requirement_review_flow.sql: human review guard, expired evidence rejection, cross-tenant denial and immutable review history.
  - tests/proofport_billing_grants.sql and tests/paystack_finalize_transaction.sql: least-privilege billing grants and atomic/idempotent test finalisation; no external payment or real charge.
  - tests/ai_usage_quota.sql: atomic quota enforcement.
  - tests/proofport_membership_security.sql: membership and create-workspace permission boundaries.
  - tests/proofport_checklist_completion_rules.sql: new completion-rule defaults, valid persistence and check-constraint rejection; all synthetic rows rolled back.
  - tests/proofport_document_fingerprint_uniqueness.sql: same-workspace duplicate hash rejected, identical hash allowed in another business, RLS hides the other tenant's row, malformed hash rejected; synthetic rows rolled back.
  - tests/proofport_activity_notifications.sql: per-member document event delivery and notification preference opt-out; synthetic users/workspaces/documents were rolled back.
  - tests/paystack_webhook_receipt.sql: signed receipt idempotency, duplicate delivery counts, retry progression, eight-attempt exhaustion and terminal-state preservation; all synthetic webhook rows rolled back.
- The current Supabase security advisor shows two authenticated SECURITY DEFINER RPC warnings: proofport_create_workspace and proofport_set_requirement_review. Both are authenticated-only, have an empty search_path and perform explicit auth.uid()/workspace-membership validation; retain them as documented exceptions rather than weakening their functionality. Leaked-password protection remains disabled because the connected Supabase plan does not expose the setting.
- Current PR CI [#48875726880](https://github.com/veerex758/Jumptask-clone/actions/runs/48875726880) passed on `aeccc3ecf1e9a3b07d1bae69585386a71a960f2f`: npm dependency audit, Node syntax and unit/domain tests, Deno webhook type-check, Vite production build, Playwright shell, HTTP-origin smoke and mocked signup-to-business onboarding.

## Known operational limits

- Team invitation emails depend on Supabase Auth SMTP/email and redirect URL settings. Existing Auth accounts can be attached to a workspace without sending a new invite.
- Workspace activity triggers and expiry processing create per-user in-app notifications; each user can pause new inbox events. Email/SMS/WhatsApp delivery is not configured.
- A revoked Vendor Passport is no longer an active ProofPort record; a downloaded/printed copy cannot be recalled.
- The full portable ZIP includes current document originals only, not earlier retained versions.
- Full ZIP backups are limited to 1,000 documents plus the backup manifest, 20,000 activity records, 500 checklists and 50 MB total uncompressed content. Current originals are included; older document version history is not. Restore merges records/documents and replaces the business profile; test it on disposable workspaces before relying on it as disaster recovery.
- The webhook receipt-hardening and recovery migrations are applied and tested in the database. The updated `paystack-webhook` Edge Function v6 is deployed and active; `paystack-webhook-recovery` v1 is also deployed and active with Supabase secret-key authentication. The recovery worker has not been scheduled or invoked, and Paystack sandbox reconciliation remains outstanding.
- Malware scanning/content disarm and independent security review are not implemented. Use synthetic/redacted files for external pilot testing until those controls are added.
- Leaked-password protection is disabled and cannot be enabled on the connected Supabase plan; upgrading the project plan is an owner decision.

Production remains disabled. The feature branch must pass CI and complete the external security/operational release gates before public launch.

## Deployment snapshot — 13 December 2026

The designated ProofPort Supabase project reports all six ProofPort Edge Functions active:
- `paystack-webhook` v6: public transport with in-handler Paystack raw-body signature verification.
- `paystack-webhook-recovery` v1: internal worker protected with `@supabase/server` `auth: "secret"`.
- `proofport-email-delivery` v1: internal worker protected with `@supabase/server` `auth: "secret"`.
- Existing `paystack-initialize` v5, `procurement-assistant` v11 and `proofport-manage-members` v4 remain active with their existing authenticated configuration.

The recovery and email workers are deployed but have not been scheduled or invoked. Resend/Paystack runtime credentials, sender-domain verification and a Vault-backed scheduler are not verified by this delivery. No email was sent, no payment was initiated and no real-money charge was made. Production deployment and promotion remain locked.
