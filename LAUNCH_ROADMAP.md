# ProofPort — 1 January 2027 launch roadmap

## Product

A vendor-owned supplier document wallet for Nigerian SMEs and contractors that repeatedly prepare onboarding and procurement documentation.

## Existing prototype baseline (0.3.1)

The recovered prototype includes a supplier profile, local document vault, issue/expiry tracking, printable Vendor Passport, buyer-specific checklists, requirement-to-document mapping, readiness reports, CSV import/export, JSON backup/restore and a responsive PWA shell.

This is a local-browser prototype. It has no authentication, cloud sync, encrypted document storage, tenant isolation or multi-device recovery. It must only be demonstrated with synthetic or redacted data.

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
- Implement authentication and strict tenant/workspace isolation.
- Store files in private object storage with server-side authorization.
- Encrypt documents in transit and at rest; review key management and access paths.
- Add deletion, retention, export and account recovery procedures.
- Add audit events for sensitive document actions.
- Validate upload type, size and content; scan files before making them available.
- Add backup/restore drills and real browser-origin persistence tests.
- Independently review the security model before real sensitive documents are accepted.

### Phase 4 — Customer-ready workflow
- Guided supplier onboarding.
- Reusable document categories and checklist templates with source and last-checked dates.
- Clear distinction between user-uploaded, expired, missing and independently verified states.
- User-reviewed submission pack export with a contents sheet.
- Consent-based expiry reminders only after delivery and opt-out behavior are tested.
- Support and incident-response process.

### Phase 5 — Controlled launch
- Start with a small cohort and explicit pilot terms.
- Monitor errors, failed uploads, recovery outcomes and support requests.
- Expand only after the first cohort completes the core workflow successfully.
- Announce paid plans only after willingness-to-pay validation and production controls are in place.

## Release gates

A public launch involving real business documents is blocked until all are true:

- [ ] Authentication and authorization are implemented and tested.
- [ ] Tenant isolation is tested against cross-account access.
- [ ] Document storage is private, encrypted and access-controlled.
- [ ] Upload validation and malware-scanning strategy are in place.
- [ ] Deletion, retention, export and recovery behavior are documented and tested.
- [ ] Privacy notice and user-facing data handling explanations are published.
- [ ] Real-origin end-to-end tests pass on desktop and mobile.
- [ ] Backup restoration is demonstrated.
- [ ] Monitoring and support/incident response are operational.
- [ ] Pilot feedback confirms the workflow solves a recurring supplier problem.

## Launch promotion

**Founding Supplier Programme** — invite a limited first cohort to guided early access, with a direct feedback channel and early-adopter benefits. Do not promise security, verification, buyer acceptance or features that are not shipped. Any promotional offer and eligibility terms must be published clearly before launch.

## Working rule

Ship small, test each change, use preview before production, and report exact commits and test evidence. Never label a mock, local-only or simulated test as a production integration or end-to-end verification.
