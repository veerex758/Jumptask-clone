# Scheduling ProofPort background workers

The live database is the designated ProofPort project `cszkhqmdfvhvyxfqpcyv`. Status checked on 18 December 2026:

- `paystack-webhook` v9, `paystack-webhook-recovery` v4, `paystack-initialize` v9, `proofport-email-delivery` v4 and `proofport-manage-members` v7 are active.
- Vault contains `proofport_project_url` and `proofport_secret_api_key`; a safe preflight confirmed that the URL matches this project and the key has the required `sb_secret_` format. Secret values were not displayed.
- `pg_cron`, `pg_net`, the `extensions` schema and the email queue/send-gate RPCs are present.
- The expiry notification job remains active daily and Paystack recovery remains active every five minutes.
- `proofport-email-notification-delivery` is now scheduled every five minutes, but its cron command is gated by the Vault flag `proofport_email_delivery_enabled=true`. The flag is intentionally absent, so the scheduled job does not call the worker yet.
- A safe one-item health probe reached the deployed email worker and was rejected with HTTP 503: `Resend email delivery is not configured`. This means one or both of the Edge Function runtime secrets `RESEND_API_KEY` and `PROOFPORT_EMAIL_FROM` are not configured.
- The ProofPort Vercel project currently has only `jumptask-clone.vercel.app`; no custom sender domain is attached. That Vercel hostname cannot be verified as a Resend sending domain.
- The live email delivery queue and preference table are empty. The rollback-only email database regression passed and left no synthetic users, preferences, memberships or delivery rows behind.

**Do not set the Vault enable flag to true until the Resend domain is verified, the worker secrets are set, the Auth SMTP settings are saved, and a zero-queue health probe returns HTTP 200.**

## Configure secrets securely

In the Supabase Dashboard for project `cszkhqmdfvhvyxfqpcyv`:

1. Verify the project URL is exactly `https://cszkhqmdfvhvyxfqpcyv.supabase.co`.
2. In Vault, add a secret named `proofport_project_url` containing that exact project URL.
3. Add a secret named `proofport_secret_api_key` containing the project's **new Supabase Secret API key** (`sb_secret_...`). Do not use a publishable/anon key or a legacy service-role JWT. Never put this key in Git, browser/Vercel public variables, or chat.
4. In Edge Function Secrets, configure `PAYSTACK_SECRET_KEY` and `PAYSTACK_WEBHOOK_SECRET` with approved Paystack test credentials before testing payment recovery. Keep `PAYSTACK_MODE=test` for test checkout.
5. Configure `RESEND_API_KEY` and `PROOFPORT_EMAIL_FROM` only after the sender domain is verified in Resend.

The email worker sends only notification title/message text and never includes document bytes, attachment content or private signed URLs. The queue is only created for members who explicitly enabled email notifications.

## Configure Supabase Auth email delivery

The client already implements email-confirmed sign-up, password recovery, password update after the `PASSWORD_RECOVERY` event, and owner/admin team invitations through `inviteUserByEmail`. Real delivery still depends on production SMTP and the correct Auth redirect allowlist.

1. Add a domain you control to Resend and publish the exact DNS records Resend provides (domain verification, DKIM and SPF; publish a DMARC policy for the domain as well). Do not invent or reuse DNS values from another domain.
2. After Resend verifies that domain, create a restricted Resend API key. In Supabase **Edge Function Secrets**, set `RESEND_API_KEY` and `PROOFPORT_EMAIL_FROM` to the key and a sender address on that verified domain (for example, `ProofPort <no-reply@mail.your-domain>`). Do not put either value in Git, client-side variables or chat.
3. In Supabase **Authentication → SMTP Settings**, enable custom SMTP with Host `smtp.resend.com`, Port `465`, Username `resend`, Password equal to the Resend API key, and the same verified From address and sender name `ProofPort`.
4. Keep email confirmations enabled (`mailer_autoconfirm=false`) and secure email change enabled. Set the Auth Site URL to the active app origin and add that origin to the Redirect URLs allowlist. The current Vercel origin is `https://jumptask-clone.vercel.app`; update it when a custom application domain is attached.
5. Set Edge Function secret `PROOFPORT_INVITE_REDIRECT_URL` to the allowed app origin so invitations return users to ProofPort.
6. Test a new signup to an inbox you control, click its confirmation link, request a password reset, set a new password, and sign in again. Then invite a separate test inbox from a workspace owner account and accept the invite. Verify that the invited account only receives access to that workspace.

Supabase's built-in email service is for testing and restricts delivery to team-authorized addresses; use custom SMTP for production. Resend's documented Supabase SMTP endpoint is `smtp.resend.com` on port `465`. References: [Supabase custom SMTP](https://supabase.com/docs/guides/auth/auth-smtp), [Supabase redirect URLs](https://supabase.com/docs/guides/auth/redirect-urls), [Resend SMTP](https://resend.com/features/smtp-service).

## Configure and enable Resend notification delivery

The existing worker uses the Resend API (separate from Auth SMTP), claims a durable queue, rechecks the user's email opt-in at the final send boundary, uses a stable idempotency key, retries transient failures with bounded backoff and suppresses opted-out deliveries. `email_enabled` defaults to false.

After setting `RESEND_API_KEY` and `PROOFPORT_EMAIL_FROM`, make the same safe zero-queue probe to `proofport-email-delivery`. The expected result is HTTP 200 with `claimed:0`. Only then create the Vault secret `proofport_email_delivery_enabled` with value `true`; the five-minute cron job will begin invoking the worker. To pause notification email delivery, change or remove that Vault flag. This does not disable Supabase Auth confirmation, password recovery or invitation emails.

## Confirm the deployed functions

The current designated project already reports these functions as active:

- `paystack-webhook` (v6; verifies Paystack's raw-body HMAC signature)
- `paystack-webhook-recovery` (v1; authenticates internal calls with the Supabase Secret API key)
- `proofport-email-delivery` (v1; authenticates internal calls with the Supabase Secret API key)

If any of their source files change, redeploy the corresponding function to the same ProofPort project and compare the deployed version before scheduling.

`paystack-webhook` intentionally has `verify_jwt=false` because Paystack cannot send a Supabase credential; the handler authenticates each event using the Paystack HMAC signature over the raw request body. The two internal workers also use `verify_jwt=false` at the platform layer but validate the Supabase Secret API key in the `apikey` header through `withSupabase({ auth: "secret" })`. Never remove either authentication check.

## Schedule workers

The email-only scheduler has already been run on ProofPort. It creates `proofport-email-notification-delivery` every five minutes, validates the project URL, Secret API key format, and email queue RPCs, and does not modify the Paystack or expiry jobs. Its command checks the Vault flag on every run and makes no HTTP request while the flag is absent or false.

The combined `schedule_proofport_workers.sql` script remains available for a full operator-managed reschedule. **Do not run that combined script just to enable email**, because it also changes Paystack recovery to every minute (the current Paystack recovery job is every five minutes). The email-only script is `schedule_proofport_email_delivery.sql`.

Both scripts use Vault-backed credentials, not hard-coded secrets. pg_net temporarily stores request headers in its internal queue until the HTTP request is sent, so keep direct database access restricted. Supabase documents this pg_cron + pg_net + Vault pattern: [Supabase Edge Function scheduling](https://supabase.com/docs/guides/functions/schedule-functions).

## Verify and monitor

- Inspect `cron.job` and `cron.job_run_details` for the three ProofPort jobs.
- Verify Edge Function logs for successful HTTP calls and expected bounded queue counts.
- Confirm one synthetic email is accepted by Resend, then replay the same delivery ID and confirm Resend idempotency prevents a duplicate message during its idempotency window.
- Test failed provider calls, expired leases, retry exhaustion and operator replay.
- Confirm Paystack events remain pending until independently verified and finalized.
- Remove/disable only the two worker jobs if their configuration is compromised, and rotate the Supabase Secret API key.
