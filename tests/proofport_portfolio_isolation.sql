-- Run as a database administrator in the Supabase SQL editor.
-- Synthetic users and workspaces are rolled back after tenant/RPC assertions.
begin;

insert into auth.users (id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
  ('77777777-7777-4777-8777-777777777777','authenticated','authenticated','pp-multi-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi A"}'::jsonb,now(),now()),
  ('88888888-8888-4888-8888-888888888888','authenticated','authenticated','pp-multi-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi B"}'::jsonb,now(),now());

set local role authenticated;

with claims_a as materialized (
  select
    set_config('request.jwt.claim.sub','77777777-7777-4777-8777-777777777777',true) as sub,
    set_config('request.jwt.claims','{"sub":"77777777-7777-4777-8777-777777777777","role":"authenticated"}',true) as claims
),
created as materialized (
  select public.proofport_create_workspace('Consultant client two') as second_workspace_id
  from claims_a
),
a_checks as materialized (
  select
    (select count(*)::int from public.workspace_members where user_id=auth.uid()) as consultant_memberships,
    (select count(*)::int from public.proofport_subscriptions s join public.workspace_members m on m.workspace_id=s.workspace_id where m.user_id=auth.uid()) as consultant_visible_subscriptions,
    (select count(*)::int from public.proofport_subscriptions s join public.workspaces w on w.id=s.workspace_id where w.owner_id=auth.uid() and w.name <> 'Consultant client two') as signup_default_subscription_rows,
    created.second_workspace_id
  from created
),
claims_b as materialized (
  select
    set_config('request.jwt.claim.sub','88888888-8888-4888-8888-888888888888',true) as sub,
    set_config('request.jwt.claims','{"sub":"88888888-8888-4888-8888-888888888888","role":"authenticated"}',true) as claims
  from a_checks
),
b_checks as materialized (
  select
    (select count(*)::int from public.workspace_members where workspace_id=a.second_workspace_id) as cross_tenant_membership_visibility,
    (select count(*)::int from public.proofport_subscriptions where workspace_id=a.second_workspace_id) as cross_tenant_subscription_visibility
  from claims_b cross join a_checks a
)
select jsonb_build_object(
  'consultant_memberships',a.consultant_memberships,
  'consultant_memberships_expected',2,
  'consultant_visible_subscriptions',a.consultant_visible_subscriptions,
  'consultant_visible_subscriptions_expected',2,
  'signup_default_subscription_rows',a.signup_default_subscription_rows,
  'signup_default_subscription_rows_expected',1,
  'cross_tenant_membership_visibility',b.cross_tenant_membership_visibility,
  'cross_tenant_membership_visibility_expected',0,
  'cross_tenant_subscription_visibility',b.cross_tenant_subscription_visibility,
  'cross_tenant_subscription_visibility_expected',0
) as proofport_portfolio_isolation_results
from a_checks a cross join b_checks b;

rollback;
