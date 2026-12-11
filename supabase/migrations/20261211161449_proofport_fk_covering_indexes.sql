-- Add covering indexes for ProofPort foreign keys reported by Supabase's
-- unindexed_foreign_keys advisor. No Commerce objects are modified.
create index if not exists proofport_ai_usage_user_id_idx
  on public.proofport_ai_usage (user_id);

create index if not exists proofport_payment_attempts_created_by_idx
  on public.proofport_payment_attempts (created_by);

create index if not exists proofport_payment_attempts_plan_key_idx
  on public.proofport_payment_attempts (plan_key);
