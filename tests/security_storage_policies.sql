-- Catalog and RLS security regression checks for ProofPort.
-- This test is read-only and does not alter Storage objects or commerce tables.
select jsonb_build_object(
  'private_bucket', coalesce((select public = false from storage.buckets where id='proofport-documents'),false),
  'ten_mb_limit', coalesce((select file_size_limit = 10485760 from storage.buckets where id='proofport-documents'),false),
  'allowed_mime_types_limited', coalesce((select cardinality(allowed_mime_types)=6 from storage.buckets where id='proofport-documents'),false),
  'storage_select_policy_scoped_to_member', exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_documents_read_member' and cmd='SELECT'
      and qual like '%workspace_members%'
  ),
  'storage_insert_policy_scoped_to_editor_roles', exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_documents_insert_editor' and cmd='INSERT'
      and with_check like '%owner%admin%member%'
  ),
  'storage_delete_policy_owner_admin_only', exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_documents_delete_admin' and cmd='DELETE'
      and qual like '%owner%admin%'
  ),
  'subscription_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_subscriptions'::regclass),
  'payment_attempt_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_payment_attempts'::regclass),
  'webhook_event_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_webhook_events'::regclass),
  'webhook_ledger_explicit_client_deny_policy', exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='proofport_webhook_events'
      and policyname='proofport_webhook_events_deny_clients' and cmd='ALL'
      and qual='false' and with_check='false'
  ),
  'ai_usage_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_ai_usage'::regclass),
  'ai_usage_explicit_client_deny_policy', exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='proofport_ai_usage'
      and policyname='proofport_ai_usage_deny_clients' and cmd='ALL'
      and qual='false' and with_check='false'
  ),
  'authenticated_cannot_read_or_write_ai_usage', not has_table_privilege('authenticated','public.proofport_ai_usage','SELECT')
    and not has_table_privilege('authenticated','public.proofport_ai_usage','INSERT')
    and not has_table_privilege('authenticated','public.proofport_ai_usage','UPDATE')
    and not has_table_privilege('authenticated','public.proofport_ai_usage','DELETE'),
  'only_service_role_can_claim_ai_usage', has_function_privilege('service_role','public.proofport_claim_ai_request(uuid,uuid,integer)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_claim_ai_request(uuid,uuid,integer)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_claim_ai_request(uuid,uuid,integer)','EXECUTE'),
  'authenticated_cannot_write_subscriptions', not has_table_privilege('authenticated','public.proofport_subscriptions','UPDATE')
    and not has_table_privilege('authenticated','public.proofport_subscriptions','INSERT')
    and not has_table_privilege('authenticated','public.proofport_subscriptions','DELETE'),
  'authenticated_cannot_write_payment_attempts', not has_table_privilege('authenticated','public.proofport_payment_attempts','INSERT')
    and not has_table_privilege('authenticated','public.proofport_payment_attempts','UPDATE')
    and not has_table_privilege('authenticated','public.proofport_payment_attempts','DELETE'),
  'authenticated_cannot_read_webhook_payload_ledger', not has_table_privilege('authenticated','public.proofport_webhook_events','SELECT'),
  'only_service_role_can_finalize_payments', has_function_privilege('service_role','public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text)','EXECUTE'),
  'only_service_role_can_record_webhook_events', has_function_privilege('service_role','public.proofport_record_paystack_webhook_event(text,text,text)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_record_paystack_webhook_event(text,text,text)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_record_paystack_webhook_event(text,text,text)','EXECUTE'),
  'only_service_role_can_mark_webhook_retry', has_function_privilege('service_role','public.proofport_mark_paystack_webhook_retry(text,text,integer)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_mark_paystack_webhook_retry(text,text,integer)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_mark_paystack_webhook_retry(text,text,integer)','EXECUTE'),
  'email_delivery_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_notification_deliveries'::regclass),
  'email_delivery_explicit_client_deny_policy', exists (
    select 1 from pg_policies where schemaname='public' and tablename='proofport_notification_deliveries'
      and policyname='proofport_notification_deliveries_deny_clients' and cmd='ALL'
      and qual='false' and with_check='false'
  ),
  'authenticated_cannot_read_or_write_email_queue', not has_table_privilege('authenticated','public.proofport_notification_deliveries','SELECT')
    and not has_table_privilege('authenticated','public.proofport_notification_deliveries','INSERT')
    and not has_table_privilege('authenticated','public.proofport_notification_deliveries','UPDATE')
    and not has_table_privilege('authenticated','public.proofport_notification_deliveries','DELETE'),
  'only_service_role_can_claim_email_queue', has_function_privilege('service_role','public.proofport_claim_notification_email_deliveries(integer,integer)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_claim_notification_email_deliveries(integer,integer)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_claim_notification_email_deliveries(integer,integer)','EXECUTE'),
  'only_service_role_can_mark_email_sent', has_function_privilege('service_role','public.proofport_mark_notification_email_sent(uuid,text)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_mark_notification_email_sent(uuid,text)','EXECUTE'),
  'only_service_role_can_retry_email', has_function_privilege('service_role','public.proofport_mark_notification_email_retry(uuid,text,integer)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_mark_notification_email_retry(uuid,text,integer)','EXECUTE'),
  'only_service_role_can_begin_email_attempt', has_function_privilege('service_role','public.proofport_begin_notification_email_attempt(uuid)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_begin_notification_email_attempt(uuid)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_begin_notification_email_attempt(uuid)','EXECUTE')
) as proofport_security_storage_checks;
