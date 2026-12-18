-- ProofPort security and privacy controls.
-- Keeps authenticated RPC contracts while moving elevated writes behind
-- non-exposed private-schema implementations. All tenant checks remain server-side.

begin;

-- Private upload quarantine. Browser users may upload and clean up only
-- inside their own workspace prefix; they cannot list or download quarantine.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'proofport-quarantine',
  'proofport-quarantine',
  false,
  10485760,
  array[
    'application/pdf',
    'image/jpeg',
    'image/png',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'text/csv'
  ]
)
on conflict (id) do update
set public = false,
    file_size_limit = 10485760,
    allowed_mime_types = excluded.allowed_mime_types;

-- This ledger is written only by the server-side scanner after ClamAV reports
-- clean and the object has been published to the clean bucket. AI extraction
-- refuses files without a matching clean scan and SHA-256 fingerprint.
create table if not exists public.proofport_document_scans (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  storage_path text not null,
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  scan_status text not null check (scan_status = 'clean'),
  scanner text not null check (scanner = 'ClamAV'),
  scanned_at timestamptz not null default now(),
  unique (workspace_id, storage_path)
);
alter table public.proofport_document_scans enable row level security;
revoke all on public.proofport_document_scans from public, anon, authenticated;
grant select, insert, update on public.proofport_document_scans to service_role;
drop policy if exists proofport_document_scans_deny_clients on public.proofport_document_scans;
create policy proofport_document_scans_deny_clients
on public.proofport_document_scans for all to anon, authenticated
using (false) with check (false);

-- All client uploads must enter quarantine. Only the service-role scanner
-- function can publish into the clean bucket, so a client cannot bypass AV.
drop policy if exists proofport_documents_insert_editor on storage.objects;

drop policy if exists proofport_quarantine_insert_member on storage.objects;
create policy proofport_quarantine_insert_member
on storage.objects for insert to authenticated
with check (
  bucket_id = 'proofport-quarantine'
  and exists (
    select 1
    from public.workspace_members wm
    where wm.workspace_id::text = (storage.foldername(name))[1]
      and wm.user_id = (select auth.uid())
      and wm.role in ('owner','admin','member')
  )
);

drop policy if exists proofport_quarantine_delete_member on storage.objects;
create policy proofport_quarantine_delete_member
on storage.objects for delete to authenticated
using (
  bucket_id = 'proofport-quarantine'
  and exists (
    select 1
    from public.workspace_members wm
    where wm.workspace_id::text = (storage.foldername(name))[1]
      and wm.user_id = (select auth.uid())
      and wm.role in ('owner','admin','member')
  )
);

-- Keep the audit trail when an account is erased: de-identify the actor
-- reference instead of blocking deletion or destroying historical records.
alter table public.proofport_requirement_review_events
  alter column actor_id drop not null;
alter table public.proofport_requirement_review_events
  drop constraint if exists proofport_requirement_review_events_actor_id_fkey;
alter table public.proofport_requirement_review_events
  add constraint proofport_requirement_review_events_actor_id_fkey
  foreign key (actor_id) references auth.users(id) on delete set null;

alter table public.proofport_requirement_reviews
  alter column reviewed_by drop not null;
alter table public.proofport_requirement_reviews
  drop constraint if exists proofport_requirement_reviews_reviewed_by_fkey;
alter table public.proofport_requirement_reviews
  add constraint proofport_requirement_reviews_reviewed_by_fkey
  foreign key (reviewed_by) references auth.users(id) on delete set null;

alter table public.proofport_vendor_passports
  alter column created_by drop not null;
alter table public.proofport_vendor_passports
  drop constraint if exists proofport_vendor_passports_created_by_fkey;
alter table public.proofport_vendor_passports
  add constraint proofport_vendor_passports_created_by_fkey
  foreign key (created_by) references auth.users(id) on delete set null;

alter table public.proofport_payment_attempts
  alter column created_by drop not null;
alter table public.proofport_payment_attempts
  drop constraint if exists proofport_payment_attempts_created_by_fkey;
alter table public.proofport_payment_attempts
  add constraint proofport_payment_attempts_created_by_fkey
  foreign key (created_by) references auth.users(id) on delete set null;

comment on column public.proofport_requirement_review_events.actor_id is
  'Null when the actor account was deleted; the historical review event remains.';
comment on column public.proofport_requirement_reviews.reviewed_by is
  'Null when the reviewer account was deleted; the current review state remains.';
comment on column public.proofport_vendor_passports.created_by is
  'Null when the issuing account was deleted; the immutable passport snapshot remains.';
comment on column public.proofport_payment_attempts.created_by is
  'Null when the initiating account was deleted; billing and provider transaction history remains.';

-- Workspace owners control an explicit retention window. NULL means retain
-- until manually deleted. Defaults deliberately do not purge any customer data.
create table if not exists public.proofport_retention_policies (
  workspace_id uuid primary key references public.workspaces(id) on delete cascade,
  documents_after_days integer check (documents_after_days is null or documents_after_days between 30 and 3650),
  activity_after_days integer check (activity_after_days is null or activity_after_days between 30 and 3650),
  checklists_after_days integer check (checklists_after_days is null or checklists_after_days between 30 and 3650),
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.proofport_retention_policies enable row level security;
revoke all on public.proofport_retention_policies from public, anon, authenticated;
grant select, insert, update on public.proofport_retention_policies to authenticated;
grant all on public.proofport_retention_policies to service_role;

drop policy if exists proofport_retention_policy_admin_select on public.proofport_retention_policies;
create policy proofport_retention_policy_admin_select
on public.proofport_retention_policies for select to authenticated
using (exists (
  select 1 from public.workspace_members wm
  where wm.workspace_id = proofport_retention_policies.workspace_id
    and wm.user_id = (select auth.uid())
    and wm.role in ('owner','admin')
));

drop policy if exists proofport_retention_policy_admin_insert on public.proofport_retention_policies;
create policy proofport_retention_policy_admin_insert
on public.proofport_retention_policies for insert to authenticated
with check (
  updated_by = (select auth.uid())
  and exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_retention_policies.workspace_id
      and wm.user_id = (select auth.uid())
      and wm.role in ('owner','admin')
  )
);

drop policy if exists proofport_retention_policy_admin_update on public.proofport_retention_policies;
create policy proofport_retention_policy_admin_update
on public.proofport_retention_policies for update to authenticated
using (exists (
  select 1 from public.workspace_members wm
  where wm.workspace_id = proofport_retention_policies.workspace_id
    and wm.user_id = (select auth.uid())
    and wm.role in ('owner','admin')
))
with check (
  updated_by = (select auth.uid())
  and exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_retention_policies.workspace_id
      and wm.user_id = (select auth.uid())
      and wm.role in ('owner','admin')
  )
);

create table if not exists public.proofport_retention_runs (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  documents_deleted integer not null default 0,
  activity_records_deleted integer not null default 0,
  checklists_deleted integer not null default 0,
  failures integer not null default 0,
  created_at timestamptz not null default now()
);
alter table public.proofport_retention_runs enable row level security;
revoke all on public.proofport_retention_runs from public, anon, authenticated;
grant all on public.proofport_retention_runs to service_role;
drop policy if exists proofport_retention_runs_deny_clients on public.proofport_retention_runs;
create policy proofport_retention_runs_deny_clients
on public.proofport_retention_runs for all to authenticated
using (false) with check (false);

-- Move the two intentionally authenticated elevated operations behind
-- SECURITY DEFINER helpers in proofport_rpc, which is not a Data API schema.
-- Public RPC wrappers are SECURITY INVOKER, retain their existing signatures,
-- and can only invoke these tightly-scoped helpers.
create schema if not exists proofport_rpc;
revoke all on schema proofport_rpc from public, anon, authenticated;
grant usage on schema proofport_rpc to authenticated, service_role;

-- A free account owns one supplier workspace. An account with at least one
-- current paid workspace may own up to five. The advisory lock serializes
-- simultaneous workspace-creation requests across tabs and devices.
create or replace function proofport_rpc.proofport_create_workspace_impl(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid;
  new_workspace_id uuid;
  safe_name text;
  owned_workspace_count integer;
  account_limit integer;
  has_current_paid_workspace boolean;
begin
  actor_id := auth.uid();
  safe_name := btrim(coalesce(p_name, ''));
  if actor_id is null then
    raise exception 'Authentication is required';
  end if;
  if char_length(safe_name) < 2 or char_length(safe_name) > 100 then
    raise exception 'Business name must be between 2 and 100 characters';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('proofport:owned-workspaces:' || actor_id::text, 0)
  );

  select count(*)::integer into owned_workspace_count
  from public.workspaces w
  where w.owner_id = actor_id;

  select exists (
    select 1
    from public.workspaces w
    join public.proofport_subscriptions s on s.workspace_id = w.id
    where w.owner_id = actor_id
      and s.status = 'active'
      and s.plan_key in ('supplier','team','consultant')
      and (s.current_period_end is null or s.current_period_end > pg_catalog.now())
  ) into has_current_paid_workspace;

  account_limit := case when has_current_paid_workspace then 5 else 1 end;
  if owned_workspace_count >= account_limit then
    raise exception using
      errcode = 'P0001',
      message = case
        when has_current_paid_workspace then
          'This paid account has reached its five-workspace limit.'
        else
          'Free accounts can own one supplier workspace. Activate a paid workspace plan to unlock up to five account-owned workspaces.'
      end;
  end if;

  insert into public.workspaces(name, owner_id)
  values (safe_name, actor_id)
  returning id into new_workspace_id;

  insert into public.workspace_members(workspace_id, user_id, role)
  values (new_workspace_id, actor_id, 'owner');

  insert into public.proofport_subscriptions(workspace_id, plan_key, status, provider)
  values (new_workspace_id, 'free', 'free', 'none')
  on conflict (workspace_id) do nothing;

  return new_workspace_id;
end;
$$;
revoke all on function proofport_rpc.proofport_create_workspace_impl(text) from public, anon;
grant execute on function proofport_rpc.proofport_create_workspace_impl(text) to authenticated, service_role;

create or replace function public.proofport_create_workspace(p_name text)
returns uuid
language sql
security invoker
set search_path = ''
as $$
  select proofport_rpc.proofport_create_workspace_impl(p_name);
$$;
revoke all on function public.proofport_create_workspace(text) from public, anon;
grant execute on function public.proofport_create_workspace(text) to authenticated;

create or replace function proofport_rpc.proofport_set_requirement_review_impl(
  p_workspace_id uuid,
  p_requirement_id text,
  p_status text,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_role text;
  v_previous_status text;
  v_requirement_label text;
  v_document_expiry date;
  v_reason text := btrim(coalesce(p_reason, ''));
  v_reviewed_at timestamptz := now();
begin
  if v_actor is null then raise exception 'Authentication is required'; end if;
  if p_status is not null and p_status not in (
    'Matched','Missing','Expired','Expiring soon',
    'Needs manual review','Insufficient information'
  ) then raise exception 'Unsupported requirement review status'; end if;
  if char_length(v_reason) < 6 or char_length(v_reason) > 1000 then
    raise exception 'Provide a review reason between 6 and 1000 characters';
  end if;

  select wm.role into v_role
  from public.workspace_members wm
  where wm.workspace_id = p_workspace_id and wm.user_id = v_actor;
  if v_role is null or v_role not in ('owner','admin','member') then
    raise exception 'You do not have permission to review this workspace requirement';
  end if;

  select pr.label into v_requirement_label
  from public.procurement_requirements pr
  where pr.id = p_requirement_id and pr.workspace_id = p_workspace_id;
  if not found then raise exception 'Requirement does not belong to the selected workspace'; end if;

  if p_status = 'Matched' then
    select d.expiry_date into v_document_expiry
    from public.checklist_requirement_documents m
    join public.documents d
      on d.id = m.document_id and d.workspace_id = m.workspace_id
    where m.workspace_id = p_workspace_id and m.requirement_id = p_requirement_id
    limit 1;
    if not found then
      raise exception 'A business document must be linked before marking this requirement Matched';
    end if;
    if v_document_expiry is not null and v_document_expiry < current_date then
      raise exception 'An expired business document cannot be marked Matched';
    end if;
  end if;

  select r.status into v_previous_status
  from public.proofport_requirement_reviews r
  where r.workspace_id = p_workspace_id and r.requirement_id = p_requirement_id
  for update;

  if p_status is null then
    delete from public.proofport_requirement_reviews
    where workspace_id = p_workspace_id and requirement_id = p_requirement_id;
  else
    insert into public.proofport_requirement_reviews (
      workspace_id,requirement_id,status,reason,reviewed_by,reviewed_at
    ) values (
      p_workspace_id,p_requirement_id,p_status,v_reason,v_actor,v_reviewed_at
    )
    on conflict (workspace_id,requirement_id) do update
      set status=excluded.status, reason=excluded.reason,
          reviewed_by=excluded.reviewed_by, reviewed_at=excluded.reviewed_at;
  end if;

  insert into public.proofport_requirement_review_events (
    workspace_id,requirement_id,requirement_label,previous_status,new_status,reason,actor_id,created_at
  ) values (
    p_workspace_id,p_requirement_id,v_requirement_label,v_previous_status,p_status,v_reason,v_actor,v_reviewed_at
  );

  return jsonb_build_object(
    'workspace_id',p_workspace_id,'requirement_id',p_requirement_id,
    'previous_status',v_previous_status,'status',p_status,'reason',v_reason,
    'reviewed_by',v_actor,'reviewed_at',v_reviewed_at,'requirement_label',v_requirement_label
  );
end;
$$;
revoke all on function proofport_rpc.proofport_set_requirement_review_impl(uuid,text,text,text) from public, anon;
grant execute on function proofport_rpc.proofport_set_requirement_review_impl(uuid,text,text,text) to authenticated, service_role;

create or replace function public.proofport_set_requirement_review(
  p_workspace_id uuid,
  p_requirement_id text,
  p_status text,
  p_reason text
)
returns jsonb
language sql
security invoker
set search_path = ''
as $$
  select proofport_rpc.proofport_set_requirement_review_impl(
    p_workspace_id,p_requirement_id,p_status,p_reason
  );
$$;
revoke all on function public.proofport_set_requirement_review(uuid,text,text,text) from public, anon;
grant execute on function public.proofport_set_requirement_review(uuid,text,text,text) to authenticated;

comment on schema proofport_rpc is
  'Non-exposed ProofPort security-definer implementations. Expose only reviewed SECURITY INVOKER wrappers in public.';

commit;
