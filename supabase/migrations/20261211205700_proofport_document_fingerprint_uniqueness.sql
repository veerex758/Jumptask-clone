-- ProofPort server-enforced document fingerprint uniqueness.
-- Existing rows remain NULL and do not need immediate file re-download/backfill.
begin;

alter table public.documents
  add column if not exists content_sha256 text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname='documents_content_sha256_format_check'
      and conrelid='public.documents'::regclass
  ) then
    alter table public.documents
      add constraint documents_content_sha256_format_check
      check (content_sha256 is null or content_sha256 ~ '^[0-9a-f]{64}$');
  end if;
end
$$;

create unique index if not exists documents_workspace_content_sha256_key
  on public.documents(workspace_id,content_sha256)
  where content_sha256 is not null;

comment on column public.documents.content_sha256 is
  'ProofPort SHA-256 of the current private document bytes. Unique per workspace when populated; NULL is allowed for pre-existing files until inspected.';

commit;
