# Scheduling ProofPort background workers

This procedure is intentionally **not run yet**. The live database is the designated ProofPort project `cszkhqmdfvhvyxfqpcyv`. As checked on 13 December 2026, the Paystack webhook v6, Paystack recovery worker v1 and email-delivery worker v1 are deployed and active; their deployed entrypoint source matches this feature branch. The existing expiry-notification cron job is the only active ProofPort schedule. The database has no ProofPort Vault secrets, and `pg_net` is available but not installed. Therefore webhook recovery and opt-in email delivery are not scheduled.

## Configure secrets securely

In the Supabase Dashboard for project `cszkhqmdfvhvyxfqpcyv`:

1. Verify the project URL is exactly `https://cszkhqmdfvhvyxfqpcyv.supabase.co`.
2. In Vault, add a secret named `proofport_project_url` containing that exact project URL.
3. Add a secret named `proofport_secret_api_key` containing the project's **new Supabase Secret API key** (`sb_secret_...`). Do not use a publishable/anon key or a legacy service-role JWT. Never put this key in Git, browser/Vercel public variables, or chat.
4. In Edge Function Secrets, configure `PAYSTACK_SECRET_KEY` and `PAYSTACK_WEBHOOK_SECRET` with approved Paystack test credentials before testing payment recovery. Keep `PAYSTACK_MODE=test` for test checkout.
5. Configure `RESEND_API_KEY` and `PROOFPORT_EMAIL_FROM` only after the sender domain is verified in Resend.

The email worker sends only notification title/message text and never includes document bytes, attachment content or private signed URLs. The queue is only created for members who explicitly enabled email notifications.

## Confirm the deployed functions

The current designated project already reports these functions as active:

- `paystack-webhook` (v6; verifies Paystack's raw-body HMAC signature)
- `paystack-webhook-recovery` (v1; authenticates internal calls with the Supabase Secret API key)
- `proofport-email-delivery` (v1; authenticates internal calls with the Supabase Secret API key)

If any of their source files change, redeploy the corresponding function to the same ProofPort project and compare the deployed version before scheduling.

`paystack-webhook` intentionally has `verify_jwt=false` because Paystack cannot send a Supabase credential; the handler authenticates each event using the Paystack HMAC signature over the raw request body. The two internal workers also use `verify_jwt=false` at the platform layer but validate the Supabase Secret API key in the `apikey` header through `withSupabase({ auth: "secret" })`. Never remove either authentication check.

## Schedule workers

After the provider secrets, Vault secrets and deployed function versions are confirmed, review then run `schedule_proofport_workers.sql` in the Supabase SQL Editor. It first validates the exact ProofPort URL, the `sb_secret_...` key prefix, the two queue RPCs, `pg_cron`, `pg_net` availability and the `extensions` schema. Only after those checks pass does it install `pg_net` and (re)create these two jobs:

- Paystack webhook recovery: every minute, max 25 events per batch.
- Resend notification delivery: every 5 minutes, max 25 messages per batch.

A failed preflight does not install an extension or change cron jobs. The script unschedules only its two named jobs and leaves `proofport-expiry-notification-worker` intact. It never changes any Commerce or Aivanta object. The script does not contain secret values; the requests read them from Vault. Supabase documents this pg_cron + pg_net + Vault pattern for Edge Function invocation. Note that pg_net temporarily stores request headers in its internal queue until the HTTP request is sent, so keep direct database access restricted. [Supabase Edge Function scheduling](https://supabase.com/docs/guides/functions/schedule-functions).

## Verify and monitor

- Inspect `cron.job` and `cron.job_run_details` for the three ProofPort jobs.
- Verify Edge Function logs for successful HTTP calls and expected bounded queue counts.
- Confirm one synthetic email is accepted by Resend, then replay the same delivery ID and confirm Resend idempotency prevents a duplicate message during its idempotency window.
- Test failed provider calls, expired leases, retry exhaustion and operator replay.
- Confirm Paystack events remain pending until independently verified and finalized.
- Remove/disable only the two worker jobs if their configuration is compromised, and rotate the Supabase Secret API key.
