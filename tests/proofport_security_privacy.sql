-- Read-only catalog assertions for the ProofPort security/privacy migration.
select jsonb_build_object(
  'quarantine_bucket_private', coalesce((select public = false from storage.buckets where id='proofport-quarantine'),false),
  'quarantine_bucket_ten_mb', coalesce((select file_size_limit=10485760 from storage.buckets where id='proofport-quarantine'),false),
  'clean_bucket_direct_client_upload_disabled', not exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_documents_insert_editor' and cmd='INSERT'
  ),
  'quarantine_upload_member_policy', exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_quarantine_insert_member' and cmd='INSERT'
      and with_check like '%workspace_members%'
  ),
  'quarantine_no_client_read_policy', not exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname ilike '%quarantine%' and cmd='SELECT'
  ),
  'retention_policy_rls', coalesce((select relrowsecurity from pg_class where oid='public.proofport_retention_policies'::regclass),false),
  'retention_run_rls', coalesce((select relrowsecurity from pg_class where oid='public.proofport_retention_runs'::regclass),false),
  'authenticated_cannot_read_retention_runs', not has_table_privilege('authenticated','public.proofport_retention_runs','SELECT'),
  'create_workspace_public_wrapper_is_invoker', coalesce((select not prosecdef from pg_proc where oid='public.proofport_create_workspace(text)'::regprocedure),false),
  'requirement_review_public_wrapper_is_invoker', coalesce((select not prosecdef from pg_proc where oid='public.proofport_set_requirement_review(uuid,text,text,text)'::regprocedure),false),
  'create_workspace_private_helper_is_definer', coalesce((select prosecdef from pg_proc where oid='proofport_rpc.proofport_create_workspace_impl(text)'::regprocedure),false),
  'requirement_review_private_helper_is_definer', coalesce((select prosecdef from pg_proc where oid='proofport_rpc.proofport_set_requirement_review_impl(uuid,text,text,text)'::regprocedure),false),
  'create_workspace_anon_denied', not has_function_privilege('anon','public.proofport_create_workspace(text)','EXECUTE'),
  'requirement_review_anon_denied', not has_function_privilege('anon','public.proofport_set_requirement_review(uuid,text,text,text)','EXECUTE'),
  'payment_creator_anonymized_on_delete', exists (
    select 1 from pg_constraint where conname='proofport_payment_attempts_created_by_fkey'
      and pg_get_constraintdef(oid) ilike '%ON DELETE SET NULL%'
  ),
  'passport_issuer_anonymized_on_delete', exists (
    select 1 from pg_constraint where conname='proofport_vendor_passports_created_by_fkey'
      and pg_get_constraintdef(oid) ilike '%ON DELETE SET NULL%'
  ),
  'review_actor_anonymized_on_delete', exists (
    select 1 from pg_constraint where conname='proofport_requirement_review_events_actor_id_fkey'
      and pg_get_constraintdef(oid) ilike '%ON DELETE SET NULL%'
  )
) as proofport_security_privacy_catalog_results;
