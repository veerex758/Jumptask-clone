-- Add missing indexes for ProofPort requirement-review audit foreign keys.
-- These indexes are additive and touch only ProofPort-owned tables.
begin;

create index if not exists proofport_requirement_review_events_actor_id_idx
  on public.proofport_requirement_review_events (actor_id);

create index if not exists proofport_requirement_reviews_requirement_id_idx
  on public.proofport_requirement_reviews (requirement_id);

create index if not exists proofport_requirement_reviews_reviewed_by_idx
  on public.proofport_requirement_reviews (reviewed_by);

commit;
