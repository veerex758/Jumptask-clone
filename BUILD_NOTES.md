# ProofPort 0.4.0 — cloud foundation notes

## Architecture

- Vite builds the browser app; `src/main.js` owns Supabase Auth and session state.
- `app.js` loads the current user's workspace and persists the supplier profile, document metadata, activity rows, checklists, requirements and document mappings.
- Original documents are uploaded to the private `proofport-documents` bucket using `<workspace UUID>/<document id>/<sanitised filename>` object paths.
- PostgreSQL RLS checks an authenticated user's `workspace_members` membership for every tenant-owned table. Composite foreign keys prevent a checklist mapping or activity attachment from crossing workspace boundaries.
- Signup trigger `public.handle_new_proofport_user()` provisions a profile, workspace and owner membership. It uses a fixed empty search path and is not executable by API roles.

## Database migrations

- `20261211000015_proofport_core.sql` — profiles, workspaces, memberships, supplier records, documents, checklists, requirements, RLS, signup trigger and private storage policies.
- `20261211000036_proofport_fk_indexes.sql` — indexes for composite foreign keys and ownership filtering.
- `20261211000456_auth_user_workspace_cascade.sql` — ensure account deletion cascades through the owned workspace.
- `20261211000858_proofport_role_policies.sql` — add viewer/editor/owner permissions to application data and private files.
- `20261211000919_proofport_role_policy_cleanup.sql` — use exactly one RLS policy per table command to remove overlapping-policy performance warnings.

The migrations were applied to `supabase-bistre-mirror` and verified using the Supabase project tools. The Supabase CLI was not installed in the build container, so the checked-in filenames were aligned to the versions returned by the remote migration ledger after the successful MCP-applied migrations. Direct npm dependencies are pinned in `package.json`; creating a generated `package-lock.json` was blocked because this container could not resolve `registry.npmjs.org`, so CI must install dependencies on its network-enabled runner and a lockfile should be committed before the preview release gate. The project also contains `commerce_*` tables and migration entries created outside this ProofPort branch; they were not changed or queried by ProofPort. This means the Supabase project is currently shared at the database-project level, even though the ProofPort tables and storage policies use a separate named data model. Keep this in mind when deciding whether strict project-level separation is required before launch.

## Verification status

- `node --check app.js` — pass.
- `node --check src/main.js` — pass.
- Node built-in domain tests — pass (4 tests).
- Supabase list_tables — nine app tables found, all with RLS enabled.
- Supabase security advisor — zero security lints. Performance advisor — the overlapping-policy warning was resolved; unused-index INFO notices remain because this is a newly provisioned application with no normal workload yet.
- Synthetic Auth users and supplier data were tested inside rolled-back transactions; signup-trigger provisioning worked, tenant A could not read tenant B's supplier profile, and a viewer could read their own profile but an attempted update affected zero rows.
- Playwright source-shell checks passed at 1440, 390 and 360 px. The HTTP-origin test is intended for CI but could not run in this execution container because npm dependency installation timed out; the managed browser policy also blocks localhost navigation.
- A real authenticated end-to-end run (signup, profile writes, file upload/download, checklist mapping and cross-account browser checks) remains a release gate.

No preview or production deployment has been created or triggered.