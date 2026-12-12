-- Replace deprecated auth.role() checks in ProofPort service-only SECURITY DEFINER RPCs.
-- Only functions named proofport_* in ProofPort schemas are touched; Commerce is excluded.
begin;

do $$
declare
  v_function record;
  v_definition text;
  v_replaced integer := 0;
begin
  for v_function in
    select p.oid, n.nspname, p.proname
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname in ('public','proofport_private')
      and p.proname like 'proofport\_%' escape '\'
      and p.prosecdef
      and position('auth.role()' in pg_get_functiondef(p.oid)) > 0
  loop
    v_definition := pg_get_functiondef(v_function.oid);
    v_definition := replace(v_definition, 'auth.role()', '(auth.jwt() ->> ''role'')');
    execute v_definition;
    v_replaced := v_replaced + 1;
  end loop;

  perform set_config('proofport.auth_role_migration.replaced',v_replaced::text,true);
end;
$$;

select current_setting('proofport.auth_role_migration.replaced')::integer
  as proofport_service_functions_updated;

commit;
