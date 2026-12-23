-- Minimal per-database Supabase Auth/pgcrypto bootstrap for isolated restore targets.
-- Roles are cluster-wide and are created by the CI database bootstrap, not here.
-- Storage is platform-managed and excluded from the restore scope. Keep only a
-- minimal relation for legacy helper-function definitions; this is not a Storage backup.
create schema if not exists storage;
create table if not exists storage.objects (
  id uuid,
  bucket_id text,
  name text
);

-- pg_restore with schema filters does not recreate the selected private schema namespace.
create schema if not exists ninh_xa_internal;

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

-- Restore the extension namespace used by workflow RPCs, without restoring
-- platform-managed schemas or their data from the snapshot.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
grant usage on schema extensions to anon, authenticated, service_role;

-- pg_dump archives the private-schema functions but not its CREATE SCHEMA entry.
create schema if not exists ninh_xa_internal;
