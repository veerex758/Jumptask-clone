-- Create a free ProofPort plan row for every supplier workspace, including
-- workspaces provisioned by the Auth signup trigger. This is ProofPort-only.
create or replace function public.proofport_seed_subscription_for_workspace()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.proofport_subscriptions(workspace_id, plan_key, status, provider)
  values (new.id, 'free', 'free', 'none')
  on conflict (workspace_id) do nothing;
  return new;
end;
$$;

revoke all on function public.proofport_seed_subscription_for_workspace() from public, anon, authenticated;

drop trigger if exists proofport_workspace_subscription_seed on public.workspaces;
create trigger proofport_workspace_subscription_seed
after insert on public.workspaces
for each row execute function public.proofport_seed_subscription_for_workspace();

-- Repair any workspace created between the core migration and this trigger.
insert into public.proofport_subscriptions(workspace_id, plan_key, status, provider)
select w.id, 'free', 'free', 'none'
from public.workspaces w
on conflict (workspace_id) do nothing;

-- The workspace trigger already seeds subscriptions; keep the RPC idempotent
-- in case it is called with the trigger installed.
create or replace function public.proofport_create_workspace(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid;
  new_workspace_id uuid;
  safe_name text;
begin
  actor_id := auth.uid();
  safe_name := btrim(coalesce(p_name, ''));
  if actor_id is null then
    raise exception 'Authentication is required';
  end if;
  if char_length(safe_name) < 2 or char_length(safe_name) > 100 then
    raise exception 'Business name must be between 2 and 100 characters';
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

revoke all on function public.proofport_create_workspace(text) from public, anon;
grant execute on function public.proofport_create_workspace(text) to authenticated;
