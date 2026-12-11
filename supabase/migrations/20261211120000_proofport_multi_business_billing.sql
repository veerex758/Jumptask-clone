-- ProofPort multi-business workspace creation and billing metadata foundation.
-- This migration only introduces ProofPort-prefixed billing objects and a
-- ProofPort-scoped workspace creation RPC. It does not modify commerce tables.

create table if not exists public.proofport_subscriptions (
  workspace_id uuid primary key references public.workspaces(id) on delete cascade,
  plan_key text not null default 'free' check (plan_key in ('free','supplier','team','consultant')),
  status text not null default 'free' check (status in ('free','pending','active','past_due','cancelled')),
  provider text not null default 'none' check (provider in ('none','paystack','flutterwave','stripe')),
  provider_customer_ref text,
  provider_subscription_ref text unique,
  current_period_start timestamptz,
  current_period_end timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.proofport_subscriptions(workspace_id, plan_key, status, provider)
select w.id, 'free', 'free', 'none'
from public.workspaces w
where exists (
  select 1 from public.workspace_members wm
  where wm.workspace_id = w.id and wm.user_id = w.owner_id
)
on conflict (workspace_id) do nothing;

alter table public.proofport_subscriptions enable row level security;
drop policy if exists proofport_subscriptions_member_read on public.proofport_subscriptions;
create policy proofport_subscriptions_member_read
on public.proofport_subscriptions
for select to authenticated
using (
  exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_subscriptions.workspace_id
      and wm.user_id = (select auth.uid())
  )
);

grant select on public.proofport_subscriptions to authenticated;
revoke insert, update, delete on public.proofport_subscriptions from anon, authenticated;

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
  values (new_workspace_id, 'free', 'free', 'none');

  return new_workspace_id;
end;
$$;

revoke all on function public.proofport_create_workspace(text) from public, anon;
grant execute on function public.proofport_create_workspace(text) to authenticated;
