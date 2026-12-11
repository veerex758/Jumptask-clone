-- ProofPort core: supplier workspace, metadata and tenant-scoped access.
-- Original files live in a private Storage bucket; no public URLs are created.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  display_name text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null default 'My supplier workspace',
  owner_id uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table if not exists public.workspace_members (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'owner' check (role in ('owner','admin','member','viewer')),
  created_at timestamptz not null default now(),
  primary key (workspace_id, user_id)
);
create index if not exists workspace_members_user_id_idx on public.workspace_members(user_id);

create table if not exists public.supplier_profiles (
  id text primary key,
  workspace_id uuid not null unique references public.workspaces(id) on delete cascade,
  business_name text not null default '',
  registration_ref text not null default '',
  offering text not null default '',
  sector text not null default 'Retail & trade',
  country text not null default 'Nigeria',
  currency text not null default 'NGN',
  operating_since date,
  contact text not null default '',
  location text not null default '',
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (id, workspace_id)
);

create table if not exists public.documents (
  id text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  name text not null,
  size_bytes bigint not null check (size_bytes >= 0 and size_bytes <= 10485760),
  mime_type text not null,
  category text not null default 'Other',
  issuer text not null default '',
  issue_date date,
  expiry_date date,
  note text not null default '',
  storage_path text not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, workspace_id)
);
create index if not exists documents_workspace_expiry_idx on public.documents(workspace_id, expiry_date);

create table if not exists public.activity_records (
  id text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  record_type text not null check (record_type in ('income','expense')),
  record_date date not null,
  amount numeric(14,2) not null check (amount > 0),
  category text not null default '',
  counterparty text not null default '',
  description text not null,
  reference text not null default '',
  note text not null default '',
  document_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, workspace_id),
  constraint activity_records_document_workspace_fk
    foreign key (document_id, workspace_id)
    references public.documents(id, workspace_id) on delete set null (document_id)
);
create index if not exists activity_records_workspace_date_idx on public.activity_records(workspace_id, record_date desc);

create table if not exists public.procurement_checklists (
  id text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  buyer text not null,
  opportunity text not null,
  deadline date,
  reviewed_on date not null,
  source text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, workspace_id)
);
create index if not exists procurement_checklists_workspace_created_idx on public.procurement_checklists(workspace_id, created_at desc);

create table if not exists public.procurement_requirements (
  id text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  checklist_id text not null,
  label text not null,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  unique (id, workspace_id),
  constraint procurement_requirements_checklist_workspace_fk
    foreign key (checklist_id, workspace_id)
    references public.procurement_checklists(id, workspace_id) on delete cascade
);
create index if not exists procurement_requirements_checklist_idx on public.procurement_requirements(workspace_id, checklist_id, sort_order);

create table if not exists public.checklist_requirement_documents (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  requirement_id text not null,
  document_id text not null,
  created_at timestamptz not null default now(),
  primary key (requirement_id),
  constraint checklist_map_requirement_workspace_fk
    foreign key (requirement_id, workspace_id)
    references public.procurement_requirements(id, workspace_id) on delete cascade,
  constraint checklist_map_document_workspace_fk
    foreign key (document_id, workspace_id)
    references public.documents(id, workspace_id) on delete cascade
);

-- Every exposed application table is protected by RLS. Membership is the tenant boundary.
alter table public.profiles enable row level security;
alter table public.workspaces enable row level security;
alter table public.workspace_members enable row level security;
alter table public.supplier_profiles enable row level security;
alter table public.documents enable row level security;
alter table public.activity_records enable row level security;
alter table public.procurement_checklists enable row level security;
alter table public.procurement_requirements enable row level security;
alter table public.checklist_requirement_documents enable row level security;

create policy profiles_read_self on public.profiles for select to authenticated using (id = (select auth.uid()));
create policy profiles_update_self on public.profiles for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));
create policy workspaces_read_member on public.workspaces for select to authenticated
  using (exists (select 1 from public.workspace_members wm where wm.workspace_id = id and wm.user_id = (select auth.uid())));
create policy workspace_members_read_self on public.workspace_members for select to authenticated
  using (user_id = (select auth.uid()));

create policy supplier_profiles_workspace_access on public.supplier_profiles for all to authenticated
  using (exists (select 1 from public.workspace_members wm where wm.workspace_id = supplier_profiles.workspace_id and wm.user_id = (select auth.uid())))
  with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = supplier_profiles.workspace_id and wm.user_id = (select auth.uid())));
create policy documents_workspace_access on public.documents for all to authenticated
  using (exists (select 1 from public.workspace_members wm where wm.workspace_id = documents.workspace_id and wm.user_id = (select auth.uid())))
  with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = documents.workspace_id and wm.user_id = (select auth.uid())));
create policy activity_records_workspace_access on public.activity_records for all to authenticated
  using (exists (select 1 from public.workspace_members wm where wm.workspace_id = activity_records.workspace_id and wm.user_id = (select auth.uid())))
  with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = activity_records.workspace_id and wm.user_id = (select auth.uid())));
create policy procurement_checklists_workspace_access on public.procurement_checklists for all to authenticated
  using (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_checklists.workspace_id and wm.user_id = (select auth.uid())))
  with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_checklists.workspace_id and wm.user_id = (select auth.uid())));
create policy procurement_requirements_workspace_access on public.procurement_requirements for all to authenticated
  using (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_requirements.workspace_id and wm.user_id = (select auth.uid())))
  with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_requirements.workspace_id and wm.user_id = (select auth.uid())));
create policy checklist_requirement_documents_workspace_access on public.checklist_requirement_documents for all to authenticated
  using (exists (select 1 from public.workspace_members wm where wm.workspace_id = checklist_requirement_documents.workspace_id and wm.user_id = (select auth.uid())))
  with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = checklist_requirement_documents.workspace_id and wm.user_id = (select auth.uid())));

-- The signup trigger provisions exactly one starter workspace and owner membership.
create or replace function public.handle_new_proofport_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  new_workspace_id uuid;
  display_label text;
begin
  display_label := coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''), split_part(coalesce(new.email, 'supplier'), '@', 1));
  insert into public.profiles (id, email, display_name)
  values (new.id, new.email, display_label)
  on conflict (id) do update set email = excluded.email;
  insert into public.workspaces (name, owner_id)
  values (left(display_label, 100) || ' workspace', new.id)
  returning id into new_workspace_id;
  insert into public.workspace_members (workspace_id, user_id, role)
  values (new_workspace_id, new.id, 'owner');
  return new;
end;
$$;
revoke all on function public.handle_new_proofport_user() from public, anon, authenticated;
drop trigger if exists on_auth_user_created_proofport on auth.users;
create trigger on_auth_user_created_proofport
  after insert on auth.users
  for each row execute function public.handle_new_proofport_user();

-- Explicit Data API grants: table reachability is separate from row-level authorization.
grant usage on schema public to authenticated;
grant select, update on public.profiles to authenticated;
grant select on public.workspaces, public.workspace_members to authenticated;
grant select, insert, update, delete on
  public.supplier_profiles,
  public.documents,
  public.activity_records,
  public.procurement_checklists,
  public.procurement_requirements,
  public.checklist_requirement_documents
  to authenticated;

-- A private bucket with conservative accepted types and upload limits.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'proofport-documents',
  'proofport-documents',
  false,
  10485760,
  array['application/pdf','image/jpeg','image/png','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','text/csv']
)
on conflict (id) do nothing;

create policy proofport_documents_read_member on storage.objects
  for select to authenticated
  using (
    bucket_id = 'proofport-documents'
    and exists (
      select 1 from public.workspace_members wm
      where wm.workspace_id::text = (storage.foldername(name))[1]
        and wm.user_id = (select auth.uid())
    )
  );
create policy proofport_documents_insert_member on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'proofport-documents'
    and exists (
      select 1 from public.workspace_members wm
      where wm.workspace_id::text = (storage.foldername(name))[1]
        and wm.user_id = (select auth.uid())
    )
  );
create policy proofport_documents_delete_member on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'proofport-documents'
    and exists (
      select 1 from public.workspace_members wm
      where wm.workspace_id::text = (storage.foldername(name))[1]
        and wm.user_id = (select auth.uid())
    )
  );