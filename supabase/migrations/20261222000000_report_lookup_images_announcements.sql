-- Add secure report lookup, private report images, and moderated public notices.
-- Apply only to the Supabase project actually used by this deployment after confirming its project ref.

alter table public.reports
  add column if not exists lookup_secret_hash text;

alter table public.reports
  drop constraint if exists reports_lookup_secret_hash_format;
alter table public.reports
  add constraint reports_lookup_secret_hash_format
  check (lookup_secret_hash is null or lookup_secret_hash ~ '^[a-f0-9]{64}$');

drop policy if exists "public can submit a report" on public.reports;
-- Null hashes are temporarily accepted for backward compatibility with an older cached frontend during rollout.
-- The new frontend always supplies a SHA-256 hash; legacy submissions cannot use online lookup.
create policy "public can submit a report"
on public.reports for insert
to anon, authenticated
with check (
  status = 'received'
  and char_length(description) between 15 and 3000
  and char_length(location_text) between 3 and 500
  and (lookup_secret_hash is null or lookup_secret_hash ~ '^[a-f0-9]{64}

-- A deliberately narrow lookup endpoint. It returns status metadata only;
-- reporter contact, description, location, and image paths are never returned.
create or replace function public.lookup_report_status(
  p_report_code text,
  p_secret_hash text
)
returns table(report_code text, status text, updated_at timestamptz)
language sql
security definer
set search_path = ''
as $$
  select r.report_code, r.status, r.updated_at
  from public.reports as r
  where r.report_code = upper(btrim(p_report_code))
    and r.lookup_secret_hash = lower(btrim(p_secret_hash))
  limit 1;
$$;

revoke all on function public.lookup_report_status(text, text) from public, anon, authenticated;
grant execute on function public.lookup_report_status(text, text) to anon, authenticated;
comment on function public.lookup_report_status(text, text) is
  'Public status-only lookup requiring a high-entropy secret hash; never returns report content or reporter data.';

-- Restrict anonymous inserts to citizen-supplied fields; status and timestamps stay database-controlled.
revoke insert on public.reports from anon;
grant insert (report_code, lookup_secret_hash, category, description, location_text, contact)
on public.reports to anon;

-- Private helper used only by Storage RLS. It locks the report row so concurrent
-- uploads cannot bypass the server-side five-image limit for the same report.
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to anon, authenticated;

create or replace function private.report_image_upload_allowed(p_code text, p_secret_hash text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  image_count bigint;
begin
  perform 1
  from public.reports r
  where r.report_code = p_code
    and r.lookup_secret_hash = p_secret_hash
  for update;

  if not found then
    return false;
  end if;

  select count(*) into image_count
  from storage.objects o
  where o.bucket_id = 'report-images'
    and split_part(o.name, '/', 1) = p_code;

  return image_count < 5;
end;
$$;

revoke all on function private.report_image_upload_allowed(text, text) from public, anon, authenticated;
grant execute on function private.report_image_upload_allowed(text, text) to anon, authenticated;

-- Private image bucket: no public reads, max 5 MiB per image.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'report-images',
  'report-images',
  false,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "citizens upload images for existing reports" on storage.objects;
create policy "citizens upload images for existing reports"
on storage.objects for insert
to anon, authenticated
with check (
  bucket_id = 'report-images'
  and array_length(storage.foldername(name), 1) = 2
  and private.report_image_upload_allowed((storage.foldername(name))[1], (storage.foldername(name))[2])
);

drop policy if exists "admins can read report images" on storage.objects;
create policy "admins can read report images"
on storage.objects for select
to authenticated
using (
  bucket_id = 'report-images'
  and exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

grant delete on storage.objects to authenticated;

drop policy if exists "admins can delete report images" on storage.objects;
create policy "admins can delete report images"
on storage.objects for delete
to authenticated
using (
  bucket_id = 'report-images'
  and exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

-- Separate public notice board. A notice is private until an admin publishes it.
create table if not exists public.public_announcements (
  id uuid primary key default gen_random_uuid(),
  category text not null default 'Thông báo'
    check (char_length(category) between 1 and 60),
  title text not null check (char_length(btrim(title)) between 3 and 180),
  content text not null check (char_length(btrim(content)) between 3 and 5000),
  is_published boolean not null default false,
  created_by uuid null references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  published_at timestamptz null
);

alter table public.public_announcements enable row level security;
revoke all on public.public_announcements from anon, authenticated;
grant select on public.public_announcements to anon, authenticated;
grant insert, update, delete on public.public_announcements to authenticated;

drop policy if exists "public can read published announcements" on public.public_announcements;
create policy "public can read published announcements"
on public.public_announcements for select
to anon, authenticated
using (
  is_published = true
  or exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

drop policy if exists "admins can create announcements" on public.public_announcements;
create policy "admins can create announcements"
on public.public_announcements for insert
to authenticated
with check (
  exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "admins can update announcements" on public.public_announcements;
create policy "admins can update announcements"
on public.public_announcements for update
to authenticated
using (
  exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
)
with check (
  exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

drop policy if exists "admins can delete announcements" on public.public_announcements;
create policy "admins can delete announcements"
on public.public_announcements for delete
to authenticated
using (
  exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

drop trigger if exists public_announcements_set_updated_at on public.public_announcements;
create trigger public_announcements_set_updated_at
before update on public.public_announcements
for each row execute function public.set_updated_at();

create index if not exists public_announcements_published_created_idx
on public.public_announcements (published_at desc, created_at desc)
where is_published = true;

)
);

-- A deliberately narrow lookup endpoint. It returns status metadata only;
-- reporter contact, description, location, and image paths are never returned.
create or replace function public.lookup_report_status(
  p_report_code text,
  p_secret_hash text
)
returns table(report_code text, status text, updated_at timestamptz)
language sql
security definer
set search_path = ''
as $$
  select r.report_code, r.status, r.updated_at
  from public.reports as r
  where r.report_code = upper(btrim(p_report_code))
    and r.lookup_secret_hash = lower(btrim(p_secret_hash))
  limit 1;
$$;

revoke all on function public.lookup_report_status(text, text) from public, anon, authenticated;
grant execute on function public.lookup_report_status(text, text) to anon, authenticated;
comment on function public.lookup_report_status(text, text) is
  'Public status-only lookup requiring a high-entropy secret hash; never returns report content or reporter data.';

-- Restrict anonymous inserts to citizen-supplied fields; status and timestamps stay database-controlled.
revoke insert on public.reports from anon;
grant insert (report_code, lookup_secret_hash, category, description, location_text, contact)
on public.reports to anon;

-- Private helper used only by Storage RLS. It locks the report row so concurrent
-- uploads cannot bypass the server-side five-image limit for the same report.
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to anon, authenticated;

create or replace function private.report_image_upload_allowed(p_code text, p_secret_hash text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  image_count bigint;
begin
  perform 1
  from public.reports r
  where r.report_code = p_code
    and r.lookup_secret_hash = p_secret_hash
  for update;

  if not found then
    return false;
  end if;

  select count(*) into image_count
  from storage.objects o
  where o.bucket_id = 'report-images'
    and split_part(o.name, '/', 1) = p_code;

  return image_count < 5;
end;
$$;

revoke all on function private.report_image_upload_allowed(text, text) from public, anon, authenticated;
grant execute on function private.report_image_upload_allowed(text, text) to anon, authenticated;

-- Private image bucket: no public reads, max 5 MiB per image.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'report-images',
  'report-images',
  false,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "citizens upload images for existing reports" on storage.objects;
create policy "citizens upload images for existing reports"
on storage.objects for insert
to anon, authenticated
with check (
  bucket_id = 'report-images'
  and array_length(storage.foldername(name), 1) = 2
  and private.report_image_upload_allowed((storage.foldername(name))[1], (storage.foldername(name))[2])
);

drop policy if exists "admins can read report images" on storage.objects;
create policy "admins can read report images"
on storage.objects for select
to authenticated
using (
  bucket_id = 'report-images'
  and exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

grant delete on storage.objects to authenticated;

drop policy if exists "admins can delete report images" on storage.objects;
create policy "admins can delete report images"
on storage.objects for delete
to authenticated
using (
  bucket_id = 'report-images'
  and exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

-- Separate public notice board. A notice is private until an admin publishes it.
create table if not exists public.public_announcements (
  id uuid primary key default gen_random_uuid(),
  category text not null default 'Thông báo'
    check (char_length(category) between 1 and 60),
  title text not null check (char_length(btrim(title)) between 3 and 180),
  content text not null check (char_length(btrim(content)) between 3 and 5000),
  is_published boolean not null default false,
  created_by uuid null references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  published_at timestamptz null
);

alter table public.public_announcements enable row level security;
revoke all on public.public_announcements from anon, authenticated;
grant select on public.public_announcements to anon, authenticated;
grant insert, update, delete on public.public_announcements to authenticated;

drop policy if exists "public can read published announcements" on public.public_announcements;
create policy "public can read published announcements"
on public.public_announcements for select
to anon, authenticated
using (
  is_published = true
  or exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

drop policy if exists "admins can create announcements" on public.public_announcements;
create policy "admins can create announcements"
on public.public_announcements for insert
to authenticated
with check (
  exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "admins can update announcements" on public.public_announcements;
create policy "admins can update announcements"
on public.public_announcements for update
to authenticated
using (
  exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
)
with check (
  exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

drop policy if exists "admins can delete announcements" on public.public_announcements;
create policy "admins can delete announcements"
on public.public_announcements for delete
to authenticated
using (
  exists (
    select 1 from public.admin_members m
    where m.user_id = (select auth.uid())
  )
);

drop trigger if exists public_announcements_set_updated_at on public.public_announcements;
create trigger public_announcements_set_updated_at
before update on public.public_announcements
for each row execute function public.set_updated_at();

create index if not exists public_announcements_published_created_idx
on public.public_announcements (published_at desc, created_at desc)
where is_published = true;

