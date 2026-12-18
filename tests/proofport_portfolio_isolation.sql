-- Run as a database administrator in the Supabase SQL editor.
-- Synthetic users, workspaces and subscription rows are rolled back.
begin;

insert into auth.users (id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
  ('77777777-7777-4777-8777-777777777777','authenticated','authenticated','pp-multi-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi A"}'::jsonb,now(),now()),
  ('88888888-8888-4888-8888-888888888888','authenticated','authenticated','pp-multi-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi B"}'::jsonb,now(),now());

-- The second workspace belongs to an account with an active paid workspace plan.
update public.proofport_subscriptions
set plan_key='consultant',status='active',current_period_end=now()+interval '30 days'
where workspace_id in (
  select wm.workspace_id from public.workspace_members wm
  where wm.user_id='77777777-7777-4777-8777-777777777777' and wm.role='owner'
);

set local role authenticated;
select set_config('request.jwt.claim.sub','77777777-7777-4777-8777-777777777777',true);
select set_config('request.jwt.claims','{"sub":"77777777-7777-4777-8777-777777777777","role":"authenticated"}',true);

-- Create the second business through the same RPC used by the application.
select public.proofport_create_workspace('Consultant client two');

-- Capture user A's isolated results before changing the JWT identity.
select set_config('proofport.test.second_workspace_id',
  (select id::text from public.workspaces where owner_id=auth.uid() and name='Consultant client two' limit 1),true);
select set_config('proofport.test.consultant_memberships',
  (select count(*)::text from public.workspace_members where user_id=auth.uid()),true);
select set_config('proofport.test.consultant_visible_subscriptions',
  (select count(*)::text from public.proofport_subscriptions s join public.workspace_members m on m.workspace_id=s.workspace_id where m.user_id=auth.uid()),true);
select set_config('proofport.test.signup_default_subscription_rows',
  (select count(*)::text from public.proofport_subscriptions s join public.workspaces w on w.id=s.workspace_id where w.owner_id=auth.uid() and w.name <> 'Consultant client two'),true);

-- Switch to a different authenticated tenant.
select set_config('request.jwt.claim.sub','88888888-8888-4888-8888-888888888888',true);
select set_config('request.jwt.claims','{"sub":"88888888-8888-4888-8888-888888888888","role":"authenticated"}',true);

select jsonb_build_object(
  'consultant_memberships',current_setting('proofport.test.consultant_memberships')::int,
  'consultant_memberships_expected',2,
  'consultant_visible_subscriptions',current_setting('proofport.test.consultant_visible_subscriptions')::int,
  'consultant_visible_subscriptions_expected',2,
  'signup_default_subscription_rows',current_setting('proofport.test.signup_default_subscription_rows')::int,
  'signup_default_subscription_rows_expected',1,
  'cross_tenant_membership_visibility',(select count(*)::int from public.workspace_members where workspace_id=current_setting('proofport.test.second_workspace_id')::uuid),
  'cross_tenant_membership_visibility_expected',0,
  'cross_tenant_subscription_visibility',(select count(*)::int from public.proofport_subscriptions where workspace_id=current_setting('proofport.test.second_workspace_id')::uuid),
  'cross_tenant_subscription_visibility_expected',0
) as proofport_portfolio_isolation_results;

rollback;
