-- Expand ProofPort business profiles without replacing existing supplier data.
-- All additions are nullable-safe for existing workspaces and stay in ProofPort's
-- established supplier_profiles table only.
alter table public.supplier_profiles
  add column if not exists legal_name text not null default '',
  add column if not exists industry_category text not null default '',
  add column if not exists state text not null default '',
  add column if not exists city text not null default '',
  add column if not exists street_address text not null default '',
  add column if not exists contact_email text not null default '',
  add column if not exists telephone text not null default '',
  add column if not exists website text not null default '',
  add column if not exists identification_details text not null default '',
  add column if not exists logo_storage_path text not null default '';
