-- Regression checks for least-privilege ProofPort billing access.
-- Safe to run in a SQL editor or CI database: read-only assertions only.
do $$
declare
  role_name text;
  table_name text;
  privilege_name text;
begin
  -- Subscriptions: signed-in members may read their own workspace via RLS;
  -- anonymous clients receive no access and browser clients cannot mutate.
  if has_table_privilege('anon', 'public.proofport_subscriptions', 'SELECT')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'INSERT')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'UPDATE')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'DELETE')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'TRUNCATE')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'REFERENCES')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'TRIGGER')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'MAINTAIN') then
    raise exception 'anon has unexpected privileges on proofport_subscriptions';
  end if;

  if not has_table_privilege('authenticated', 'public.proofport_subscriptions', 'SELECT') then
    raise exception 'authenticated must retain SELECT on proofport_subscriptions';
  end if;

  foreach privilege_name in array array['INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']
  loop
    if has_table_privilege('authenticated', 'public.proofport_subscriptions', privilege_name) then
      raise exception 'authenticated retains unexpected % on proofport_subscriptions', privilege_name;
    end if;
  end loop;

  -- Payment attempts are visible only to authenticated workspace members
  -- through the existing RLS predicate; anonymous access is never needed.
  if has_table_privilege('anon', 'public.proofport_payment_attempts', 'SELECT')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'INSERT')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'UPDATE')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'DELETE')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'TRUNCATE')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'REFERENCES')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'TRIGGER')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'MAINTAIN') then
    raise exception 'anon has unexpected privileges on proofport_payment_attempts';
  end if;

  if not has_table_privilege('authenticated', 'public.proofport_payment_attempts', 'SELECT') then
    raise exception 'authenticated must retain SELECT on proofport_payment_attempts';
  end if;

  foreach privilege_name in array array['INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']
  loop
    if has_table_privilege('authenticated', 'public.proofport_payment_attempts', privilege_name) then
      raise exception 'authenticated retains unexpected % on proofport_payment_attempts', privilege_name;
    end if;
  end loop;

  -- Plan catalogue is public-readable, but only SELECT is needed by clients.
  foreach role_name in array array['anon','authenticated']
  loop
    if not has_table_privilege(role_name, 'public.proofport_plan_catalog', 'SELECT') then
      raise exception '% must retain SELECT on proofport_plan_catalog', role_name;
    end if;
    foreach privilege_name in array array['INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']
    loop
      if has_table_privilege(role_name, 'public.proofport_plan_catalog', privilege_name) then
        raise exception '% retains unexpected % on proofport_plan_catalog', role_name, privilege_name;
      end if;
    end loop;
  end loop;
end;
$$;
