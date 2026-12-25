\set ON_ERROR_STOP on

-- Verify least-privilege grants before deliberately restoring a stale grant.
DO $grantcheck$
BEGIN
  IF has_table_privilege('anon', 'public.reports', 'SELECT') THEN
    RAISE EXCEPTION 'anon must not retain table-level SELECT on reports';
  END IF;
  IF has_table_privilege('anon', 'public.reports', 'DELETE') THEN
    RAISE EXCEPTION 'anon must not retain DELETE on reports';
  END IF;
END
$grantcheck$;

-- Simulate a stale SELECT grant and permissive policies left by an older deployment.
-- Restrictive policies must still prevent data exposure and unauthorized writes.
GRANT SELECT ON public.reports TO anon;
create policy "ci broad reports read" on public.reports for select to anon using (true);
create policy "ci broad reports update" on public.reports for update to authenticated using (true) with check (true);
create policy "ci broad storage read" on storage.objects for select to anon using (true);
create policy "ci broad storage insert" on storage.objects for insert to anon with check (true);
create policy "ci broad announcements read" on public.public_announcements for select to anon using (true);
create policy "ci broad announcements update" on public.public_announcements for update to authenticated using (true) with check (true);

-- Anonymous users must not be able to read reports or insert server-controlled columns.
do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'reports'
      and policyname = 'restrict report reads to admins'
      and permissive = 'RESTRICTIVE'
  ) then
    raise exception 'restrictive report read fence is missing';
  end if;
  if has_column_privilege('anon', 'public.reports', 'status', 'INSERT') then
    raise exception 'anon must not INSERT report status';
  end if;
  if not has_column_privilege('anon', 'public.reports', 'lookup_secret_hash', 'INSERT') then
    raise exception 'anon must be able to insert lookup hash for new reports';
  end if;
  if has_column_privilege('authenticated', 'public.reports', 'description', 'UPDATE') then
    raise exception 'admin must not have broad update access to report content';
  end if;
  if not has_column_privilege('authenticated', 'public.reports', 'status', 'UPDATE') then
    raise exception 'admin must be able to update report status';
  end if;
  if not has_column_privilege('authenticated', 'public.reports', 'transfer_agency', 'UPDATE') then
    raise exception 'admin must be able to record the receiving authority';
  end if;
  if has_column_privilege('anon', 'public.public_announcements', 'created_by', 'SELECT') then
    raise exception 'public visitors must not read announcement creator identifiers';
  end if;
  if not has_column_privilege('anon', 'public.public_announcements', 'title', 'SELECT') then
    raise exception 'public visitors must be able to read published announcement fields';
  end if;
  if not exists (
    select 1 from storage.buckets
    where id = 'report-images' and public = false and file_size_limit = 5242880
  ) then
    raise exception 'private image bucket missing or misconfigured';
  end if;
  if not (select relrowsecurity from pg_class where oid = 'public.public_announcements'::regclass) then
    raise exception 'announcements RLS is disabled';
  end if;
end $$;

insert into auth.users(id)
values ('11111111-1111-4111-8111-111111111111');
insert into public.admin_members(user_id)
values ('11111111-1111-4111-8111-111111111111');

-- An anonymous citizen can submit a report, but cannot choose its status.
set role anon;
insert into public.reports(report_code, lookup_secret_hash, category, description, location_text, contact)
values ('NXS-ABCDEF1234', repeat('a', 64), 'Khác', 'Nội dung phản ánh kiểm thử đủ độ dài.', 'Khu vực kiểm thử', null);

-- Older cached clients omit lookup_secret_hash; the database default remains NULL and the insert stays valid.
insert into public.reports(report_code, category, description, location_text, contact)
values ('NXS-ABCDEF1235', 'Khác', 'Phản ánh gửi từ phiên bản cũ để kiểm tra tương thích.', 'Khu vực kiểm thử', null);
reset role;

-- Even a stale broad SELECT policy must not expose private report records to anon.
set role anon;
do $anoncheck$
begin
  if (select count(*) from public.reports) <> 0 then
    raise exception 'restrictive RLS must block anonymous report reads even with a stale permissive policy';
  end if;
end $anoncheck$;
reset role;

-- Correct secret returns only the allowed status row; a wrong secret returns nothing.
do $$
begin
  if not exists (
    select 1 from public.lookup_report_status('NXS-ABCDEF1234', repeat('a', 64))
  ) then
    raise exception 'status lookup failed for matching secret';
  end if;
  if exists (
    select 1 from public.lookup_report_status('NXS-ABCDEF1234', repeat('b', 64))
  ) then
    raise exception 'status lookup leaked for wrong secret';
  end if;
  if exists (
    select 1 from public.lookup_report_status('NXS-ABCDEF1235', repeat('a', 64))
  ) then
    raise exception 'legacy report without a lookup secret must not be discoverable';
  end if;
  if (select lookup_secret_hash is not null from public.reports where report_code = 'NXS-ABCDEF1235') then
    raise exception 'legacy report must retain a NULL lookup hash';
  end if;
end $$;

-- Storage RLS permits exactly five uploads with the matching report code + secret hash.
set role anon;
do $$
declare
  i integer;
begin
  for i in 1..5 loop
    insert into storage.objects(bucket_id, name)
    values ('report-images', 'NXS-ABCDEF1234/' || repeat('a', 64) || '/' || i || '.jpg');
  end loop;

  begin
    insert into storage.objects(bucket_id, name)
    values ('report-images', 'NXS-ABCDEF1234/' || repeat('a', 64) || '/sixth.jpg');
    raise exception 'server-side five-image limit failed';
  exception when insufficient_privilege then
    null;
  end;

  begin
    insert into storage.objects(bucket_id, name)
    values ('report-images', 'NXS-ABCDEF1234/' || repeat('b', 64) || '/wrong-secret.jpg');
    raise exception 'wrong secret must not authorize image upload';
  exception when insufficient_privilege then
    null;
  end;
end $$;
-- Anonymous users cannot read any image objects.
do $$
begin
  if (select count(*) from storage.objects where bucket_id = 'report-images') <> 0 then
    raise exception 'anon must not read private report images';
  end if;
end $$;
reset role;

-- A real admin can view private images and manage announcement drafts.
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', false);
update public.reports
set status = 'transferred', transfer_agency = 'Cơ quan kiểm thử'
where report_code = 'NXS-ABCDEF1234';
do $transfer_assert$
begin
  if not exists (select 1 from public.reports where report_code = 'NXS-ABCDEF1234' and status = 'transferred' and transfer_agency = 'Cơ quan kiểm thử') then
    raise exception 'admin transfer update must persist both status and receiving authority';
  end if;
  if not exists (select 1 from public.report_activity where report_code = 'NXS-ABCDEF1234' and event_type = 'transferred_to_authority') then
    raise exception 'transfer authority update must be recorded in report activity';
  end if;
end $transfer_assert$;
do $images$
begin
  if (select count(*) from storage.objects where bucket_id = 'report-images') <> 5 then
    raise exception 'admin should be able to read report images';
  end if;
end $images$;
insert into public.public_announcements(category, title, content, created_by)
values ('Thông báo', 'Bản nháp kiểm thử', 'Nội dung bản nháp kiểm thử.', '11111111-1111-4111-8111-111111111111');
reset role;

-- A draft must remain invisible to anonymous visitors.
set role anon;
select set_config('request.jwt.claim.sub', '', false);
do $$
begin
  if (select count(*) from public.public_announcements where title = 'Bản nháp kiểm thử') <> 0 then
    raise exception 'draft announcement must not be visible to anon';
  end if;
end $$;
reset role;

-- A signed-in but non-admin account must still be unable to read drafts/images or publish notices.
insert into auth.users(id)
values ('22222222-2222-4222-8222-222222222222');

set role authenticated;
select set_config('request.jwt.claim.sub', '22222222-2222-4222-8222-222222222222', false);
do $nonadmin$
declare
  affected integer;
begin
  if (select count(*) from public.public_announcements where title = 'Bản nháp kiểm thử') <> 0 then
    raise exception 'non-admin authenticated user must not read drafts';
  end if;
  if (select count(*) from public.admin_members) <> 0 then
    raise exception 'non-admin authenticated user must not read admin membership records';
  end if;
  if (select count(*) from public.reports) <> 0 then
    raise exception 'non-admin authenticated user must not read reports';
  end if;
  update public.reports set status = 'resolved'
  where report_code = 'NXS-ABCDEF1234';
  get diagnostics affected = row_count;
  if affected <> 0 then
    raise exception 'non-admin authenticated user must not change report status';
  end if;
  update public.reports set transfer_agency = 'Cơ quan không được phép'
  where report_code = 'NXS-ABCDEF1234';
  get diagnostics affected = row_count;
  if affected <> 0 then
    raise exception 'non-admin authenticated user must not record a transfer authority';
  end if;
  if (select count(*) from storage.objects where bucket_id = 'report-images') <> 0 then
    raise exception 'non-admin authenticated user must not read private images';
  end if;
  begin
    insert into public.public_announcements(category, title, content)
    values ('Thông báo', 'Bản nháp trái phép', 'Không được phép tạo.');
    raise exception 'non-admin authenticated user must not create announcements';
  exception when insufficient_privilege then
    null;
  end;
  update public.public_announcements
  set is_published = true
  where title = 'Bản nháp kiểm thử';
  get diagnostics affected = row_count;
  if affected <> 0 then
    raise exception 'non-admin authenticated user must not publish announcements';
  end if;
end $nonadmin$;
reset role;

-- Admin publishes the reviewed notice; it then becomes visible to anon.
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', false);
update public.public_announcements
set is_published = true, published_at = now()
where title = 'Bản nháp kiểm thử';

-- Even if an admin client attempts to change content and keep it published in one update,
-- the database trigger must force it back to draft.
update public.public_announcements
set title = 'Bản nháp sau chỉnh sửa', content = 'Nội dung đã thay đổi.',
    is_published = true, published_at = now()
where title = 'Bản nháp kiểm thử';
do $assert$
begin
  if not exists (
    select 1 from public.public_announcements
    where title = 'Bản nháp sau chỉnh sửa'
      and is_published = false and published_at is null
  ) then
    raise exception 'editing announcement content must force it back to draft';
  end if;
end $assert$;
reset role;

set role anon;
select set_config('request.jwt.claim.sub', '', false);
do $assert$
begin
  if (select count(*) from public.public_announcements where title = 'Bản nháp sau chỉnh sửa') <> 0 then
    raise exception 'edited announcement must remain hidden until re-approved';
  end if;
end $assert$;
reset role;

-- A second explicit publish makes the edited content visible.
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', false);
update public.public_announcements
set is_published = true, published_at = now()
where title = 'Bản nháp sau chỉnh sửa';
reset role;

set role anon;
select set_config('request.jwt.claim.sub', '', false);
do $assert$
begin
  if (select count(*) from public.public_announcements where title = 'Bản nháp sau chỉnh sửa') <> 1 then
    raise exception 're-approved edited announcement should be visible to anon';
  end if;
end $assert$;
reset role;


-- QR Ninh Xa: administrators can create/manage dynamic codes; public visitors resolve only active public targets.
do $qr_privileges$
begin
  if not has_column_privilege('authenticated', 'public.qr_codes', 'label', 'INSERT') then
    raise exception 'admin must be able to insert QR labels';
  end if;
  if has_column_privilege('authenticated', 'public.qr_codes', 'code', 'INSERT') then
    raise exception 'admin client must not choose opaque QR codes';
  end if;
  if has_column_privilege('authenticated', 'public.qr_codes', 'scan_count', 'INSERT') then
    raise exception 'admin client must not forge QR scan counts';
  end if;
  if not has_column_privilege('authenticated', 'public.qr_codes', 'status', 'UPDATE') then
    raise exception 'admin must be able to change QR status';
  end if;
  if has_column_privilege('authenticated', 'public.qr_codes', 'scan_count', 'UPDATE') then
    raise exception 'admin client must not directly alter QR scan counts';
  end if;
end
$qr_privileges$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', false);
insert into public.qr_codes(label, category, target_type, announcement_id)
select 'QR bảng tin kiểm thử', 'Thông báo', 'announcement', id
from public.public_announcements
where title = 'Bản nháp sau chỉnh sửa' and is_published = true;
update public.qr_codes set status = 'active' where label = 'QR bảng tin kiểm thử';
do $qr_admin$
begin
  if not exists (select 1 from public.qr_codes where label = 'QR bảng tin kiểm thử' and status = 'active') then
    raise exception 'admin must be able to create an active QR code for a published announcement';
  end if;
  if not exists (select 1 from public.qr_audit_logs l join public.qr_codes q on q.id = l.qr_code_id where q.label = 'QR bảng tin kiểm thử' and l.action = 'created') then
    raise exception 'QR creation must be audited';
  end if;
end
$qr_admin$;
reset role;

create temporary table ci_qr_code (code text);
insert into ci_qr_code(code) select code from public.qr_codes where label = 'QR bảng tin kiểm thử';
grant select on ci_qr_code to anon;
set role anon;
select set_config('request.jwt.claim.sub', '', false);
do $qr_public$
declare v_code text; v_title text; v_count bigint;
begin
  if has_table_privilege('anon', 'public.qr_codes', 'SELECT') then
    raise exception 'anonymous users must not have direct SELECT on QR management rows';
  end if;
  select code into v_code from ci_qr_code limit 1;
  -- Read the code only through a temporary fixture created by the privileged test harness.
  if v_code is null then
    raise exception 'QR test fixture missing';
  end if;
  select title into v_title from public.resolve_public_qr(v_code);
  if v_title <> 'Bản nháp sau chỉnh sửa' then
    raise exception 'public QR resolver must return only the linked published announcement';
  end if;
end
$qr_public$;
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', false);
do $qr_counter$
declare v_count bigint;
begin
  select scan_count into v_count from public.qr_codes where label = 'QR bảng tin kiểm thử';
  if v_count <> 1 then raise exception 'successful public QR resolution must increment aggregate scan count once'; end if;
end
$qr_counter$;
update public.qr_codes set status = 'paused' where label = 'QR bảng tin kiểm thử';
do $qr_audit$
begin
  if not exists (select 1 from public.qr_audit_logs l join public.qr_codes q on q.id = l.qr_code_id where q.label = 'QR bảng tin kiểm thử' and l.action = 'paused') then
    raise exception 'QR pause action must be audited';
  end if;
end
$qr_audit$;
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub', '22222222-2222-4222-8222-222222222222', false);
do $qr_nonadmin$
declare affected integer;
begin
  if (select count(*) from public.qr_codes) <> 0 then
    raise exception 'non-admin authenticated users must not read QR management records';
  end if;
  update public.qr_codes set status = 'active' where label = 'QR bảng tin kiểm thử';
  get diagnostics affected = row_count;
  if affected <> 0 then raise exception 'non-admin authenticated users must not change QR status'; end if;
  if (select count(*) from public.qr_audit_logs) <> 0 then
    raise exception 'non-admin authenticated users must not read QR audit logs';
  end if;
end
$qr_nonadmin$;
reset role;

set role anon;
select set_config('request.jwt.claim.sub', '', false);
do $qr_paused$
declare v_code text;
begin
  select code into v_code from ci_qr_code limit 1;
  if exists (select 1 from public.resolve_public_qr(v_code)) then
    raise exception 'paused QR code must not resolve publicly';
  end if;
end
$qr_paused$;
reset role;

do $qr_url_guard$
begin
  begin
    insert into public.qr_codes(label, category, target_type, target_url, status)
    values ('QR URL không an toàn', 'Khác', 'url', 'http://example.com', 'draft');
    raise exception 'HTTP QR destinations must be rejected';
  exception when check_violation then null;
  end;
end
$qr_url_guard$;

-- Remove deliberately unsafe legacy policies after the regression assertions.
-- Advisors must inspect the clean candidate schema, not test-only contamination.
drop policy if exists "ci broad reports read" on public.reports;
drop policy if exists "ci broad reports update" on public.reports;
drop policy if exists "ci broad storage read" on storage.objects;
drop policy if exists "ci broad storage insert" on storage.objects;
drop policy if exists "ci broad announcements read" on public.public_announcements;
drop policy if exists "ci broad announcements update" on public.public_announcements;
revoke select on public.reports from anon;

do $cleanup_assert$
begin
  if exists (
    select 1 from pg_policies
    where policyname like 'ci broad %'
  ) then
    raise exception 'CI test-only broad RLS policies were not fully cleaned up';
  end if;
  if has_table_privilege('anon','public.reports','SELECT') then
    raise exception 'CI cleanup left anonymous SELECT on reports';
  end if;
end
$cleanup_assert$;
