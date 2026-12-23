-- Read-only verification after applying 20261222000000_report_lookup_images_announcements.sql.
-- Run in Supabase SQL Editor on the exact project used by the deployed app.

-- 1) Anonymous users must not be able to read reports; they may submit only the intended columns.
select
  has_table_privilege('anon', 'public.reports', 'SELECT') as anon_can_select_reports,
  has_column_privilege('anon', 'public.reports', 'report_code', 'INSERT') as anon_can_insert_report_code,
  has_column_privilege('anon', 'public.reports', 'lookup_secret_hash', 'INSERT') as anon_can_insert_lookup_hash;

-- 2) Confirm the report lookup RPC is SECURITY DEFINER and has a narrow result signature.
select
  n.nspname as schema_name,
  p.proname as function_name,
  p.prosecdef as security_definer,
  pg_get_function_result(p.oid) as result_signature,
  p.proacl as explicit_acl
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'lookup_report_status';

-- 3) The image bucket must be private and limited to 5 MiB and approved image MIME types.
select id, public, file_size_limit, allowed_mime_types
from storage.buckets
where id = 'report-images';

-- 4) Inspect report, storage, and announcement policies.
select schemaname, tablename, policyname, roles, cmd, qual, with_check
from pg_policies
where (schemaname = 'public' and tablename in ('reports', 'public_announcements'))
   or (schemaname = 'storage' and tablename = 'objects')
order by schemaname, tablename, policyname;

-- 5) RLS must be enabled for the public notice board.
select
  c.relname as table_name,
  c.relrowsecurity as rls_enabled
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname = 'public_announcements';
