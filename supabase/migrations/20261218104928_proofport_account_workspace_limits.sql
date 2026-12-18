-- Account-level workspace limits, isolated from document quarantine rollout.
-- This migration does not change Storage policies or interrupt existing uploads.
begin;

create schema if not exists proofport_rpc;
revoke all on schema proofport_rpc from public, anon, authenticated;
grant usage on schema proofport_rpc to authenticated, service_role;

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

comment on function public.proofport_create_workspace(text) is
  'Creates an account-owned supplier workspace. Free accounts can own one; accounts with an active paid workspace can own up to five.';

commit;
