-- Least-privilege repair for ProofPort billing tables.
-- Keep subscription and payment data server-managed; preserve authenticated
-- member reads through existing RLS policies. The public plan catalogue is
-- intentionally readable, but clients must not receive MAINTAIN or other
-- table-management privileges.
begin;

revoke all privileges on table public.proofport_subscriptions
  from public, anon, authenticated;
grant select on table public.proofport_subscriptions to authenticated;

revoke all privileges on table public.proofport_payment_attempts
  from public, anon, authenticated;
grant select on table public.proofport_payment_attempts to authenticated;

revoke all privileges on table public.proofport_plan_catalog
  from public, anon, authenticated;
grant select on table public.proofport_plan_catalog to anon, authenticated;

commit;
