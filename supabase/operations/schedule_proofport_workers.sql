-- Optional operator-run setup for ProofPort background Edge Function workers.
-- Prerequisites: deployed worker functions, approved provider credentials, and
-- Vault secrets named proofport_project_url and proofport_secret_api_key.
-- This script is locked to the designated ProofPort Supabase project.
-- Does not change the existing expiry-notification job.

do $setup$
declare
  v_project_url text;
  v_secret_key text;
  v_job record;
begin
  if not exists(select 1 from pg_extension where extname='pg_cron') then
    raise exception 'pg_cron must be enabled before scheduling ProofPort workers';
  end if;

  -- Validate every credential and database prerequisite before installing
  -- pg_net or changing any cron jobs. A failed preflight has no side effects.
  select decrypted_secret into v_project_url
  from vault.decrypted_secrets where name='proofport_project_url';

  select decrypted_secret into v_secret_key
  from vault.decrypted_secrets where name='proofport_secret_api_key';

  if v_project_url is distinct from 'https://cszkhqmdfvhvyxfqpcyv.supabase.co'
     or left(coalesce(v_secret_key,''),10) <> 'sb_secret_'
     or length(coalesce(v_secret_key,'')) < 20 then
    raise exception 'Add the exact ProofPort project URL and its Supabase Secret API key to Vault before scheduling workers';
  end if;

  if to_regprocedure('public.proofport_claim_paystack_webhook_events(text,integer,integer,boolean)') is null
     or to_regprocedure('public.proofport_claim_notification_email_deliveries(integer,integer)') is null then
    raise exception 'The ProofPort worker queue migrations must be applied before scheduling';
  end if;

  if not exists(select 1 from pg_available_extensions where name='pg_net') then
    raise exception 'pg_net is not available on this Supabase database';
  end if;

  if to_regnamespace('extensions') is null then
    raise exception 'The extensions schema is required before enabling pg_net';
  end if;

  -- Install the network extension only after all preflight checks pass.
  execute 'create extension if not exists pg_net with schema extensions';

  for v_job in
    select jobid from cron.job
    where jobname in ('proofport-paystack-webhook-recovery','proofport-email-notification-delivery')
  loop
    perform cron.unschedule(v_job.jobid);
  end loop;

  perform cron.schedule(
    'proofport-paystack-webhook-recovery',
    '* * * * *',
    $paystack$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name='proofport_project_url')
          || '/functions/v1/paystack-webhook-recovery',
        headers := jsonb_build_object(
          'Content-Type','application/json',
          'apikey',(select decrypted_secret from vault.decrypted_secrets where name='proofport_secret_api_key')
        ),
        body := '{"limit":25}'::jsonb
      ) as request_id;
    $paystack$
  );

  perform cron.schedule(
    'proofport-email-notification-delivery',
    '*/5 * * * *',
    $email$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name='proofport_project_url')
          || '/functions/v1/proofport-email-delivery',
        headers := jsonb_build_object(
          'Content-Type','application/json',
          'apikey',(select decrypted_secret from vault.decrypted_secrets where name='proofport_secret_api_key')
        ),
        body := '{"limit":25}'::jsonb
      ) as request_id;
    $email$
  );
end;
$setup$;

select jobname,schedule,active
from cron.job
where jobname in ('proofport-expiry-notification-worker',
                  'proofport-paystack-webhook-recovery',
                  'proofport-email-notification-delivery')
order by jobname;
