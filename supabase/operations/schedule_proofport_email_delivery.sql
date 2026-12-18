-- Email-only scheduler for ProofPort.
-- Does not alter the existing Paystack or document-expiry schedules.
-- Provider secrets must be configured in Supabase Edge Function Secrets first.
-- The scheduled job remains dormant until the operator creates the Vault flag:
--   proofport_email_delivery_enabled = true
-- Keep the flag absent/false until a zero-queue health probe returns HTTP 200.

do $setup$
declare
  v_project_url text;
  v_secret_key text;
  v_job record;
begin
  if not exists(select 1 from pg_extension where extname='pg_cron') then
    raise exception 'pg_cron must be enabled before scheduling ProofPort email delivery';
  end if;

  select decrypted_secret into v_project_url
  from vault.decrypted_secrets
  where name='proofport_project_url';

  select decrypted_secret into v_secret_key
  from vault.decrypted_secrets
  where name='proofport_secret_api_key';

  if v_project_url is distinct from 'https://cszkhqmdfvhvyxfqpcyv.supabase.co'
     or left(coalesce(v_secret_key,''),10) <> 'sb_secret_'
     or length(coalesce(v_secret_key,'')) < 20 then
    raise exception 'The exact ProofPort project URL and Supabase Secret API key must be present in Vault';
  end if;

  if to_regprocedure('public.proofport_claim_notification_email_deliveries(integer,integer)') is null
     or to_regprocedure('public.proofport_begin_notification_email_attempt(uuid)') is null then
    raise exception 'ProofPort notification email queue migrations must be applied before scheduling';
  end if;

  if not exists(select 1 from pg_available_extensions where name='pg_net') then
    raise exception 'pg_net is not available on this Supabase database';
  end if;

  if to_regnamespace('extensions') is null then
    raise exception 'The extensions schema is required before enabling pg_net';
  end if;

  execute 'create extension if not exists pg_net with schema extensions';

  -- Replace only this email job. Paystack recovery and expiry jobs are untouched.
  for v_job in
    select jobid
    from cron.job
    where jobname='proofport-email-notification-delivery'
  loop
    perform cron.unschedule(v_job.jobid);
  end loop;

  perform cron.schedule(
    'proofport-email-notification-delivery',
    '*/5 * * * *',
    $email$
      select case
        when exists (
          select 1
          from vault.decrypted_secrets
          where name='proofport_email_delivery_enabled'
            and decrypted_secret='true'
        )
        then net.http_post(
          url := (select decrypted_secret from vault.decrypted_secrets where name='proofport_project_url')
            || '/functions/v1/proofport-email-delivery',
          headers := jsonb_build_object(
            'Content-Type','application/json',
            'apikey',(select decrypted_secret from vault.decrypted_secrets where name='proofport_secret_api_key')
          ),
          body := '{"limit":25}'::jsonb
        )
        else null
      end as request_id;
    $email$
  );
end;
$setup$;

select jobname,schedule,active
from cron.job
where jobname='proofport-email-notification-delivery';
