-- ProofPort AI usage metering and server-side rate limiting.
-- Stores only who/which workspace/when; no prompts, answers or document contents.

create table if not exists public.proofport_ai_usage (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  requested_at timestamptz not null default now()
);

create index if not exists proofport_ai_usage_user_window_idx
  on public.proofport_ai_usage(workspace_id,user_id,requested_at desc);

alter table public.proofport_ai_usage enable row level security;
drop policy if exists proofport_ai_usage_deny_clients on public.proofport_ai_usage;
create policy proofport_ai_usage_deny_clients
on public.proofport_ai_usage for all to anon, authenticated
using (false) with check (false);

revoke all on public.proofport_ai_usage from public, anon, authenticated;
grant select, insert on public.proofport_ai_usage to service_role;

create or replace function public.proofport_claim_ai_request(
  p_workspace_id uuid,
  p_user_id uuid,
  p_hourly_limit integer default 20
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  used_count integer;
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'Service role is required';
  end if;
  if p_workspace_id is null or p_user_id is null or p_hourly_limit < 1 or p_hourly_limit > 100 then
    raise exception 'Invalid AI usage claim';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_workspace_id::text || ':' || p_user_id::text, 0)
  );

  select count(*)::integer into used_count
  from public.proofport_ai_usage
  where workspace_id=p_workspace_id
    and user_id=p_user_id
    and requested_at >= pg_catalog.now() - interval '1 hour';

  if used_count >= p_hourly_limit then
    return false;
  end if;

  insert into public.proofport_ai_usage(workspace_id,user_id,requested_at)
  values (p_workspace_id,p_user_id,pg_catalog.now());
  return true;
end;
$$;

revoke all on function public.proofport_claim_ai_request(uuid,uuid,integer) from public, anon, authenticated;
grant execute on function public.proofport_claim_ai_request(uuid,uuid,integer) to service_role;

comment on table public.proofport_ai_usage is
  'ProofPort AI request counts only. Does not store prompts, answers, document names or file content.';
comment on function public.proofport_claim_ai_request(uuid,uuid,integer) is
  'Atomic per-workspace/per-user rolling-hour AI request quota. Service-role only.';
