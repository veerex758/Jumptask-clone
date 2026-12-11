-- ProofPort-only, additive checklist completion settings.
-- Defaults preserve current behaviour and existing checklist data.
begin;

alter table public.procurement_checklists
  add column if not exists minimum_completion_percent integer not null default 100,
  add column if not exists include_optional_requirements boolean not null default false,
  add column if not exists allow_expiring_soon boolean not null default false;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'proofport_checklists_minimum_completion_percent_check'
      and conrelid = 'public.procurement_checklists'::regclass
  ) then
    alter table public.procurement_checklists
      add constraint proofport_checklists_minimum_completion_percent_check
      check (minimum_completion_percent between 1 and 100);
  end if;
end
$$;

comment on column public.procurement_checklists.minimum_completion_percent is
  'ProofPort planning threshold from 1 to 100 percent; not a buyer eligibility determination.';
comment on column public.procurement_checklists.include_optional_requirements is
  'Whether optional checklist requirements are included in ProofPort planning progress.';
comment on column public.procurement_checklists.allow_expiring_soon is
  'Whether evidence marked Expiring soon counts in ProofPort planning progress only; it does not change evidence status.';

commit;
