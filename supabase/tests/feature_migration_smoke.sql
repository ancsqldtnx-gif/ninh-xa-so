\set ON_ERROR_STOP on
-- Existing schema and feature migration have already been applied.
do $$
begin
  if has_table_privilege('anon', 'public.reports', 'SELECT') then
    raise exception 'anon must not SELECT reports';
  end if;
  if not has_column_privilege('anon', 'public.reports', 'status', 'INSERT') then
    -- Expected: status is database-controlled and cannot be supplied by anon.
    null;
  else
    raise exception 'anon must not INSERT report status';
  end if;
  if not exists (select 1 from storage.buckets where id='report-images' and public=false and file_size_limit=5242880) then
    raise exception 'private image bucket missing or misconfigured';
  end if;
  if not exists (select 1 from pg_proc where proname='lookup_report_status') then
    raise exception 'lookup RPC missing';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.public_announcements'::regclass) then
    raise exception 'announcements RLS is disabled';
  end if;
end $$;

insert into auth.users(id) values ('11111111-1111-4111-8111-111111111111');
insert into public.admin_members(user_id) values ('11111111-1111-4111-8111-111111111111');

set role anon;
insert into public.reports(report_code, lookup_secret_hash, category, description, location_text, contact)
values ('NXS-ABCDEF1234', repeat('a',64), 'Khác', 'Nội dung phản ánh kiểm thử đủ độ dài.', 'Khu vực kiểm thử', null);
reset role;

do $$
begin
  if not exists (select 1 from public.lookup_report_status('NXS-ABCDEF1234', repeat('a',64))) then
    raise exception 'status lookup failed for matching secret';
  end if;
  if exists (select 1 from public.lookup_report_status('NXS-ABCDEF1234', repeat('b',64))) then
    raise exception 'status lookup leaked for wrong secret';
  end if;
end $$;

insert into storage.objects(bucket_id,name)
select 'report-images', 'NXS-ABCDEF1234/' || repeat('a',64) || '/' || n || '.jpg'
from generate_series(1,5) n;
do $$
begin
  if private.report_image_upload_allowed('NXS-ABCDEF1234', repeat('a',64)) then
    raise exception 'server-side five-image limit failed';
  end if;
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', false);
insert into public.public_announcements(category,title,content,created_by)
values ('Thông báo','Bản nháp kiểm thử','Nội dung bản nháp kiểm thử.','11111111-1111-4111-8111-111111111111');
update public.public_announcements set is_published=true, published_at=now()
where title='Bản nháp kiểm thử';
reset role;

set role anon;
select set_config('request.jwt.claim.sub', '', false);
do $
begin
  if (select count(*) from public.public_announcements where title='Bản nháp kiểm thử') <> 1 then
    raise exception 'published announcement should be visible to anon';
  end if;
end $$;
reset role;
