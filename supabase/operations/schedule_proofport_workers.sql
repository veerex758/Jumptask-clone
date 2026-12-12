-- Optional operator-run setup for ProofPort background Edge Function workers.
-- Prerequisites: deploy the two worker functions, configure their provider secrets,
-- and add Vault secrets named proofport_project_url and proofport_service_role_key.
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

  execute 'create extension if not exists pg_net with schema extensions';

  select decrypted_secret into v_project_url
  from vault.decrypted_secrets where name='proofport_project_url';
  select decrypted_secret into v_secret_key
  from vault.decrypted_secrets where name='proofport_service_role_key';

  if coalesce(v_project_url,'') !~ '^https://[a-z0-9-]+\.supabase\.co$'
     or length(coalesce(v_secret_key,'')) < 20 then
    raise exception 'Add valid ProofPort project URL and Supabase secret key to Vault before scheduling workers';
  end if;

  if to_regprocedure('public.proofport_claim_paystack_webhook_events(text,integer,integer,boolean)') is null
     or to_regprocedure('public.proofport_claim_notification_email_deliveries(integer,integer)') is null then
    raise exception 'The ProofPort worker queue migrations must be applied before scheduling';
  end if;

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
          'apikey',(select decrypted_secret from vault.decrypted_secrets where name='proofport_service_role_key')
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
          'apikey',(select decrypted_secret from vault.decrypted_secrets where name='proofport_service_role_key')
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
