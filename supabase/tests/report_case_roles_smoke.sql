-- Staging-only integration test for scoped staff roles and the citizen timeline.
-- Uses synthetic auth users/reports and rolls back every write.
\set ON_ERROR_STOP on
begin;

insert into auth.users(id) values
 ('44444444-4444-4444-8444-444444444444'),
 ('55555555-5555-4555-8555-555555555555'),
 ('66666666-6666-4666-8666-666666666666')
on conflict (id) do nothing;

insert into public.reports(report_code,category,description,location_text,lookup_secret_hash)
values
 ('NXS-CA5E000002','Vệ sinh môi trường','Phản ánh giả lập để kiểm tra phân quyền theo vai trò.','Điểm thử nghiệm A','aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'),
 ('NXS-CA5E000003','Giao thông','Hồ sơ khác để kiểm tra giới hạn truy cập của người xử lý.','Điểm thử nghiệm B','bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb')
on conflict (report_code) do nothing;
select set_config('test.case_id',(select id::text from public.reports where report_code='NXS-CA5E000002'),true);
select set_config('test.other_case_id',(select id::text from public.reports where report_code='NXS-CA5E000003'),true);

insert into public.report_staff(id,display_name,role_key,user_id)
values
 ('77777777-7777-4777-8777-777777777777','Lãnh đạo giả lập','leader','44444444-4444-4444-8444-444444444444'),
 ('88888888-8888-4888-8888-888888888888','Cán bộ xử lý giả lập','assignee','55555555-5555-4555-8555-555555555555'),
 ('99999999-9999-4999-8999-999999999999','Điều phối giả lập','coordinator','66666666-6666-4666-8666-666666666666')
on conflict (id) do nothing;

insert into public.report_assignments(report_id,staff_id,assigned_by,due_at,note,is_current)
values(current_setting('test.case_id')::uuid,'88888888-8888-4888-8888-888888888888',
       '44444444-4444-4444-8444-444444444444',now()+interval '1 day','Phân công giả lập',true)
on conflict do nothing;
insert into public.report_events(report_id,event_type,title,detail,visibility)
values(current_setting('test.case_id')::uuid,'note_added','Ghi chú nội bộ kiểm thử','INTERNAL-SECRET-DO-NOT-EXPOSE','internal');

set local role authenticated;
select set_config('request.jwt.claim.sub','55555555-5555-4555-8555-555555555555',true);

do $assignee_access$
declare n integer;
begin
  select count(*) into n from public.reports where id=current_setting('test.case_id')::uuid;
  if n<>1 then raise exception 'assignee must read assigned case'; end if;
  select count(*) into n from public.reports where id=current_setting('test.other_case_id')::uuid;
  if n<>0 then raise exception 'assignee must not read unassigned case'; end if;
  begin
    perform public.assign_report_case(current_setting('test.case_id')::uuid,'88888888-8888-4888-8888-888888888888',null,'forbidden');
    raise exception 'assignee must not assign cases';
  exception when others then
    if sqlerrm='assignee must not assign cases' then raise; end if;
    if sqlerrm not like '%not_authorized%' then raise; end if;
  end;
end
$assignee_access$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','66666666-6666-4666-8666-666666666666',true);
select public.record_report_transfer(current_setting('test.case_id')::uuid,'Cơ quan giả lập','STAGE-001',now()-interval '1 day');
select id::text as transfer_id from public.report_transfers where report_id=current_setting('test.case_id')::uuid order by sent_at desc limit 1;
select set_config('test.transfer_id',(select id::text from public.report_transfers where report_id=current_setting('test.case_id')::uuid order by sent_at desc limit 1),true);
select public.record_authority_response(current_setting('test.transfer_id')::uuid,'Kết quả phản hồi giả lập từ cơ quan.');

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','44444444-4444-4444-8444-444444444444',true);
select public.review_report_case(current_setting('test.case_id')::uuid,'approve_close','Đã kiểm tra kết quả giả lập; duyệt đóng theo dõi.');

reset role;
set local role anon;
do $citizen_timeline$
declare n integer;
begin
  select count(*) into n from public.lookup_report_timeline(
    'NXS-CA5E000002',
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
  );
  if n<3 then raise exception 'citizen timeline must show intake, transfer and completion milestones'; end if;
  if exists (
    select 1 from public.lookup_report_timeline(
      'NXS-CA5E000002',
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
    ) where coalesce(event_detail,'') like '%INTERNAL-SECRET%'
  ) then raise exception 'internal notes must never be exposed to citizens'; end if;
  if exists (
    select 1 from public.lookup_report_timeline(
      'NXS-CA5E000002',
      'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc'
    )
  ) then raise exception 'wrong lookup secret must return no rows'; end if;
end
$citizen_timeline$;

rollback;
