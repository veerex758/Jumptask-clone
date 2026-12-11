# ProofPort — 2027 product and business plan (v0.3)

## 1. Product thesis

ProofPort is a vendor-owned document wallet and submission-preparation tool for small suppliers and contractors who repeatedly have to provide company, tax, banking, compliance and past-project documents to different buyers.

**Promise:** Prepare your supplier profile once, keep the documents current, and assemble a recipient-specific evidence pack without rebuilding the paperwork from scratch every time.

The 0.4.0 foundation adds Supabase Auth, workspace-scoped Postgres data and a private document bucket. The first public-facing release remains a controlled pilot while upload scanning, recovery, independent security review and operations are completed. The product does not authenticate documents, submit bids, guarantee eligibility, provide legal advice or score creditworthiness.

## 2. The problem we are testing

Public procurement and enterprise supplier onboarding can ask for a long, overlapping set of documents. Examples published by Nigerian institutions include:

- NIRSAL's vendor portal lists CAC incorporation evidence, tax clearance, VAT registration, audited accounts, pension/ITF/NSITF compliance, evidence of similar projects and a company profile: https://vendor.nirsal.com/
- NIMC's vendor requirements list company registration, three years of tax clearance, TIN, audited accounts, ITF and PenCom compliance, similar-project evidence, bank capability and BPP registration: https://nimc.gov.ng/compulsory-requirements/
- CBN procurement guidance lists CAC registration, tax clearance and pension clearance, with TIN and certified bank details needed for payment processing: https://www.cbn.gov.ng/procurement/

These examples demonstrate that the document burden exists for some formal vendor processes. They do not establish how many small firms experience the problem often enough to pay for a separate tool.

## 3. Market constraints and customer profile

SMEDAN's 2026 Digital Transformation Blueprint says its research engaged more than 1,600 MSMEs and ecosystem actors across nine states and the FCT. It reports that 62% cite cost of devices/data/tools as a barrier, 59% have no internet at work, 13% use operational tools such as accounting/inventory/e-commerce, and 39% report low confidence in digital systems. Source: https://conference.smedan.gov.ng/blueprint

Implications:
- Keep pages and uploads lightweight for low-bandwidth connections. The 0.4.0 cloud foundation requires an internet connection for account access and data sync; offline editing is not included yet.
- Make it easy to resume work after a temporary connection drop without claiming offline access.
- Use plain-language onboarding and assisted setup.
- Make data ownership and privacy understandable.
- Avoid forcing customers to migrate their whole business onto a new system.

**Beachhead hypothesis:** established Nigerian SMEs and contractors that have already registered with more than one corporate, government, NGO or institutional buyer, or that are actively preparing for vendor prequalification. Candidate sectors include office supplies/printing, IT equipment/services, cleaning/facilities, catering, logistics, construction trades and maintenance.

Do not start with every informal micro-trader. The first cohort should already experience repeat vendor documentation requests.

## 4. Competitive landscape and positioning

The generic business-record idea is too crowded:

- Talia promotes sales, stock, debt, invoices, bookkeeping and a loan-ready report for Nigerian small businesses: https://talia.ng/
- Acreed positions around SME credibility evidence for funders and a continuous track record: https://acreedinsights.com/
- Enterprise/buyer-side portals already exist, including NDDC's e-procurement vendor profiles and repository (https://eprocurement.nddc.gov.ng/) and other vendor-management/verification products.

**Our narrower position:** the portable, vendor-side preparation wallet that helps one supplier maintain their own reusable documents and assemble the exact subset a specific recipient requests. We do not replace accounting tools, lenders, buyer procurement portals, KYB verification providers or tender platforms.

This is a hypothesis. A vendor-side, cross-buyer workflow must be validated with suppliers and procurement recipients before significant investment.

## 5. Product workflow

1. **Create vendor profile:** business/trading name, registration reference, offering, sector, location and contact.
2. **Add documents:** choose category, enter issuer and issue/expiry dates, and upload to the private workspace bucket.
3. **Watch renewals:** the app flags current, expiring-within-30-days, expired and unknown-expiry documents whenever opened.
4. **Record track record:** optionally add past projects, sales, deliveries or supplier activity and attach supporting records.
5. **Prepare Vendor Passport:** generate a printable profile and document index.
6. **Recipient checklist (built in 0.3.1):** create a checklist for a named buyer/opportunity; record the source and checked date; map each requested item to an existing document; flag missing, expiring or expired items; print a readiness report.
7. **Submission pack (next build):** export only selected documents plus a table-of-contents sheet, with an explicit user review step.
8. **Share securely (later):** encrypted, time-limited, revocable, read-only recipient access with access logs. Do not build this until secure storage/authentication exists.

## 6. Current build — cloud foundation 0.4.0

- Vendor profile with registration reference and goods/services supplied
- Local document vault with categories and issuer metadata
- Issue and expiry dates with current / expiring / expired statuses
- Printable Vendor Passport with document index and caveats
- Buyer-specific opportunity checklists with source/checked date, deadline, document mapping and readiness report
- Optional business activity / project record history
- CSV import/export with duplicate prompts, date validation and currency guard
- Metadata-only JSON export; secure file export and self-service restore remain future work
- Authenticated cloud workspace with RLS and private Storage policies

## 7. Next build priorities

**P0 — validation and safety:**
- User interviews and observation of real vendor onboarding workflows.
- Malware scanning/content disarm and independent review of storage and access controls.
- Real authenticated browser-origin tests, cross-account negative tests and multi-device recovery.
- Clear deletion, retention and privacy notices; secure export and restore.

**P1 — recipient-specific workflow:**
- Custom buyer/opportunity checklist.
- Reusable checklist templates that cite the source and last-checked date.
- Map a stored document to one or more requested items.
- Pack completeness report; separate "missing", "expired", "uploaded by user" and "issuer verified" states.
- Export selected originals plus an index/cover sheet.

**P2 — collaboration only after demand:**
- Accountant/procurement consultant multi-client workspaces.
- Secure client-approved sharing with access logs and revocation.
- Controlled reminders (email/WhatsApp) only with consent and lawful basis.
- Integrations only where recipients or vendors request them.

## 8. Free automation strategy

No AI or paid automation service is needed for the first value proposition.

Already implemented locally:
- Expiry-state calculation on app open/render.
- 30-day renewal warning.
- CSV import, date checks, duplicate warnings and currency mismatch guard.
- Monthly/overall totals from owner-entered records.
- One-click export and backup/restore.

Next free additions:
- Custom checklist completeness rules.
- Duplicate document/version detection by file hash (client-side).
- Document renewal calendar view.
- A downloadable renewal task list.

No email/SMS reminders, portal submissions, payments or document sharing happen automatically in the prototype. Do not transmit business files without explicit user permission.

## 9. Business and income flow

Do not monetise before validation. Test three possible offers manually:

1. **Free Vendor Wallet:** maintain a limited set of profile fields/documents locally.
2. **Vendor Pro (price hypothesis: ₦2,000–₦4,000/month):** custom buyer checklists, more packs, renewal calendar and secure backup/share once built.
3. **Tender Desk / Consultant (price hypothesis: ₦10,000–₦20,000/month):** multiple vendor profiles, client-by-client requirement tracking and reusable packs.

Alternative first revenue test: a one-time assisted vendor-document organisation session. Charge only after showing measurable time saved and after being clear that this is administrative preparation, not legal or tender-eligibility advice.

Potential later buyers/partners: procurement consultants, accountants/bookkeepers, trade associations, cooperatives and supplier-development programmes. Do not assume that a bank or government agency will purchase; interview them first.

Revenue path: supplier uses the free wallet → repeats a submission → pays for recipient-specific packs/renewal management → consultant/association manages multiple vendors → enterprise partner accepts the prepared index as an intake aid. Recipient acceptance must be earned and recorded, not assumed.

## 10. First 30 days — zero-spend validation

**Days 1–3: recruit**
- Make a list of 30 suppliers/contractors who have applied for at least one corporate/institutional vendor registration in the past 12 months.
- Use warm referrals, WhatsApp, professional contacts, trade groups and direct manual messages. No paid ads and no mass spam.

**Days 4–10: interview 15**
- Ask them to walk through the last actual vendor submission.
- Record exact documents requested, number of recipients, time spent finding/renewing files, missed deadlines/rejections, and current workaround.
- Do not ask them to send real sensitive documents during research.

**Days 11–20: supervised pilot**
- Invite 5 businesses to use synthetic/redacted documents on a private device.
- Help them add at least 5 document types and expiry dates.
- Generate the Vendor Passport and a mock recipient checklist.
- Measure time to prepare, missing items identified and usability.

**Days 21–30: recipient validation**
- Interview at least 3 procurement/admin recipients or tender consultants.
- Ask which fields and documents they actually review, what source formats they accept and whether an index/cover sheet is useful.
- Do not claim recipient acceptance until a recipient has reviewed it.

## 11. Go / no-go gates

Proceed to a secure cloud version only if, by the end of the first validation cycle:
- At least 8 of 15 interviewed vendors had to assemble similar documents for at least two different recipients in the prior year.
- At least 5 vendors complete a supervised sample wallet and passport.
- At least 3 say the workflow materially reduces preparation effort and agree to reuse it.
- At least 2 recipients/consultants confirm that a vendor-owned index/checklist is useful, while making clear they will still check original sources.
- At least 2 businesses commit to a paid test or one organisation agrees to sponsor a pilot.

If these fail, narrow the workflow (e.g. construction subcontractor prequalification packs) or stop. Do not add features to compensate for missing demand.

## 12. Risks and controls

- **Incumbent overlap:** Talia, Acreed, buyer procurement portals and vendor verification providers occupy adjacent territory. Stay with the vendor-owned cross-recipient preparation workflow.
- **Requirements change:** buyer requirements vary by tender and time. Show the source and review date for any checklist; tell users to follow each live notice.
- **False verification:** user upload does not authenticate a file. Use separate labels for user supplied, counterparty confirmed and issuer verified; do not imply one from another.
- **Privacy/security:** business documents can expose personal and commercially sensitive data. The 0.4.0 cloud foundation stores original documents in a private Supabase Storage bucket and applies authenticated workspace access policies. However, malware scanning, independent application security review, operational recovery, privacy/retention controls and secure self-service restore are not yet complete. Keep pilots limited to synthetic or redacted files until those gates are met.
- **Regulation:** the Nigeria Data Protection Act 2023 includes requirements on lawful processing, information to data subjects and security. Section 39 requires appropriate technical and organisational security measures that take sensitivity and harm into account. Get Nigerian privacy/legal advice before production data processing. Official Act: https://ndpc.gov.ng/wp-content/uploads/2024/03/Nigeria_Data_Protection_Act_2023.pdf
- **Zero budget:** keep the first pilot guided, redacted and tightly controlled. No paid API, ads, servers or automation hosting until validation.

## 13. Release definition

The 0.4.0 cloud foundation is suitable only for a supervised pilot with synthetic/redacted documents after preview-host authentication and redirect configuration are completed. It is **not** a public production release. Production launch still requires independent security review, malware-scanning strategy, recovery/deletion and retention controls, privacy review, real device QA, operational monitoring and evidence of repeat use.