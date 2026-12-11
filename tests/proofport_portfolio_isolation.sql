-- Run as a database administrator in the Supabase SQL editor.
-- Synthetic users and all test data are rolled back.
begin;

insert into auth.users (id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
  ('77777777-7777-4777-8777-777777777777','authenticated','authenticated','pp-multi-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi A"}'::jsonb,now(),now()),
  ('88888888-8888-4888-8888-888888888888','authenticated','authenticated','pp-multi-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi B"}'::jsonb,now(),now());

-- The Auth signup trigger must provision a default free plan for the starter workspaces.
do $
begin
  if (select count(*) from public.proofport_subscriptions s
      join public.workspace_members wm on wm.workspace_id=s.workspace_id
      where wm.user_id='77777777-7777-4777-8777-777777777777') <> 1 then
    raise exception 'new Auth user should receive a default ProofPort subscription row';
  end if;
end $;

-- One consultant account owns two distinct supplier workspaces.
insert into public.workspaces(id,name,owner_id)
values ('77777777-7777-4777-8777-777777777771','Consultant client two','77777777-7777-4777-8777-777777777777');
insert into public.workspace_members(workspace_id,user_id,role)
values ('77777777-7777-4777-8777-777777777771','77777777-7777-4777-8777-777777777777','owner');
insert into public.proofport_subscriptions(workspace_id,plan_key,status,provider)
values ('77777777-7777-4777-8777-777777777771','free','free','none');

set local role authenticated;
select set_config('request.jwt.claim.sub','77777777-7777-4777-8777-777777777777',true);
select set_config('request.jwt.claims','{"sub":"77777777-7777-4777-8777-777777777777","role":"authenticated"}',true);

do $$
begin
  if (select count(*) from public.workspace_members where user_id=auth.uid()) <> 2 then
    raise exception 'multi-business owner should see exactly two owned memberships';
  end if;
  if (select count(*) from public.proofport_subscriptions s join public.workspace_members m on m.workspace_id=s.workspace_id where m.user_id=auth.uid()) <> 2 then
    raise exception 'subscription rows must be visible only through the current user workspace memberships';
  end if;
end $$;

select set_config('request.jwt.claim.sub','88888888-8888-4888-8888-888888888888',true);
select set_config('request.jwt.claims','{"sub":"88888888-8888-4888-8888-888888888888","role":"authenticated"}',true);

do $$
begin
  if (select count(*) from public.workspace_members where workspace_id='77777777-7777-4777-8777-777777777771') <> 0 then
    raise exception 'cross-tenant workspace membership leaked';
  end if;
  if (select count(*) from public.proofport_subscriptions where workspace_id='77777777-7777-4777-8777-777777777771') <> 0 then
    raise exception 'cross-tenant subscription leaked';
  end if;
end $$;

rollback;
-- Expected: both DO blocks complete without raising an exception.
