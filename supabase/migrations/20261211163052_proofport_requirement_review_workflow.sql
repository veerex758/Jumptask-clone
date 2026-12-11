-- ProofPort procurement checklist semantics and auditable human review.
-- Existing checklist and requirement records are preserved. Existing requirements
-- are mandatory by default, matching their historical interpretation.
begin;

alter table public.procurement_checklists
  add column if not exists description text not null default '',
  add column if not exists validity_rule text not null default '',
  add column if not exists additional_conditions text not null default '',
  add column if not exists status text not null default 'draft';

alter table public.procurement_requirements
  add column if not exists is_mandatory boolean not null default true,
  add column if not exists validity_rule text not null default '',
  add column if not exists additional_conditions text not null default '';

create table if not exists public.proofport_requirement_reviews (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  requirement_id text not null references public.procurement_requirements(id) on delete cascade,
  status text not null check (status in (
    'Matched','Missing','Expired','Expiring soon',
    'Needs manual review','Insufficient information'
  )),
  reason text not null check (char_length(btrim(reason)) between 6 and 1000),
  reviewed_by uuid not null references auth.users(id),
  reviewed_at timestamptz not null default now(),
  primary key (workspace_id, requirement_id)
);

create table if not exists public.proofport_requirement_review_events (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  requirement_id text not null references public.procurement_requirements(id) on delete cascade,
  previous_status text,
  new_status text,
  reason text not null check (char_length(btrim(reason)) between 6 and 1000),
  actor_id uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create index if not exists proofport_requirement_review_events_lookup_idx
  on public.proofport_requirement_review_events (workspace_id, requirement_id, created_at desc);

alter table public.proofport_requirement_reviews enable row level security;
alter table public.proofport_requirement_review_events enable row level security;

revoke all privileges on table public.proofport_requirement_reviews
  from public, anon, authenticated;
revoke all privileges on table public.proofport_requirement_review_events
  from public, anon, authenticated;

grant select on table public.proofport_requirement_reviews to authenticated;
grant select on table public.proofport_requirement_review_events to authenticated;

drop policy if exists proofport_requirement_reviews_member_read on public.proofport_requirement_reviews;
create policy proofport_requirement_reviews_member_read
  on public.proofport_requirement_reviews
  for select to authenticated
  using (exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_requirement_reviews.workspace_id
      and wm.user_id = (select auth.uid())
  ));

drop policy if exists proofport_requirement_review_events_member_read on public.proofport_requirement_review_events;
create policy proofport_requirement_review_events_member_read
  on public.proofport_requirement_review_events
  for select to authenticated
  using (exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_requirement_review_events.workspace_id
      and wm.user_id = (select auth.uid())
  ));

create or replace function public.proofport_set_requirement_review(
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
  v_reason text := btrim(coalesce(p_reason, ''));
  v_reviewed_at timestamptz := now();
begin
  if v_actor is null then
    raise exception 'Authentication is required';
  end if;

  if p_status is not null and p_status not in (
    'Matched','Missing','Expired','Expiring soon',
    'Needs manual review','Insufficient information'
  ) then
    raise exception 'Unsupported requirement review status';
  end if;

  if char_length(v_reason) < 6 or char_length(v_reason) > 1000 then
    raise exception 'Provide a review reason between 6 and 1000 characters';
  end if;

  select wm.role into v_role
  from public.workspace_members wm
  where wm.workspace_id = p_workspace_id
    and wm.user_id = v_actor;

  if v_role is null or v_role not in ('owner','admin','member') then
    raise exception 'You do not have permission to review this workspace requirement';
  end if;

  perform 1
  from public.procurement_requirements pr
  where pr.id = p_requirement_id
    and pr.workspace_id = p_workspace_id;

  if not found then
    raise exception 'Requirement does not belong to the selected workspace';
  end if;

  select r.status into v_previous_status
  from public.proofport_requirement_reviews r
  where r.workspace_id = p_workspace_id
    and r.requirement_id = p_requirement_id
  for update;

  if p_status is null then
    delete from public.proofport_requirement_reviews
    where workspace_id = p_workspace_id
      and requirement_id = p_requirement_id;
  else
    insert into public.proofport_requirement_reviews (
      workspace_id, requirement_id, status, reason, reviewed_by, reviewed_at
    ) values (
      p_workspace_id, p_requirement_id, p_status, v_reason, v_actor, v_reviewed_at
    )
    on conflict (workspace_id, requirement_id) do update
      set status = excluded.status,
          reason = excluded.reason,
          reviewed_by = excluded.reviewed_by,
          reviewed_at = excluded.reviewed_at;
  end if;

  insert into public.proofport_requirement_review_events (
    workspace_id, requirement_id, previous_status, new_status, reason, actor_id, created_at
  ) values (
    p_workspace_id, p_requirement_id, v_previous_status, p_status, v_reason, v_actor, v_reviewed_at
  );

  return jsonb_build_object(
    'workspace_id', p_workspace_id,
    'requirement_id', p_requirement_id,
    'previous_status', v_previous_status,
    'status', p_status,
    'reason', v_reason,
    'reviewed_by', v_actor,
    'reviewed_at', v_reviewed_at
  );
end;
$$;

revoke all on function public.proofport_set_requirement_review(uuid,text,text,text)
  from public, anon;
grant execute on function public.proofport_set_requirement_review(uuid,text,text,text)
  to authenticated, service_role;

commit;
