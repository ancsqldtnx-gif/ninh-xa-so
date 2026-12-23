-- Minimal per-database Supabase Auth/pgcrypto bootstrap for isolated restore targets.
-- Roles are cluster-wide and are created by the CI database bootstrap, not here.
-- Storage is managed by the Supabase platform and intentionally excluded from
-- these application/Auth restore snapshots. A minimal relation is needed so
-- pg_restore --clean can remove storage.objects policies recorded as dependencies.
create schema if not exists storage;
create table if not exists storage.objects (
  id uuid,
  bucket_id text,
  name text
);

create schema if not exists auth;
create table if not exists auth.users (
  id uuid primary key
);
-- Synthetic principals referenced by the isolated workflow fixture data.
insert into auth.users(id) values
 ('11111111-1111-4111-8111-111111111111'),
 ('22222222-2222-4222-8222-222222222222'),
 ('33333333-3333-4333-8333-333333333333'),
 ('44444444-4444-4444-8444-444444444444'),
 ('55555555-5555-4555-8555-555555555555'),
 ('66666666-6666-4666-8666-666666666666')
on conflict (id) do nothing;
create or replace function auth.uid()
returns uuid
language sql
stable
set search_path = ''
as $fn$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$fn$;
grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated, service_role;

create schema if not exists ninh_xa_internal;
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
grant usage on schema extensions to anon, authenticated, service_role;

-- Minimal helper stubs allow policy definitions to be restored when Supabase-managed
-- schemas/functions are absent from a portable pg_dump. Real definitions from the dump
-- replace these stubs when present.
create schema if not exists ninh_xa_internal;
create or replace function ninh_xa_internal.current_user_is_admin()
returns boolean language sql stable set search_path = ''
as $fn$ select false; $fn$;
create or replace function ninh_xa_internal.report_image_upload_allowed(text,text)
returns boolean language sql stable set search_path = ''
as $fn$ select false; $fn$;
create or replace function ninh_xa_internal.can_view_workflow_report(uuid)
returns boolean language sql stable set search_path = ''
as $fn$ select false; $fn$;
grant usage on schema ninh_xa_internal to anon, authenticated, service_role;
grant execute on function ninh_xa_internal.current_user_is_admin() to anon, authenticated, service_role;
grant execute on function ninh_xa_internal.report_image_upload_allowed(text,text) to anon, authenticated, service_role;
grant execute on function ninh_xa_internal.can_view_workflow_report(uuid) to authenticated, service_role;
