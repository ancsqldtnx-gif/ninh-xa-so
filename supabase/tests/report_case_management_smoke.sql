\set ON_ERROR_STOP on
-- Disposable-database integration test. Entire test is rolled back.
begin;

insert into auth.users(id) values ('11111111-1111-4111-8111-111111111111')
on conflict (id) do nothing;
insert into public.admin_members(user_id) values ('11111111-1111-4111-8111-111111111111')
on conflict (user_id) do nothing;
insert into public.reports(report_code,category,description,location_text,contact)
values ('NXS-CA5E000001','Vệ sinh môi trường',
        'Dữ liệu giả lập phục vụ kiểm thử quy trình phản ánh dân sinh.',
        'Điểm thử nghiệm xóm 11','test@example.invalid')
on conflict (report_code) do nothing;
select set_config('test.report_id',(select id::text from public.reports where report_code='NXS-CA5E000001'),true);

set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);

insert into public.report_staff(id,display_name,role_key,created_by)
values ('33333333-3333-4333-8333-333333333333','Cán bộ thử nghiệm','assignee','11111111-1111-4111-8111-111111111111')
on conflict (id) do nothing;

select public.assign_report_case(
  current_setting('test.report_id')::uuid,
  '33333333-3333-4333-8333-333333333333',
  now() + interval '1 day',
  'Phân công giả lập'
);
select public.record_report_transfer(
  current_setting('test.report_id')::uuid,
  'Cơ quan tiếp nhận thử nghiệm',
  'TEST-001',
  now() + interval '3 days'
);
select public.transition_report_case(
  current_setting('test.report_id')::uuid,
  'awaiting_authority',
  'Chờ cơ quan phản hồi',
  'Dữ liệu giả lập'
);
select public.record_authority_response(
  (select id from public.report_transfers where report_id=current_setting('test.report_id')::uuid order by sent_at desc limit 1),
  'Cơ quan thử nghiệm đã gửi phản hồi giả lập.'
);
select public.transition_report_case(
  current_setting('test.report_id')::uuid,
  'review_pending',
  'Chuyển lãnh đạo kiểm tra',
  'Đã có phản hồi giả lập'
);
do $close_guard$
begin
  begin
    perform public.transition_report_case(
      current_setting('test.report_id')::uuid,
      'completed',
      'Thử đóng trực tiếp',
      'Không được phép bỏ qua bước duyệt.'
    );
    raise exception 'direct completion must be blocked';
  exception when others then
    if sqlerrm = 'direct completion must be blocked' then raise; end if;
  end;
end
$close_guard$;
select public.review_report_case(
  current_setting('test.report_id')::uuid,
  'approve_close',
  'Đã kiểm tra tài liệu giả lập; duyệt hoàn tất theo dõi.'
);

reset role;

do $assert$
declare rid uuid;
begin
  rid := current_setting('test.report_id')::uuid;
  if (select status from public.reports where id=rid) <> 'completed' then
    raise exception 'case must finish in completed state';
  end if;
  if (select count(*) from public.report_assignments where report_id=rid) <> 1 then
    raise exception 'assignment record missing';
  end if;
  if (select count(*) from public.report_transfers where report_id=rid and transfer_status='responded') <> 1 then
    raise exception 'authority response record missing';
  end if;
  if (select count(*) from public.report_reviews where report_id=rid and outcome='approve_close') <> 1 then
    raise exception 'leader review record missing';
  end if;
  if (select count(*) from public.report_events where report_id=rid) < 6 then
    raise exception 'audit timeline incomplete';
  end if;
  if has_table_privilege('authenticated','public.report_events','UPDATE')
     or has_table_privilege('authenticated','public.report_events','DELETE') then
    raise exception 'audit events must be append-only for authenticated users';
  end if;
  if has_table_privilege('anon','public.report_events','SELECT') then
    raise exception 'anonymous users must not read internal case events';
  end if;
end
$assert$;

rollback;
