-- Read-only column presence checks for the expanded ProofPort profile.
select jsonb_object_agg(column_name, data_type) as expanded_profile_columns
from information_schema.columns
where table_schema='public' and table_name='supplier_profiles'
  and column_name in ('legal_name','industry_category','state','city','street_address',
    'contact_email','telephone','website','identification_details','logo_storage_path');
