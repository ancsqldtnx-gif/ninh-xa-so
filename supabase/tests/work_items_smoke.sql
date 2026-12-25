\set ON_ERROR_STOP on
begin;

do $check$
begin
  if not (select relrowsecurity from pg_class where oid='public.work_items'::regclass) then
    raise exception 'work_items RLS is disabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.work_item_activity'::regclass) then
    raise exception 'work_item_activity RLS is disabled';
  end if;
  if has_table_privilege('anon','public.work_items','SELECT')
     or has_table_privilege('anon','public.work_items','INSERT')
     or has_table_privilege('anon','public.work_items','UPDATE') then
    raise exception 'anonymous users must not access work_items';
  end if;
  if has_table_privilege('authenticated','public.work_items','DELETE') then
    raise exception 'work items must not be deletable through the client';
  end if;
  if has_table_privilege('authenticated','public.work_item_activity','INSERT')
     or has_table_privilege('authenticated','public.work_item_activity','UPDATE')
     or has_table_privilege('authenticated','public.work_item_activity','DELETE') then
    raise exception 'work item activity must be append-only';
  end if;
  if not exists (select 1 from storage.buckets where id='work-item-files' and public=false and file_size_limit=10485760) then
    raise exception 'private work item file bucket is missing or misconfigured';
  end if;
end $check$;

insert into auth.users(id,email,raw_user_meta_data)
values ('11111111-1111-4111-8111-111111111111','ci-admin@ninh-xa.test','{"full_name":"CI Admin"}'::jsonb)
on conflict (id) do update set email=excluded.email, raw_user_meta_data=excluded.raw_user_meta_data;
insert into public.admin_members(user_id)
values ('11111111-1111-4111-8111-111111111111')
on conflict do nothing;

select id as test_report_id from public.reports where report_code='NXS-ABCDEF1234' \gset

create temporary table ci_initial_report_status on commit drop as
select status from public.reports where report_code='NXS-ABCDEF1234';
grant select on ci_initial_report_status to authenticated;

create function pg_temp.mark_report_resolved(p_report_code text)
returns void language sql security definer
set search_path = public, pg_temp
as $fn$ update public.reports set status='resolved' where report_code=p_report_code $fn$;

create function pg_temp.report_is_archived(p_report_code text)
returns boolean language sql security definer
set search_path = public, pg_temp
as $fn$ select archived_at is not null from public.reports where report_code=p_report_code $fn$;

set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);

insert into public.work_items(work_code,report_id,title,category,location_text,description,priority,assignee)
values ('CV-CI-RELATED-001', :'test_report_id','Kiểm tra đèn tại vị trí B','Đường, điện, thoát nước',
        'Vị trí B, ngõ kiểm thử','Kiểm tra hiện trạng đèn chiếu sáng và đề xuất phương án khắc phục.',
        'Cao','Nguyễn Văn A');

update public.work_items set status='Đang xử lý' where work_code='CV-CI-RELATED-001';

do $check$
begin
  if (select count(*) from public.work_item_activity where work_code='CV-CI-RELATED-001') <> 2 then
    raise exception 'work item create/update audit events were not recorded';
  end if;
  if not exists (select 1 from public.report_activity where report_code='NXS-ABCDEF1234' and event_type='related_work_created') then
    raise exception 'related work creation was not appended to the source report history';
  end if;
  if (select status from public.reports where report_code='NXS-ABCDEF1234') is distinct from (select status from ci_initial_report_status) then
    raise exception 'work item status must not change the citizen report status';
  end if;
end $check$;

-- The report cannot be archived while its linked work item is still active.
select pg_temp.mark_report_resolved('NXS-ABCDEF1234');
do $check$
begin
  begin
    perform public.archive_report((select id from public.reports where report_code='NXS-ABCDEF1234'),'CI archive guard test');
    raise exception 'report archive must be blocked while related work remains open';
  exception when raise_exception then
    if sqlerrm <> 'related_work_items_not_closed' then raise; end if;
  end;
end $check$;
update public.work_items set status='Đã hoàn thành' where work_code='CV-CI-RELATED-001';
select public.archive_report((select id from public.reports where report_code='NXS-ABCDEF1234'),'CI archive guard test');
do $check$
begin
  if not pg_temp.report_is_archived('NXS-ABCDEF1234') then
    raise exception 'report should archive after all related work items are terminal';
  end if;
end $check$;
select public.restore_report((select id from public.reports where report_code='NXS-ABCDEF1234'),'CI restore guard test');

-- Independent tasks must be creatable without a citizen report.
insert into public.work_items(work_code,report_id,title,category,location_text,description,priority)
values ('CV-CI-STANDALONE-001',null,'Kiểm tra điểm tập kết rác','Vệ sinh môi trường',
        'Ngõ độc lập, khu kiểm thử','Kiểm tra tình trạng vệ sinh tại điểm tập kết rác do Ban quản trị phát hiện.',
        'Bình thường');
do $check$
begin
  if not exists (select 1 from public.work_items where work_code='CV-CI-STANDALONE-001' and report_id is null) then
    raise exception 'standalone work item must not require a citizen report';
  end if;
end $check$;

insert into storage.objects(bucket_id,name)
select 'work-item-files','CV-CI-RELATED-001/' || n || '.jpg' from generate_series(1,5) n;

do $check$
begin
  begin
    insert into storage.objects(bucket_id,name) values ('work-item-files','CV-CI-RELATED-001/6.jpg');
    raise exception 'server-side work item file limit failed';
  exception when insufficient_privilege then
    null;
  end;
end $check$;

reset role;
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $check$
begin
  if (select count(*) from storage.objects where bucket_id='work-item-files') <> 0 then
    raise exception 'anonymous users must not read work item files';
  end if;
end $check$;
reset role;

rollback;
