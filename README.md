# ProofPort

ProofPort is a supplier-owned workspace for Nigerian SMEs and contractors to organise business documents, track expiry dates and prepare for buyer-specific onboarding and procurement requirements.

**Promise:** organise your business documents, track expiry dates and prepare the evidence a specific buyer requests—without rebuilding the paperwork every time.

## Current application foundation

This branch contains the 0.5.0 supplier-readiness update built on the 0.4.0 cloud foundation:

- Email/password sign-up and sign-in with Supabase Auth.
- A starter workspace and owner membership created when a new Auth user is created.
- Supplier business profile, operating details and Vendor Passport.
- Private document vault with issue/expiry dates and signed downloads.
- Procurement checklists, source/review date, heuristic document suggestions and document-to-requirement mapping.
- Explainable 0–100 supplier-readiness score based on profile completeness, five core evidence groups, document freshness and buyer-specific checklist mappings. It is an organisation aid, not a tender-eligibility decision.
- Expanded printable Vendor Passport with evidence register, buyer-preparation summary and provenance disclaimers.
- Multi-business accounts: workspace selector and owner-only business creation; each business has separate workspace-scoped documents and records.
- Rule-based procurement guidance plus an authenticated Edge Function scaffold for optional AI answers using workspace metadata only.
- ProofPort-specific subscription metadata table and plan/status view; payment processing, recurring billing and webhook reconciliation are not connected.
- Activity records, CSV import/export and metadata-only JSON export.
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
npm run check
npm run test:unit
npm run build
npm run test:smoke
npm run test:origin
```

`npm run test:smoke` checks the source UI shell at desktop and mobile sizes. `npm run test:origin` starts Vite and tests the actual application module graph over HTTP in Chromium, but uses no real credentials; real Auth, Storage and cross-account workflow E2E still require a secured test account/environment. Do not treat its result as production browser verification.

## Security and pilot limitations

- The `proofport-documents` bucket is private. The app creates short-lived signed download URLs only after the signed-in user can read the matching object under RLS.
- The current upload validation allows PDF, JPEG, PNG, DOCX, XLSX and CSV files up to 10 MB. Malware scanning and content disarm/reconstruction are not implemented.
- The procurement assistant Edge Function is deployed with JWT verification enabled. It returns a configuration response until `OPENAI_API_KEY` is configured as a server-side Supabase Function secret; the browser falls back to rule-based guidance. No file contents are provided to the assistant.
- `proofport_subscriptions` is a plan/status metadata foundation. No payment provider, checkout, recurring charge, webhook, invoices or cancellation flow is live. Clients have read-only access to subscription metadata.
- Authentication and workspace RLS are implemented, but independent application security review, abuse/rate-limit controls, operational monitoring, retention/deletion policy and recovery drills remain release gates.
- JSON export currently contains supplier metadata only; original document files are not included. Self-service restore is intentionally disabled until a secure restore workflow exists.
- Email confirmation and allowed redirect URLs must be configured for the preview host before inviting users.
- Do not use this build to collect highly sensitive identity, banking or health documents. Begin pilots with synthetic or redacted files until the security review is complete.

ProofPort helps suppliers prepare and organise evidence. It does not authenticate source documents, certify compliance, decide tender eligibility, submit bids or guarantee buyer acceptance.

## Release policy

The 1 January 2027 target is a controlled pilot target only. Production remains disabled until the release gates in [LAUNCH_ROADMAP.md](./LAUNCH_ROADMAP.md) are met and the owner explicitly authorises production deployment.