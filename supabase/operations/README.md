# Scheduling ProofPort background workers

This procedure is intentionally **not run yet**. The current database has no ProofPort Vault secrets and no `pg_net` extension, and the two new Edge Functions are source-only until provider credentials are configured.

## Configure secrets securely

In the Supabase Dashboard for project `cszkhqmdfvhvyxfqpcyv`:

1. Verify the intended project URL is `https://cszkhqmdfvhvyxfqpcyv.supabase.co`.
2. In Vault, add a secret named `proofport_project_url` containing that project URL.
3. Add a secret named `proofport_service_role_key` containing the project's server-side Secret API key. Never use a publishable/anon key. Do not put the key in Git, browser/Vercel public variables, or chat.
4. In Edge Function Secrets, configure `PAYSTACK_SECRET_KEY` for the Paystack recovery worker after Paystack test credentials have been approved.
5. Configure `RESEND_API_KEY` and `PROOFPORT_EMAIL_FROM` after the sender domain is verified in Resend.

The email worker sends only notification title/message text and never includes document bytes, attachment content or private signed URLs. The queue is only created for members who explicitly enabled email notifications.

## Deploy the functions before scheduling

Deploy these source entrypoints to the same ProofPort Supabase project after their secrets are in place:

- `paystack-webhook` (updated claim-before-verify handler)
- `paystack-webhook-recovery`
- `proofport-email-delivery`

The first two are payment-critical. Test them with Paystack test mode before any live activation. The email worker must be checked with a verified Resend sender and a synthetic account before enabling customer email.

All three use `verify_jwt = false` where applicable only because each request validates the Supabase server Secret API key in an `apikey` header itself using a constant-time comparison. Never remove this check.

## Schedule workers

After migrations, functions and secrets are confirmed, review then run `schedule_proofport_workers.sql` in the Supabase SQL Editor. It checks Vault prerequisites and required queue RPCs, enables `pg_net`, and (re)creates only these two jobs:

- Paystack webhook recovery: every minute, max 25 events per batch.
- Resend notification delivery: every 5 minutes, max 25 messages per batch.

It leaves the existing `proofport-expiry-notification-worker` schedule intact. The schedule script does not contain secret values; the requests read them from Vault. Supabase documents this pg_cron + pg_net + Vault pattern for Edge Function invocation. Note that pg_net temporarily stores request headers in its internal queue until the HTTP request is sent, so keep direct database access restricted. [Supabase Edge Function scheduling](https://supabase.com/docs/guides/functions/schedule-functions).

## Verify and monitor

- Inspect `cron.job` and `cron.job_run_details` for the three ProofPort jobs.
- Verify Edge Function logs for successful HTTP calls and expected bounded queue counts.
- Confirm one synthetic email is accepted by Resend, then replay the same delivery ID and confirm Resend idempotency prevents a duplicate message during its idempotency window.
- Test failed provider calls, expired leases, retry exhaustion and operator replay.
- Confirm Paystack events remain pending until independently verified and finalized.
- Remove/disable the scheduler jobs if configuration is compromised, and rotate the server Secret API key.
