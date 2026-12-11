-- Run as a database administrator in the Supabase SQL editor.
-- Synthetic users and all test data are rolled back.
begin;

insert into auth.users (id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
  ('77777777-7777-4777-8777-777777777777','authenticated','authenticated','pp-multi-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi A"}'::jsonb,now(),now()),
  ('88888888-8888-4888-8888-888888888888','authenticated','authenticated','pp-multi-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi B"}'::jsonb,now(),now());

-- A new Auth user receives a starter business and its free subscription row.
select 'signup_subscription_rows' as check_name, count(*) as actual, 1 as expected
from public.proofport_subscriptions s
join public.workspace_members wm on wm.workspace_id=s.workspace_id
where wm.user_id='77777777-7777-4777-8777-777777777777';

-- One consultant account owns two distinct supplier workspaces.
insert into public.workspaces(id,name,owner_id)
values ('77777777-7777-4777-8777-777777777771','Consultant client two','77777777-7777-4777-8777-777777777777');
insert into public.workspace_members(workspace_id,user_id,role)
values ('77777777-7777-4777-8777-777777777771','77777777-7777-4777-8777-777777777777','owner');

set local role authenticated;
select set_config('request.jwt.claim.sub','77777777-7777-4777-8777-777777777777',true);
select set_config('request.jwt.claims','{"sub":"77777777-7777-4777-8777-777777777777","role":"authenticated"}',true);

select 'consultant_visible_memberships' as check_name, count(*) as actual, 2 as expected
from public.workspace_members where user_id=auth.uid();
select 'consultant_visible_subscription_rows' as check_name, count(*) as actual, 2 as expected
from public.proofport_subscriptions s
join public.workspace_members m on m.workspace_id=s.workspace_id
where m.user_id=auth.uid();

select set_config('request.jwt.claim.sub','88888888-8888-4888-8888-888888888888',true);
select set_config('request.jwt.claims','{"sub":"88888888-8888-4888-8888-888888888888","role":"authenticated"}',true);

select 'cross_tenant_membership_visibility' as check_name, count(*) as actual, 0 as expected
from public.workspace_members where workspace_id='77777777-7777-4777-8777-777777777771';
select 'cross_tenant_subscription_visibility' as check_name, count(*) as actual, 0 as expected
from public.proofport_subscriptions where workspace_id='77777777-7777-4777-8777-777777777771';

rollback;
-- Every actual value should equal its expected value.
