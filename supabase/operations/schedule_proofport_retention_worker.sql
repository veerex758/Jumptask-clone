-- Operator-run daily retention worker schedule.
-- Prerequisites: deploy proofport-retention-worker; Vault must contain the
-- designated ProofPort URL and Secret API key. No customer records are deleted
-- merely by installing this schedule; per-workspace retention defaults are NULL.
do $setup$
declare
  v_project_url text;
  v_secret_key text;
  v_job record;
begin
  if not exists(select 1 from pg_extension where extname='pg_cron') then
    raise exception 'pg_cron must be enabled before scheduling ProofPort retention';
  end if;
  if not exists(select 1 from pg_extension where extname='pg_net') then
    raise exception 'pg_net must be enabled before scheduling ProofPort retention';
  end if;
  select decrypted_secret into v_project_url
  from vault.decrypted_secrets where name='proofport_project_url';
  select decrypted_secret into v_secret_key
  from vault.decrypted_secrets where name='proofport_secret_api_key';
  if v_project_url is distinct from 'https://cszkhqmdfvhvyxfqpcyv.supabase.co'
     or left(coalesce(v_secret_key,''),10) <> 'sb_secret_'
     or length(coalesce(v_secret_key,'')) < 20 then
    raise exception 'Add the designated ProofPort URL and Secret API key to Vault before scheduling retention';
  end if;
  if to_regclass('public.proofport_retention_policies') is null
     or to_regclass('public.proofport_retention_runs') is null then
    raise exception 'Apply the ProofPort security and privacy migration before scheduling retention';
  end if;
  for v_job in select jobid from cron.job where jobname='proofport-retention-worker'
  loop
    perform cron.unschedule(v_job.jobid);
  end loop;
  perform cron.schedule(
    'proofport-retention-worker',
    '40 2 * * *',
    $job$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name='proofport_project_url')
          || '/functions/v1/proofport-retention-worker',
        headers := jsonb_build_object(
          'Content-Type','application/json',
          'apikey',(select decrypted_secret from vault.decrypted_secrets where name='proofport_secret_api_key')
        ),
        body := '{}'::jsonb
      ) as request_id;
    $job$
  );
end;
$setup$;

select jobname,schedule,active
from cron.job
where jobname='proofport-retention-worker';
