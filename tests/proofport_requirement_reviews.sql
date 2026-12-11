-- Read-only schema and privilege checks for ProofPort requirement reviews.
select jsonb_build_object(
  'checklist_fields', (
    select count(*) = 4 from information_schema.columns
    where table_schema='public' and table_name='procurement_checklists'
      and column_name in ('description','validity_rule','additional_conditions','status')
  ),
  'requirement_fields', (
    select count(*) = 3 from information_schema.columns
    where table_schema='public' and table_name='procurement_requirements'
      and column_name in ('is_mandatory','validity_rule','additional_conditions')
  ),
  'reviews_rls', (
    select relrowsecurity from pg_class where oid='public.proofport_requirement_reviews'::regclass
  ),
  'events_rls', (
    select relrowsecurity from pg_class where oid='public.proofport_requirement_review_events'::regclass
  ),
  'authenticated_cannot_insert_review', not has_table_privilege('authenticated','public.proofport_requirement_reviews','INSERT'),
  'authenticated_cannot_insert_event', not has_table_privilege('authenticated','public.proofport_requirement_review_events','INSERT'),
  'authenticated_can_execute_rpc', has_function_privilege('authenticated','public.proofport_set_requirement_review(uuid,text,text,text)','EXECUTE'),
  'anon_cannot_execute_rpc', not has_function_privilege('anon','public.proofport_set_requirement_review(uuid,text,text,text)','EXECUTE')
) as requirement_review_checks;
