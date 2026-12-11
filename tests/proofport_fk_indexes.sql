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
  ),
  'requirement_review_events_actor_id_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_requirement_review_events'
      and indexname='proofport_requirement_review_events_actor_id_idx'
  ),
  'requirement_reviews_requirement_id_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_requirement_reviews'
      and indexname='proofport_requirement_reviews_requirement_id_idx'
  ),
  'requirement_reviews_reviewed_by_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_requirement_reviews'
      and indexname='proofport_requirement_reviews_reviewed_by_idx'
  )
) as proofport_fk_index_checks;
