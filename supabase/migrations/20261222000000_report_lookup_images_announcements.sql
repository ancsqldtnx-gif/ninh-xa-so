-- NINH XA SO: status-only lookup, private attachments and moderated public announcements.
-- Apply ONLY to the Supabase project actually used by the deployed app, after confirming its project ref.
-- Existing reports remain intact. Old rows have NULL lookup_secret_hash and cannot use online lookup.

alter table public.reports
  add column if not exists lookup_secret_hash text;

alter table public.reports
  drop constraint if exists reports_lookup_secret_hash_format;
alter table public.reports
  add constraint reports_lookup_secret_hash_format
  check (lookup_secret_hash is null or lookup_secret_hash ~ '^[a-f0-9]{64}$');

-- Keep backward compatibility for an older cached frontend during rollout.
drop policy if exists "public can submit a report" on public.reports;
create policy "public can submit a report"
on public.reports for insert
to anon, authenticated
with check (
  status = 'received'
  and char_length(description) between 15 and 3000
  and char_length(location_text) between 3 and 500
  and (lookup_secret_hash is null or lookup_secret_hash ~ '^[a-f0-9]{64}

-- Restrict public writes to citizen-supplied fields; timestamps and status stay database-controlled.
revoke all on public.reports from anon, authenticated;
grant select on public.reports to authenticated;
grant insert (report_code, lookup_secret_hash, category, description, location_text, contact)
on public.reports to anon, authenticated;
-- Admin UI only changes status; do not grant broad UPDATE on report content or identifiers.
grant update (status) on public.reports to authenticated;

-- Private helper schema is not intended to be exposed through the public API.
create schema if not exists ninh_xa_internal;
revoke all on schema ninh_xa_internal from public, anon, authenticated;
grant usage on schema ninh_xa_internal to anon, authenticated;

-- Safe membership predicate for RLS policies. It avoids requiring anon to SELECT admin_members.
create or replace function ninh_xa_internal.current_user_is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.admin_members as m
    where m.user_id = (select auth.uid())
  );
$$;

revoke all on function ninh_xa_internal.current_user_is_admin() from public, anon, authenticated;
grant execute on function ninh_xa_internal.current_user_is_admin() to anon, authenticated;

-- Restrictive policies fence stale permissive policies left by earlier deployments.
drop policy if exists "restrict report reads to admins" on public.reports;
create policy "restrict report reads to admins"
on public.reports as restrictive for select
to anon, authenticated
using (ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict report updates to admins" on public.reports;
create policy "restrict report updates to admins"
on public.reports as restrictive for update
to anon, authenticated
using (ninh_xa_internal.current_user_is_admin())
with check (ninh_xa_internal.current_user_is_admin());

-- Restrictive policies are a safety fence: a forgotten permissive policy from an
-- older deployment must not make private reports readable or writable by non-admins.
drop policy if exists "restrict report reads to admins" on public.reports;
create policy "restrict report reads to admins"
on public.reports as restrictive for select
to anon, authenticated
using (ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict report updates to admins" on public.reports;
create policy "restrict report updates to admins"
on public.reports as restrictive for update
to anon, authenticated
using (ninh_xa_internal.current_user_is_admin())
with check (ninh_xa_internal.current_user_is_admin());

-- Return status metadata only, and only when the high-entropy secret hash matches.
create or replace function public.lookup_report_status(p_report_code text, p_secret_hash text)
returns table(report_code text, status text, updated_at timestamptz)
language sql
stable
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

-- Serialize uploads for a report and enforce a maximum of five private image objects.
create or replace function ninh_xa_internal.report_image_upload_allowed(p_code text, p_secret_hash text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  image_count bigint;
begin
  perform 1
  from public.reports as r
  where r.report_code = p_code
    and r.lookup_secret_hash = p_secret_hash
  for update;

  if not found then
    return false;
  end if;

  select count(*) into image_count
  from storage.objects as o
  where o.bucket_id = 'report-images'
    and split_part(o.name, '/', 1) = p_code;

  return image_count < 5;
end;
$$;

revoke all on function ninh_xa_internal.report_image_upload_allowed(text, text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.report_image_upload_allowed(text, text) to anon, authenticated;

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
  and ninh_xa_internal.report_image_upload_allowed(
    (storage.foldername(name))[1],
    (storage.foldername(name))[2]
  )
);

drop policy if exists "admins can read report images" on storage.objects;
create policy "admins can read report images"
on storage.objects for select
to authenticated
using (
  bucket_id = 'report-images'
  and ninh_xa_internal.current_user_is_admin()
);

drop policy if exists "admins can delete report images" on storage.objects;
create policy "admins can delete report images"
on storage.objects for delete
to authenticated
using (
  bucket_id = 'report-images'
  and ninh_xa_internal.current_user_is_admin()
);

drop policy if exists "restrict report image reads" on storage.objects;
create policy "restrict report image reads"
on storage.objects as restrictive for select
to anon, authenticated
using (bucket_id <> 'report-images' or ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict report image uploads" on storage.objects;
create policy "restrict report image uploads"
on storage.objects as restrictive for insert
to anon, authenticated
with check (
  bucket_id <> 'report-images'
  or (
    array_length(storage.foldername(name), 1) = 2
    and ninh_xa_internal.report_image_upload_allowed(
      (storage.foldername(name))[1],
      (storage.foldername(name))[2]
    )
  )
);

drop policy if exists "restrict report image updates" on storage.objects;
create policy "restrict report image updates"
on storage.objects as restrictive for update
to anon, authenticated
using (bucket_id <> 'report-images' or ninh_xa_internal.current_user_is_admin())
with check (bucket_id <> 'report-images' or ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict report image deletes" on storage.objects;
create policy "restrict report image deletes"
on storage.objects as restrictive for delete
to anon, authenticated
using (bucket_id <> 'report-images' or ninh_xa_internal.current_user_is_admin());

-- Restrictive Storage policies prevent older permissive bucket policies from
-- bypassing the report-code + secret check or exposing private attachments.
drop policy if exists "restrict report image reads" on storage.objects;
create policy "restrict report image reads"
on storage.objects as restrictive for select
to anon, authenticated
using (bucket_id <> 'report-images' or ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict report image uploads" on storage.objects;
create policy "restrict report image uploads"
on storage.objects as restrictive for insert
to anon, authenticated
with check (
  bucket_id <> 'report-images'
  or (
    array_length(storage.foldername(name), 1) = 2
    and ninh_xa_internal.report_image_upload_allowed(
      (storage.foldername(name))[1],
      (storage.foldername(name))[2]
    )
  )
);

drop policy if exists "restrict report image updates" on storage.objects;
create policy "restrict report image updates"
on storage.objects as restrictive for update
to anon, authenticated
using (bucket_id <> 'report-images' or ninh_xa_internal.current_user_is_admin())
with check (bucket_id <> 'report-images' or ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict report image deletes" on storage.objects;
create policy "restrict report image deletes"
on storage.objects as restrictive for delete
to anon, authenticated
using (bucket_id <> 'report-images' or ninh_xa_internal.current_user_is_admin());

-- Draft announcements remain private; only published notices are public.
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
grant select (id, category, title, content, is_published, created_at, updated_at, published_at)
on public.public_announcements to anon, authenticated;
grant insert, update, delete on public.public_announcements to authenticated;

drop policy if exists "public can read published announcements" on public.public_announcements;
create policy "public can read published announcements"
on public.public_announcements for select
to anon, authenticated
using (
  is_published = true
  or ninh_xa_internal.current_user_is_admin()
);

drop policy if exists "admins can create announcements" on public.public_announcements;
create policy "admins can create announcements"
on public.public_announcements for insert
to authenticated
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "admins can update announcements" on public.public_announcements;
create policy "admins can update announcements"
on public.public_announcements for update
to authenticated
using (ninh_xa_internal.current_user_is_admin())
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "admins can delete announcements" on public.public_announcements;
create policy "admins can delete announcements"
on public.public_announcements for delete
to authenticated
using (ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict announcement reads" on public.public_announcements;
create policy "restrict announcement reads"
on public.public_announcements as restrictive for select
to anon, authenticated
using (is_published = true or ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict announcement inserts" on public.public_announcements;
create policy "restrict announcement inserts"
on public.public_announcements as restrictive for insert
to authenticated
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "restrict announcement updates" on public.public_announcements;
create policy "restrict announcement updates"
on public.public_announcements as restrictive for update
to authenticated
using (ninh_xa_internal.current_user_is_admin())
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "restrict announcement deletes" on public.public_announcements;
create policy "restrict announcement deletes"
on public.public_announcements as restrictive for delete
to authenticated
using (ninh_xa_internal.current_user_is_admin());

-- Fence any stale permissive policies on this table as well.
drop policy if exists "restrict announcement reads" on public.public_announcements;
create policy "restrict announcement reads"
on public.public_announcements as restrictive for select
to anon, authenticated
using (is_published = true or ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict announcement inserts" on public.public_announcements;
create policy "restrict announcement inserts"
on public.public_announcements as restrictive for insert
to authenticated
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "restrict announcement updates" on public.public_announcements;
create policy "restrict announcement updates"
on public.public_announcements as restrictive for update
to authenticated
using (ninh_xa_internal.current_user_is_admin())
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "restrict announcement deletes" on public.public_announcements;
create policy "restrict announcement deletes"
on public.public_announcements as restrictive for delete
to authenticated
using (ninh_xa_internal.current_user_is_admin());

drop trigger if exists public_announcements_set_updated_at on public.public_announcements;
create trigger public_announcements_set_updated_at
before update on public.public_announcements
for each row execute function public.set_updated_at();

-- Enforce re-review at the database layer: changing public-facing text always unpublishes it.
create or replace function ninh_xa_internal.unpublish_announcement_on_content_change()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.category is distinct from old.category
    or new.title is distinct from old.title
    or new.content is distinct from old.content then
    new.is_published := false;
    new.published_at := null;
  end if;
  return new;
end;
$function$;

revoke all on function ninh_xa_internal.unpublish_announcement_on_content_change() from public, anon, authenticated;

drop trigger if exists public_announcements_unpublish_on_content_change on public.public_announcements;
create trigger public_announcements_unpublish_on_content_change
before update on public.public_announcements
for each row execute function ninh_xa_internal.unpublish_announcement_on_content_change();

create index if not exists public_announcements_published_created_idx
on public.public_announcements (published_at desc, created_at desc)
where is_published = true;
)
);

-- Restrictive policies are a safety fence: a forgotten permissive policy from an
-- older deployment must not make private reports readable or writable by non-admins.
drop policy if exists "restrict report inserts to valid citizen fields" on public.reports;
create policy "restrict report inserts to valid citizen fields"
on public.reports as restrictive for insert
to anon, authenticated
with check (
  status = 'received'
  and char_length(description) between 15 and 3000
  and char_length(location_text) between 3 and 500
  and (lookup_secret_hash is null or lookup_secret_hash ~ '^[a-f0-9]{64}

-- Restrict public writes to citizen-supplied fields; timestamps and status stay database-controlled.
revoke insert, update on public.reports from anon, authenticated;
grant insert (report_code, lookup_secret_hash, category, description, location_text, contact)
on public.reports to anon, authenticated;
-- Admin UI only changes status; do not grant broad UPDATE on report content or identifiers.
grant update (status) on public.reports to authenticated;

-- Private helper schema is not intended to be exposed through the public API.
create schema if not exists ninh_xa_internal;
revoke all on schema ninh_xa_internal from public, anon, authenticated;
grant usage on schema ninh_xa_internal to anon, authenticated;

-- Safe membership predicate for RLS policies. It avoids requiring anon to SELECT admin_members.
create or replace function ninh_xa_internal.current_user_is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.admin_members as m
    where m.user_id = (select auth.uid())
  );
$$;

revoke all on function ninh_xa_internal.current_user_is_admin() from public, anon, authenticated;
grant execute on function ninh_xa_internal.current_user_is_admin() to anon, authenticated;

-- Return status metadata only, and only when the high-entropy secret hash matches.
create or replace function public.lookup_report_status(p_report_code text, p_secret_hash text)
returns table(report_code text, status text, updated_at timestamptz)
language sql
stable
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

-- Serialize uploads for a report and enforce a maximum of five private image objects.
create or replace function ninh_xa_internal.report_image_upload_allowed(p_code text, p_secret_hash text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  image_count bigint;
begin
  perform 1
  from public.reports as r
  where r.report_code = p_code
    and r.lookup_secret_hash = p_secret_hash
  for update;

  if not found then
    return false;
  end if;

  select count(*) into image_count
  from storage.objects as o
  where o.bucket_id = 'report-images'
    and split_part(o.name, '/', 1) = p_code;

  return image_count < 5;
end;
$$;

revoke all on function ninh_xa_internal.report_image_upload_allowed(text, text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.report_image_upload_allowed(text, text) to anon, authenticated;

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
  and ninh_xa_internal.report_image_upload_allowed(
    (storage.foldername(name))[1],
    (storage.foldername(name))[2]
  )
);

drop policy if exists "admins can read report images" on storage.objects;
create policy "admins can read report images"
on storage.objects for select
to authenticated
using (
  bucket_id = 'report-images'
  and ninh_xa_internal.current_user_is_admin()
);

drop policy if exists "admins can delete report images" on storage.objects;
create policy "admins can delete report images"
on storage.objects for delete
to authenticated
using (
  bucket_id = 'report-images'
  and ninh_xa_internal.current_user_is_admin()
);

-- Draft announcements remain private; only published notices are public.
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
grant select (id, category, title, content, is_published, created_at, updated_at, published_at)
on public.public_announcements to anon, authenticated;
grant insert, update, delete on public.public_announcements to authenticated;

drop policy if exists "public can read published announcements" on public.public_announcements;
create policy "public can read published announcements"
on public.public_announcements for select
to anon, authenticated
using (
  is_published = true
  or ninh_xa_internal.current_user_is_admin()
);

drop policy if exists "admins can create announcements" on public.public_announcements;
create policy "admins can create announcements"
on public.public_announcements for insert
to authenticated
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "admins can update announcements" on public.public_announcements;
create policy "admins can update announcements"
on public.public_announcements for update
to authenticated
using (ninh_xa_internal.current_user_is_admin())
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "admins can delete announcements" on public.public_announcements;
create policy "admins can delete announcements"
on public.public_announcements for delete
to authenticated
using (ninh_xa_internal.current_user_is_admin());

drop trigger if exists public_announcements_set_updated_at on public.public_announcements;
create trigger public_announcements_set_updated_at
before update on public.public_announcements
for each row execute function public.set_updated_at();

-- Enforce re-review at the database layer: changing public-facing text always unpublishes it.
create or replace function ninh_xa_internal.unpublish_announcement_on_content_change()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.category is distinct from old.category
    or new.title is distinct from old.title
    or new.content is distinct from old.content then
    new.is_published := false;
    new.published_at := null;
  end if;
  return new;
end;
$function$;

revoke all on function ninh_xa_internal.unpublish_announcement_on_content_change() from public, anon, authenticated;

drop trigger if exists public_announcements_unpublish_on_content_change on public.public_announcements;
create trigger public_announcements_unpublish_on_content_change
before update on public.public_announcements
for each row execute function ninh_xa_internal.unpublish_announcement_on_content_change();

create index if not exists public_announcements_published_created_idx
on public.public_announcements (published_at desc, created_at desc)
where is_published = true;
)
);

-- Restrict public writes to citizen-supplied fields; timestamps and status stay database-controlled.
revoke insert, update on public.reports from anon, authenticated;
grant insert (report_code, lookup_secret_hash, category, description, location_text, contact)
on public.reports to anon, authenticated;
-- Admin UI only changes status; do not grant broad UPDATE on report content or identifiers.
grant update (status) on public.reports to authenticated;

-- Private helper schema is not intended to be exposed through the public API.
create schema if not exists ninh_xa_internal;
revoke all on schema ninh_xa_internal from public, anon, authenticated;
grant usage on schema ninh_xa_internal to anon, authenticated;

-- Safe membership predicate for RLS policies. It avoids requiring anon to SELECT admin_members.
create or replace function ninh_xa_internal.current_user_is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.admin_members as m
    where m.user_id = (select auth.uid())
  );
$$;

revoke all on function ninh_xa_internal.current_user_is_admin() from public, anon, authenticated;
grant execute on function ninh_xa_internal.current_user_is_admin() to anon, authenticated;

-- Return status metadata only, and only when the high-entropy secret hash matches.
create or replace function public.lookup_report_status(p_report_code text, p_secret_hash text)
returns table(report_code text, status text, updated_at timestamptz)
language sql
stable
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

-- Serialize uploads for a report and enforce a maximum of five private image objects.
create or replace function ninh_xa_internal.report_image_upload_allowed(p_code text, p_secret_hash text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  image_count bigint;
begin
  perform 1
  from public.reports as r
  where r.report_code = p_code
    and r.lookup_secret_hash = p_secret_hash
  for update;

  if not found then
    return false;
  end if;

  select count(*) into image_count
  from storage.objects as o
  where o.bucket_id = 'report-images'
    and split_part(o.name, '/', 1) = p_code;

  return image_count < 5;
end;
$$;

revoke all on function ninh_xa_internal.report_image_upload_allowed(text, text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.report_image_upload_allowed(text, text) to anon, authenticated;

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
  and ninh_xa_internal.report_image_upload_allowed(
    (storage.foldername(name))[1],
    (storage.foldername(name))[2]
  )
);

drop policy if exists "admins can read report images" on storage.objects;
create policy "admins can read report images"
on storage.objects for select
to authenticated
using (
  bucket_id = 'report-images'
  and ninh_xa_internal.current_user_is_admin()
);

drop policy if exists "admins can delete report images" on storage.objects;
create policy "admins can delete report images"
on storage.objects for delete
to authenticated
using (
  bucket_id = 'report-images'
  and ninh_xa_internal.current_user_is_admin()
);

-- Draft announcements remain private; only published notices are public.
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
grant select (id, category, title, content, is_published, created_at, updated_at, published_at)
on public.public_announcements to anon, authenticated;
grant insert, update, delete on public.public_announcements to authenticated;

drop policy if exists "public can read published announcements" on public.public_announcements;
create policy "public can read published announcements"
on public.public_announcements for select
to anon, authenticated
using (
  is_published = true
  or ninh_xa_internal.current_user_is_admin()
);

drop policy if exists "admins can create announcements" on public.public_announcements;
create policy "admins can create announcements"
on public.public_announcements for insert
to authenticated
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "admins can update announcements" on public.public_announcements;
create policy "admins can update announcements"
on public.public_announcements for update
to authenticated
using (ninh_xa_internal.current_user_is_admin())
with check (
  ninh_xa_internal.current_user_is_admin()
  and (created_by is null or created_by = (select auth.uid()))
);

drop policy if exists "admins can delete announcements" on public.public_announcements;
create policy "admins can delete announcements"
on public.public_announcements for delete
to authenticated
using (ninh_xa_internal.current_user_is_admin());

drop trigger if exists public_announcements_set_updated_at on public.public_announcements;
create trigger public_announcements_set_updated_at
before update on public.public_announcements
for each row execute function public.set_updated_at();

-- Enforce re-review at the database layer: changing public-facing text always unpublishes it.
create or replace function ninh_xa_internal.unpublish_announcement_on_content_change()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.category is distinct from old.category
    or new.title is distinct from old.title
    or new.content is distinct from old.content then
    new.is_published := false;
    new.published_at := null;
  end if;
  return new;
end;
$function$;

revoke all on function ninh_xa_internal.unpublish_announcement_on_content_change() from public, anon, authenticated;

drop trigger if exists public_announcements_unpublish_on_content_change on public.public_announcements;
create trigger public_announcements_unpublish_on_content_change
before update on public.public_announcements
for each row execute function ninh_xa_internal.unpublish_announcement_on_content_change();

create index if not exists public_announcements_published_created_idx
on public.public_announcements (published_at desc, created_at desc)
where is_published = true;
