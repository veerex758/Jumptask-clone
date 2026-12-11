-- ProofPort lifecycle: document version history, issued/revocable passports,
-- and a durable, retryable in-app expiry notification queue.
-- This migration touches ProofPort tables only.

create schema if not exists proofport_private;
revoke all on schema proofport_private from public, anon, authenticated;

alter table public.documents
  add column if not exists version_number integer not null default 1
  check (version_number >= 1);

create table if not exists public.proofport_document_versions (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null,
  document_id text not null,
  version_number integer not null check (version_number >= 1),
  storage_path text not null unique,
  size_bytes bigint not null check (size_bytes >= 0 and size_bytes <= 10485760),
  mime_type text not null,
  uploaded_by uuid references auth.users(id) on delete set null,
  change_note text not null default '',
  created_at timestamptz not null default now(),
  constraint proofport_document_versions_document_fk
    foreign key (document_id, workspace_id)
    references public.documents(id, workspace_id) on delete cascade,
  constraint proofport_document_versions_unique
    unique (document_id, workspace_id, version_number)
);
create index if not exists proofport_document_versions_workspace_doc_idx
  on public.proofport_document_versions(workspace_id, document_id, version_number desc);

insert into public.proofport_document_versions(
  workspace_id, document_id, version_number, storage_path, size_bytes, mime_type, uploaded_by, change_note
)
select d.workspace_id, d.id, greatest(d.version_number, 1), d.storage_path,
       d.size_bytes, d.mime_type, null, 'Initial version recorded during ProofPort versioning rollout'
from public.documents d
on conflict (document_id, workspace_id, version_number) do nothing;

create or replace function proofport_private.bump_document_version()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.version_number := 1;
  elsif new.storage_path is distinct from old.storage_path then
    new.version_number := old.version_number + 1;
  end if;
  return new;
end;
$$;

create or replace function proofport_private.record_document_version()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' or new.storage_path is distinct from old.storage_path then
    insert into public.proofport_document_versions(
      workspace_id, document_id, version_number, storage_path, size_bytes,
      mime_type, uploaded_by, change_note
    )
    values (
      new.workspace_id, new.id, new.version_number, new.storage_path,
      new.size_bytes, new.mime_type, auth.uid(), 'Saved document version'
    )
    on conflict (document_id, workspace_id, version_number) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists proofport_documents_bump_version on public.documents;
create trigger proofport_documents_bump_version
before insert or update of storage_path on public.documents
for each row execute function proofport_private.bump_document_version();

drop trigger if exists proofport_documents_record_version on public.documents;
create trigger proofport_documents_record_version
after insert or update of storage_path on public.documents
for each row execute function proofport_private.record_document_version();

alter table public.proofport_document_versions enable row level security;
drop policy if exists proofport_document_versions_read_member on public.proofport_document_versions;
create policy proofport_document_versions_read_member
on public.proofport_document_versions for select to authenticated
using (
  exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_document_versions.workspace_id
      and wm.user_id = (select auth.uid())
  )
);
revoke all on public.proofport_document_versions from public, anon, authenticated;
grant select on public.proofport_document_versions to authenticated;
grant all on public.proofport_document_versions to service_role;

create table if not exists public.proofport_vendor_passports (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  passport_number text not null unique default (
    'PP-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))
  ),
  created_by uuid not null references auth.users(id) on delete restrict,
  snapshot jsonb not null check (jsonb_typeof(snapshot) = 'object'),
  status text not null default 'active' check (status in ('active','revoked')),
  issued_at timestamptz not null default now(),
  revoked_at timestamptz,
  revoked_by uuid references auth.users(id) on delete set null,
  revoke_reason text not null default '',
  created_at timestamptz not null default now(),
  constraint proofport_vendor_passports_revocation_check check (
    (status = 'active' and revoked_at is null and revoked_by is null)
    or (status = 'revoked' and revoked_at is not null and revoked_by is not null)
  )
);
create index if not exists proofport_vendor_passports_workspace_issued_idx
  on public.proofport_vendor_passports(workspace_id, issued_at desc);

create or replace function proofport_private.protect_vendor_passport_snapshot()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.workspace_id is distinct from old.workspace_id
     or new.passport_number is distinct from old.passport_number
     or new.created_by is distinct from old.created_by
     or new.snapshot is distinct from old.snapshot
     or new.issued_at is distinct from old.issued_at
     or new.created_at is distinct from old.created_at then
    raise exception 'Issued Vendor Passport snapshots are immutable';
  end if;
  if old.status = 'revoked' then
    raise exception 'A revoked Vendor Passport cannot be changed or reactivated';
  end if;
  if new.status <> 'revoked'
     or new.revoked_at is null
     or new.revoked_by is distinct from auth.uid() then
    raise exception 'Vendor Passport updates may only revoke the passport as the signed-in actor';
  end if;
  return new;
end;
$$;

drop trigger if exists proofport_vendor_passports_immutable on public.proofport_vendor_passports;
create trigger proofport_vendor_passports_immutable
before update on public.proofport_vendor_passports
for each row execute function proofport_private.protect_vendor_passport_snapshot();

alter table public.proofport_vendor_passports enable row level security;
drop policy if exists proofport_vendor_passports_read_member on public.proofport_vendor_passports;
create policy proofport_vendor_passports_read_member
on public.proofport_vendor_passports for select to authenticated
using (
  exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_vendor_passports.workspace_id
      and wm.user_id = (select auth.uid())
  )
);
drop policy if exists proofport_vendor_passports_issue_admin on public.proofport_vendor_passports;
create policy proofport_vendor_passports_issue_admin
on public.proofport_vendor_passports for insert to authenticated
with check (
  created_by = (select auth.uid())
  and exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_vendor_passports.workspace_id
      and wm.user_id = (select auth.uid())
      and wm.role in ('owner','admin')
  )
);
drop policy if exists proofport_vendor_passports_revoke_admin on public.proofport_vendor_passports;
create policy proofport_vendor_passports_revoke_admin
on public.proofport_vendor_passports for update to authenticated
using (
  exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_vendor_passports.workspace_id
      and wm.user_id = (select auth.uid())
      and wm.role in ('owner','admin')
  )
)
with check (
  exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_vendor_passports.workspace_id
      and wm.user_id = (select auth.uid())
      and wm.role in ('owner','admin')
  )
  and status = 'revoked'
  and revoked_by = (select auth.uid())
);
revoke all on public.proofport_vendor_passports from public, anon, authenticated;
grant select, insert on public.proofport_vendor_passports to authenticated;
grant update (status, revoked_at, revoked_by, revoke_reason)
  on public.proofport_vendor_passports to authenticated;
grant all on public.proofport_vendor_passports to service_role;

create table if not exists public.proofport_notification_jobs (
  id uuid primary key default gen_random_uuid(),
  job_key text not null unique,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  document_id text not null,
  notification_type text not null check (
    notification_type in ('expires_in_30_days','expires_in_7_days','expired')
  ),
  expiry_date date not null,
  scheduled_for date not null,
  status text not null default 'queued' check (status in ('queued','processed','failed')),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  next_attempt_at timestamptz not null default now(),
  last_error text,
  created_at timestamptz not null default now(),
  processed_at timestamptz,
  constraint proofport_notification_jobs_document_fk
    foreign key (document_id, workspace_id)
    references public.documents(id, workspace_id) on delete cascade
);
create index if not exists proofport_notification_jobs_due_idx
  on public.proofport_notification_jobs(status, next_attempt_at, created_at);

create table if not exists public.proofport_notifications (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  document_id text not null,
  notification_type text not null check (
    notification_type in ('expires_in_30_days','expires_in_7_days','expired')
  ),
  expiry_date date not null,
  title text not null,
  message text not null,
  read_at timestamptz,
  dismissed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint proofport_notifications_document_fk
    foreign key (document_id, workspace_id)
    references public.documents(id, workspace_id) on delete cascade,
  constraint proofport_notifications_unique
    unique (workspace_id, user_id, document_id, notification_type, expiry_date)
);
create index if not exists proofport_notifications_user_inbox_idx
  on public.proofport_notifications(user_id, created_at desc)
  where dismissed_at is null;

alter table public.proofport_notification_jobs enable row level security;
alter table public.proofport_notifications enable row level security;
revoke all on public.proofport_notification_jobs from public, anon, authenticated;
grant all on public.proofport_notification_jobs to service_role;
revoke all on public.proofport_notifications from public, anon, authenticated;
grant select on public.proofport_notifications to authenticated;
grant update (read_at, dismissed_at) on public.proofport_notifications to authenticated;
grant all on public.proofport_notifications to service_role;

drop policy if exists proofport_notifications_read_self on public.proofport_notifications;
create policy proofport_notifications_read_self
on public.proofport_notifications for select to authenticated
using (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_notifications.workspace_id
      and wm.user_id = (select auth.uid())
  )
);
drop policy if exists proofport_notifications_update_self on public.proofport_notifications;
create policy proofport_notifications_update_self
on public.proofport_notifications for update to authenticated
using (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_notifications.workspace_id
      and wm.user_id = (select auth.uid())
  )
)
with check (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_notifications.workspace_id
      and wm.user_id = (select auth.uid())
  )
);

create or replace function proofport_private.run_expiry_notification_worker(p_limit integer default 100)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job record;
  v_processed integer := 0;
begin
  insert into public.proofport_notification_jobs(
    job_key, workspace_id, document_id, notification_type, expiry_date, scheduled_for
  )
  select
    d.workspace_id::text || ':' || d.id || ':' || target.notification_type || ':' || d.expiry_date::text,
    d.workspace_id, d.id, target.notification_type, d.expiry_date,
    (d.expiry_date - target.days_before)::date
  from public.documents d
  cross join (values
    (30, 'expires_in_30_days'),
    (7, 'expires_in_7_days'),
    (0, 'expired')
  ) as target(days_before, notification_type)
  where d.expiry_date is not null
    and (d.expiry_date - target.days_before)::date <= current_date
    and (d.expiry_date - target.days_before)::date > current_date - 7
  on conflict (job_key) do nothing;

  for v_job in
    select j.*
    from public.proofport_notification_jobs j
    where j.status = 'queued'
      and j.next_attempt_at <= now()
    order by j.scheduled_for, j.created_at
    for update skip locked
    limit greatest(1, least(coalesce(p_limit, 100), 500))
  loop
    begin
      if not exists (
        select 1 from public.documents d
        where d.id = v_job.document_id
          and d.workspace_id = v_job.workspace_id
          and d.expiry_date = v_job.expiry_date
      ) then
        update public.proofport_notification_jobs
        set status = 'processed', processed_at = now(), last_error = null
        where id = v_job.id;
      else
        insert into public.proofport_notifications(
          workspace_id, user_id, document_id, notification_type, expiry_date, title, message
        )
        select
          v_job.workspace_id, wm.user_id, v_job.document_id, v_job.notification_type, v_job.expiry_date,
          case v_job.notification_type
            when 'expired' then 'Supplier document has expired'
            when 'expires_in_7_days' then 'Supplier document expires in 7 days'
            else 'Supplier document renewal due in 30 days'
          end,
          d.name || case v_job.notification_type
            when 'expired' then ' expired on ' || to_char(v_job.expiry_date, 'DD Mon YYYY') || '. Review and replace the file if needed.'
            when 'expires_in_7_days' then ' expires on ' || to_char(v_job.expiry_date, 'DD Mon YYYY') || '. Renewal is due soon.'
            else ' expires on ' || to_char(v_job.expiry_date, 'DD Mon YYYY') || '. Plan the renewal and update the evidence vault.'
          end
        from public.workspace_members wm
        join public.documents d on d.workspace_id = wm.workspace_id
        where wm.workspace_id = v_job.workspace_id
          and d.id = v_job.document_id
          and d.expiry_date = v_job.expiry_date
        on conflict (workspace_id, user_id, document_id, notification_type, expiry_date) do nothing;

        update public.proofport_notification_jobs
        set status = 'processed', processed_at = now(), attempt_count = attempt_count + 1, last_error = null
        where id = v_job.id;
      end if;
      v_processed := v_processed + 1;
    exception when others then
      update public.proofport_notification_jobs
      set attempt_count = attempt_count + 1,
          status = case when attempt_count + 1 >= 5 then 'failed' else 'queued' end,
          next_attempt_at = now() + make_interval(mins => (5 * power(2, least(attempt_count, 7)))::integer),
          last_error = left(sqlerrm, 500)
      where id = v_job.id;
    end;
  end loop;
  return v_processed;
end;
$$;

revoke all on function proofport_private.bump_document_version() from public, anon, authenticated;
revoke all on function proofport_private.record_document_version() from public, anon, authenticated;
revoke all on function proofport_private.protect_vendor_passport_snapshot() from public, anon, authenticated;
revoke all on function proofport_private.run_expiry_notification_worker(integer) from public, anon, authenticated;
grant execute on function proofport_private.run_expiry_notification_worker(integer) to service_role;

create extension if not exists pg_cron with schema pg_catalog;
do $schedule$
begin
  if exists (select 1 from cron.job where jobname = 'proofport-expiry-notification-worker') then
    perform cron.unschedule(jobid)
    from cron.job
    where jobname = 'proofport-expiry-notification-worker';
  end if;
  perform cron.schedule(
    'proofport-expiry-notification-worker',
    '15 7 * * *',
    'select proofport_private.run_expiry_notification_worker(100);'
  );
end;
$schedule$;

comment on table public.proofport_document_versions is
  'Immutable history of private supplier document objects. Replacements create new storage paths; older versions are retained until the document itself is deleted.';
comment on table public.proofport_vendor_passports is
  'Immutable supplier-issued Vendor Passport snapshots. Revocation is permanent and recorded without deleting the historical snapshot.';
comment on table public.proofport_notification_jobs is
  'Durable, idempotent expiry-notification jobs with retry and dead-letter state.';
comment on table public.proofport_notifications is
  'Private per-user in-app expiry notifications generated by the scheduled worker.';
comment on function proofport_private.run_expiry_notification_worker(integer) is
  'Scheduled worker that idempotently queues and processes in-app document expiry notifications. It does not send external email or messaging.';
