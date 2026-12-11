-- Read-only checks for the three ProofPort foreign-key covering indexes.
select jsonb_build_object(
  'ai_usage_user_id_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_ai_usage' and indexname='proofport_ai_usage_user_id_idx'
  ),
  'payment_attempts_created_by_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_payment_attempts' and indexname='proofport_payment_attempts_created_by_idx'
  ),
  'payment_attempts_plan_key_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_payment_attempts' and indexname='proofport_payment_attempts_plan_key_idx'
  )
) as proofport_fk_index_checks;
