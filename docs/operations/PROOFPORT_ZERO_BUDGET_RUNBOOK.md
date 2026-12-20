# ProofPort zero-budget operations runbook

This runbook is for development and controlled testing while ProofPort has no paid hosting budget.

## Non-negotiable safety rules

- Keep DigitalOcean and every other paid VPS on hold. Do not create or resize infrastructure without explicit approval.
- Keep payment checkout in sandbox/test mode. Never enable live payment acceptance as part of a test.
- Do not invite real businesses to upload sensitive documents while direct uploads to the clean bucket remain possible.
- Do not apply the quarantine/security migration to the shared Supabase project until the scanner URL and token are configured, the scanner is reachable over HTTPS, and the migration has passed isolated CI.
- Preview and Production share the same Supabase project. Treat every live schema change as a production change.

## Malware scanner: free verification path

GitHub Actions runs the pinned ClamAV image in an isolated CI runner. The workflow:
1. Starts ClamAV and waits for its daemon health check.
2. Starts the ProofPort scanner adapter using a CI-only token.
3. Sends a harmless clean-file fixture and requires status=clean.
4. Sends the synthetic EICAR test string from memory and requires status=infected.
5. Stops the scanner process and removes the container.

This verifies the adapter against a real ClamAV engine, but it does not verify the live Supabase quarantine-to-clean upload flow. That remains blocked until a private HTTPS scanner endpoint is available.

## Manual database backup

Supabase Free projects should be exported regularly with the Supabase CLI and kept off-site. This repository includes a helper at scripts/proofport/backup-live-database.sh.

Use a local workstation with the Supabase CLI, PostgreSQL connection details from the Supabase dashboard's Connect panel, and a second encrypted storage location.

1. From the Supabase dashboard, copy the project's Session Pooler connection string and database password. Do not paste the URL into chat, source code, shell history, a GitHub issue, or a commit.
2. In your local terminal, read the connection URL silently so it is not echoed or saved as a command argument in your shell history:

    read -rsp "Supabase database URL: " SUPABASE_DB_URL
    export SUPABASE_DB_URL
    printf '\n'
    bash scripts/proofport/backup-live-database.sh
    unset SUPABASE_DB_URL

3. The script creates restricted local files for roles, schema, and data, plus a SHA-256 manifest and file-size list. It does not upload or commit them.
4. Copy the backup directory to a second encrypted device or encrypted storage location that is not the same machine. Keep access restricted and follow a written retention/deletion schedule.

Important limits:
- The Supabase CLI logical dump excludes managed schemas including auth and storage. The default schema dump also excludes data and custom roles, which is why the script exports roles, schema, and data separately.
- Database dumps do not include Storage object bytes. Those objects need a separate authenticated export/copy and integrity check.
- The exports do not recreate Auth users, Edge Function deployments, project settings or secrets. Never put secret values into the backup folder or GitHub.
- This procedure is not a complete disaster-recovery backup until Auth recovery, Storage object export, project settings/secrets recreation, and a successful isolated full restore have been documented and tested.

## Restore drill (isolated environment only)

Do not test a restore against the shared live ProofPort/Commerce project.

1. Start an isolated local Supabase stack or a separately approved disposable test target.
2. Restore roles, schema, and data in the supported order for the installed CLI/Postgres version. Review the generated SQL first; never restore unknown role grants blindly.
3. Recreate required Auth test identities separately; the logical database dump does not contain the Auth schema.
4. Restore a separate test copy of Storage objects and verify object count, paths, and SHA-256 checksums. Do not use live customer documents.
5. Recreate function configuration and secrets from the approved secret manager without printing values.
6. Run database regression tests and application smoke tests against the isolated target.
7. Record duration, missing items, and whether the application can read a known synthetic document.

A backup is not proven until restoration succeeds. The CI synthetic restore check is a format/integrity smoke test only; it does not prove a full Supabase project restore.

## Paystack sandbox acceptance procedure

Do not switch real billing on for this test. The function code requires the checkout feature gate and checks that PAYSTACK_MODE=test is paired with a test secret key. Keep the gate disabled until the sandbox checklist is completed.

1. Confirm the Paystack dashboard is in Test Mode and the server-side key is a test key (sk_test_). Never expose the key in browser code, a commit, logs or chat.
2. Use Paystack's published Test Mode details only. For a successful card scenario, use 4084 0840 8408 4081 with CVV 408 and any future expiry date. For a declined scenario, use 4084 0800 0000 5408 with CVV 001 and any future expiry date. These are sandbox test details; Paystack states no real money moves in Test Mode: https://paystack.com/docs/v2/developer-tools/integration/test-payments/
3. Verify each final transaction using the server-side Verify Transaction endpoint. Inspect data.status, not merely the top-level API response status. Only data.status=success may activate a plan. Other outcomes include abandoned, failed, ongoing and pending: https://paystack.com/docs/payments/verify-payments/
4. Confirm the successful test has the exact stored reference, amount in minor units, NGN currency and customer email. Confirm exactly one payment attempt and one subscription activation after duplicate webhook delivery.
5. Confirm the declined attempt does not activate a subscription. For an abandoned or pending transaction, verify its reference with the Verify Transaction endpoint; do not assume the absence of a webhook means success or failure. Paystack documents webhooks as the preferred automated path, but the Verify endpoint is used for callback/manual reconciliation.
6. Confirm the webhook uses the raw request body, current Paystack-Signature timestamp and v1 HMAC-SHA512 signature, with the five-minute replay window. Invalid, expired or modified signatures must be rejected. Paystack's current signature specification: https://paystack.com/docs/payments/webhooks/
7. Confirm retries and duplicate webhook delivery cannot apply a payment or extend a subscription twice.

The repository's synthetic SQL regressions and Deno tests cover the finalizer, amount/currency/customer matching, duplicate handling, retry/dead-letter states and signature verification. They do not replace a real Paystack Test Mode success/decline cycle through the deployed application.

## Scheduled jobs and recovery checks

Current live observations (20 December 2026):
- Paystack webhook recovery cron is scheduled every five minutes. Recent HTTP responses were 200 with zero receipts claimed or processed.
- The expiry notification worker is scheduled daily.
- The email delivery job is scheduled every five minutes but remains gated; do not enable it without a verified sender domain and explicit launch approval.
- There is one pending Team payment attempt for NGN 14,900, created on 18 December 2026. The live database shows no matching Paystack webhook receipt for that attempt. Verify its exact reference and transaction status in the Paystack dashboard before changing its status. Do not infer success from a cron run or mark the attempt succeeded manually.

For every scheduled worker, record:
- last successful execution time;
- response/status and rows/events processed;
- failures and retries;
- queue age / oldest pending item;
- the named person responsible for investigating failures.

A cron scheduler reporting success proves only that the scheduled SQL/HTTP call ran. Inspect the returned HTTP response and worker result before treating the business job as successful.

## Free monitoring and incident response

Until a paid observability service is approved:
- Use Supabase function logs, database logs, cron run history, and GitHub Actions results.
- Check the recovery worker and expiry worker at least daily during testing.
- Check storage usage, database size, function errors, and auth failures weekly.
- Record incidents in a private issue or operations log with UTC time, impact, affected workspace IDs (never customer document contents), mitigation, and follow-up.
- Rotate compromised secrets immediately and review access logs. Never paste secrets into incident notes.

## Current release gates

Do not mark ProofPort production-ready until all are true:
- A private scanner host is reachable over HTTPS, and both clean/EICAR tests pass against the deployed service.
- The quarantine migration is reviewed, passes isolated migration/security regressions, and is applied only during an explicitly approved change window.
- The live upload route uses quarantine and cannot directly write to the clean bucket.
- A genuine two-account workspace-isolation test and document access test pass.
- Paystack sandbox success, decline, abandoned/failed, signature rejection, duplicate webhook, and recovery/reconciliation cases pass. The pending payment is reconciled.
- A full database + Storage + Auth/config backup is restored successfully in isolation.
- Monitoring, incident contacts, and business validation are documented.
