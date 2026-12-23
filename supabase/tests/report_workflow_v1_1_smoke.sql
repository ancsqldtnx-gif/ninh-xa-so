\set ON_ERROR_STOP on
-- Isolated CI test for workflow V1.1 draft SQL.
-- Runs only against the ephemeral PostgreSQL service in GitHub Actions.

insert into auth.users(id) values
 ('11111111-1111-4111-8111-111111111111'), -- operator + reviewer
 ('22222222-2222-4222-8222-222222222222'), -- processor
 ('33333333-3333-4333-8333-333333333333'), -- transfer coordinator
 ('44444444-4444-4444-8444-444444444444'), -- system admin fixture only
 ('55555555-5555-4555-8555-555555555555'), -- authenticated user without workflow role
 ('66666666-6666-4666-8666-666666666666')  -- reviewer with no operator/admin membership
on conflict do nothing;

insert into public.admin_members(user_id)
values ('11111111-1111-4111-8111-111111111111')
on conflict do nothing;

insert into public.user_roles(user_id, role_key, is_active, assigned_by) values
 ('11111111-1111-4111-8111-111111111111','operator',true,'11111111-1111-4111-8111-111111111111'),
 ('11111111-1111-4111-8111-111111111111','reviewer',true,'11111111-1111-4111-8111-111111111111'),
 ('22222222-2222-4222-8222-222222222222','processor',true,'11111111-1111-4111-8111-111111111111'),
 ('33333333-3333-4333-8333-333333333333','transfer_coordinator',true,'11111111-1111-4111-8111-111111111111'),
 ('66666666-6666-4666-8666-666666666666','reviewer',true,'11111111-1111-4111-8111-111111111111'),
 ('44444444-4444-4444-8444-444444444444','system_admin',true,'44444444-4444-4444-8444-444444444444')
on conflict (user_id,role_key) do update set is_active = excluded.is_active;

insert into public.reports(id,report_code,category,description,location_text,contact,lookup_secret_hash)
values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','NXS-AAAA000001','Khác','Nội dung phản ánh kiểm thử workflow đủ độ dài.','Khu vực kiểm thử A','LIÊN HỆ RIÊNG TƯ KHÔNG ĐƯỢC SAO CHÉP',repeat('a',64)),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','NXS-BBBB000002','Khác','Nội dung phản ánh kiểm thử chéo hồ sơ đủ độ dài.','Khu vực kiểm thử B',null,repeat('b',64))
on conflict (id) do nothing;

insert into public.reports(id,report_code,category,description,location_text,lookup_secret_hash)
values ('dddddddd-dddd-4ddd-8ddd-dddddddddddd','NXS-DDDD000004','Khác',
        'Hồ sơ kiểm thử rollback khi nhật ký không ghi được.','Khu vực kiểm thử D',repeat('d',64))
on conflict (id) do nothing;

-- A reviewer without operator/admin membership must see only reports awaiting review.
insert into public.reports(
  id,report_code,category,description,location_text,status,lookup_secret_hash,workflow_status
) values (
 'c6c6c6c6-c6c6-46c6-86c6-c6c6c6c6c6c6','NXS-C6C6000001','Khác',
 'Hồ sơ kiểm thử quyền reviewer theo trạng thái chờ duyệt.','Khu vực kiểm thử 21',
 'processing',repeat('2',64),'awaiting_review'
);
insert into public.report_outcomes(report_id,submitted_by,outcome_text)
values (
 'c6c6c6c6-c6c6-46c6-86c6-c6c6c6c6c6c6',
 '22222222-2222-4222-8222-222222222222',
 'Kết quả kiểm thử đủ điều kiện để reviewer xem xét.'
);

-- A relation is visible only when the viewer is authorized for both reports.
insert into public.report_relations(report_id,related_report_id,relation_type,created_by)
values (
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
 'related_to',
 '11111111-1111-4111-8111-111111111111'
)
on conflict (report_id,related_report_id,relation_type) do nothing;

-- Mandatory audit failure must roll back the entire business mutation.
create or replace function public.ci_fail_assigned_event()
returns trigger language plpgsql set search_path = ''
as $trigger$
begin
  if new.event_type = 'assigned' then
    raise exception 'forced audit failure for CI' using errcode = 'P0001';
  end if;
  return new;
end;
$trigger$;
create trigger ci_fail_assigned_event
before insert on public.report_events
for each row execute function public.ci_fail_assigned_event();

set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $rollback$
begin
  begin
    perform public.workflow_assign_report(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
      '22222222-2222-4222-8222-222222222222','must rollback when audit fails'
    );
    raise exception 'AUDIT-ROLLBACK-01 failed: assignment succeeded despite audit failure';
  exception when raise_exception then
    if sqlerrm not like 'forced audit failure%' then raise; end if;
  end;
end
$rollback$;
reset role;
drop trigger ci_fail_assigned_event on public.report_events;
drop function public.ci_fail_assigned_event();
do $rollback_check$
begin
  if exists(select 1 from public.report_assignments
    where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd') then
    raise exception 'AUDIT-ROLLBACK-02 failed: assignment row survived audit failure';
  end if;
  if (select workflow_status from public.reports
      where id='dddddddd-dddd-4ddd-8ddd-dddddddddddd') <> 'new' then
    raise exception 'AUDIT-ROLLBACK-03 failed: report state survived audit failure';
  end if;
end
$rollback_check$;

-- Authenticated account without any workflow role cannot invoke a business RPC.
set role authenticated;
select set_config('request.jwt.claim.sub','55555555-5555-4555-8555-555555555555',false);
do $$
begin
  begin
    perform public.workflow_assign_report(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      '22222222-2222-4222-8222-222222222222','unauthorized'
    );
    raise exception 'AUTH-02 failed: user without role assigned a report';
  exception when insufficient_privilege then null;
  end;
end $$;

-- Operator assigns the processor and creates a task; same account retains reviewer role.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_assign_report(
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 '22222222-2222-4222-8222-222222222222','CI assignment'
);
select public.workflow_create_task(
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 '22222222-2222-4222-8222-222222222222',
 'processing','Xử lý nội dung kiểm thử','Task CI',now() + interval '1 day'
);

-- Assigned processor can read only their assigned report, not an unrelated case.
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $processor_scope$
begin
  if not exists(select 1 from public.reports where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') then
    raise exception 'PRIV-REPORT-01 failed: assigned processor cannot read assigned report';
  end if;
  if exists(select 1 from public.reports where id='dddddddd-dddd-4ddd-8ddd-dddddddddddd') then
    raise exception 'PRIV-REPORT-02 failed: assigned processor can read unassigned report';
  end if;
end
$processor_scope$;

-- Assigned processor cannot see a relation to a report outside their access scope.
do $relation_privacy$
begin
  if exists (
    select 1 from public.report_relations
    where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and related_report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd'
  ) then
    raise exception 'PRIV-REL-01 failed: relation metadata leaked across report scopes';
  end if;
end
$relation_privacy$;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $relation_operator$
begin
  if not exists (
    select 1 from public.report_relations
    where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and related_report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd'
  ) then
    raise exception 'PRIV-REL-02 failed: operator cannot see cross-report relation';
  end if;
end
$relation_operator$;

-- Reviewer-only user can read a pending review case and its outcome, but not an unrelated case.
set role authenticated;
select set_config('request.jwt.claim.sub','66666666-6666-4666-8666-666666666666',false);
do $reviewer_scope$
begin
  if not exists (
    select 1 from public.reports
    where id='c6c6c6c6-c6c6-46c6-86c6-c6c6c6c6c6c6'
  ) then
    raise exception 'PRIV-REVIEWER-01 failed: reviewer cannot read a pending-review report';
  end if;
  if not exists (
    select 1 from public.report_outcomes
    where report_id='c6c6c6c6-c6c6-46c6-86c6-c6c6c6c6c6c6'
  ) then
    raise exception 'PRIV-REVIEWER-02 failed: reviewer cannot read pending outcome';
  end if;
  if exists (
    select 1 from public.reports
    where id='dddddddd-dddd-4ddd-8ddd-dddddddddddd'
  ) then
    raise exception 'PRIV-REVIEWER-03 failed: reviewer can read unrelated report';
  end if;
end
$reviewer_scope$;
reset role;

-- Operator cannot self-promote to system_admin through the public RPC.
do $$
begin
  begin
    perform public.workflow_admin_set_user_role(
      '11111111-1111-4111-8111-111111111111','system_admin',true,'self promotion test'
    );
    raise exception 'AUTH-09 failed: self-promotion succeeded';
  exception when insufficient_privilege then null;
  end;
end $$;

-- An assigned processor cannot submit an outcome while a sent agency transfer is awaiting response.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_assign_report(
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
 '22222222-2222-4222-8222-222222222222','Transfer lifecycle test'
);
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_create_transfer(
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
 '33333333-3333-4333-8333-333333333333',
 'Cơ quan kiểm thử','REF-SMOKE',now() + interval '1 day'
);
do $transfer_capture$
begin
  if not exists(select 1 from public.report_transfers
    where report_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and status='draft') then
    raise exception 'STATE-08 failed: draft transfer missing';
  end if;
end
$transfer_capture$;
select set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',false);
select public.workflow_update_transfer(
 (select id from public.report_transfers where report_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' order by created_at desc limit 1),
 'sent',null
);
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $awaiting_agency$
begin
  begin
    perform public.workflow_submit_outcome(
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      'Không được gửi kết quả khi cơ quan chưa phản hồi.',null
    );
    raise exception 'STATE-08 failed: outcome accepted while awaiting agency';
  exception when invalid_parameter_value then null;
  end;
end
$awaiting_agency$;
select set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',false);
select public.workflow_update_transfer(
 (select id from public.report_transfers where report_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' order by created_at desc limit 1),
 'acknowledged',null
);
select public.workflow_update_transfer(
 (select id from public.report_transfers where report_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' order by created_at desc limit 1),
 'responded','Cơ quan đã phản hồi trong kiểm thử.'
);
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select public.workflow_submit_outcome(
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
 'Đã tiếp nhận phản hồi của cơ quan và hoàn thành xử lý.',null
);
reset role;

-- Processor can submit outcome only for the assigned case, not a different report.
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $$
begin
  begin
    perform public.workflow_submit_outcome(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd','Cross-case outcome must be rejected',null
    );
    raise exception 'AUTH-05 failed: cross-report outcome submission succeeded';
  exception when insufficient_privilege then null;
  end;
end $$;
select public.workflow_submit_outcome(
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Kết quả xử lý hồ sơ thử nghiệm đã hoàn thành.',null
);

-- Assigned processor updates own task; completed task cannot be reopened.
do $$
declare v_task uuid;
begin
  select id into v_task from public.report_tasks
  where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  order by created_at desc limit 1;
  perform public.workflow_update_task(v_task,'completed','CI complete');
  begin
    perform public.workflow_update_task(v_task,'open','must be rejected');
    raise exception 'STATE-09 failed: completed task reopened';
  exception when invalid_parameter_value then null;
  end;
end $$;

-- A separate reviewer checks the outcome; the operator then approves closure.
set role authenticated;
select set_config('request.jwt.claim.sub','66666666-6666-4666-8666-666666666666',false);
select public.workflow_review_outcome(
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 (select id from public.report_outcomes where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' order by created_at desc limit 1),
 'approved','Reviewer account verifies the outcome.'
);
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_approve_closure(
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 (select id from public.report_reviews where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' order by reviewed_at desc limit 1),
 'Operator approves closure after reviewer verification.'
);
reset role;

-- The reviewer who checked the case can inspect the resulting closure record.
set role authenticated;
select set_config('request.jwt.claim.sub','66666666-6666-4666-8666-666666666666',false);
do $reviewer_closure_visibility$
begin
  if not exists (
    select 1 from public.report_closures
    where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and approved_by='11111111-1111-4111-8111-111111111111'
  ) then
    raise exception 'PRIV-CLOSURE failed: reviewer cannot read closure approved by operator';
  end if;
end
$reviewer_closure_visibility$;
reset role;

-- A reviewer with no review history must not inherit access to a closed case.
insert into public.user_roles(user_id,role_key,is_active,assigned_by)
values ('55555555-5555-4555-8555-555555555555','reviewer',true,
        '11111111-1111-4111-8111-111111111111')
on conflict (user_id,role_key) do update set is_active=true;
set role authenticated;
select set_config('request.jwt.claim.sub','55555555-5555-4555-8555-555555555555',false);
do $unrelated_reviewer_cannot_read_closure$
begin
  if exists(select 1 from public.reports
      where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')
    or exists(select 1 from public.report_closures
      where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') then
    raise exception 'PRIV-CLOSURE failed: unrelated reviewer can read a closed case';
  end if;
end
$unrelated_reviewer_cannot_read_closure$;
reset role;
delete from public.user_roles
where user_id='55555555-5555-4555-8555-555555555555' and role_key='reviewer';
-- Explicitly restore and assert the operator fixture before continuing unrelated smoke tests.
update public.user_roles set is_active=true
where user_id='11111111-1111-4111-8111-111111111111' and role_key='operator';
do $operator_fixture_restored$
begin
  if not exists (
    select 1 from public.user_roles
    where user_id='11111111-1111-4111-8111-111111111111'
      and role_key='operator' and is_active
  ) then
    raise exception 'CI fixture error: operator role is not active after reviewer isolation test';
  end if;
end
$operator_fixture_restored$;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);

-- Public updates must remain draft until explicitly published.
select public.workflow_create_public_update(
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Thông tin tiến độ công khai trong môi trường kiểm thử.'
);
do $$
declare v_update uuid;
begin
  select id into v_update from public.report_public_updates
  where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  order by created_at desc limit 1;
  if (select is_published from public.report_public_updates where id=v_update) then
    raise exception 'PRIV-03 failed: update was published by default';
  end if;
  perform public.workflow_publish_public_update(v_update);
end $$;

-- Citizen lookup returns only whitelisted public fields and only for matching secret.
set role anon;
do $$
begin
  if not exists (
    select 1 from public.lookup_report_public_updates('NXS-AAAA000001',repeat('a',64))
    where report_code='NXS-AAAA000001'
  ) then raise exception 'PRIV-04 failed: published update unavailable'; end if;
  if exists (
    select 1 from public.lookup_report_public_updates('NXS-AAAA000001',repeat('c',64))
  ) then raise exception 'PRIV-02 failed: wrong secret exposed public update'; end if;
  if has_table_privilege('anon','public.report_events','SELECT') then
    raise exception 'PRIV-05 failed: anon has direct event table access';
  end if;
end $$;
reset role;

-- The invoker wrapper must also work for authenticated citizens; its internal SECURITY DEFINER target needs EXECUTE.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $authenticated_public_lookup$
begin
  if not exists (
    select 1 from public.lookup_report_public_updates('NXS-AAAA000001',repeat('a',64))
    where report_code='NXS-AAAA000001'
  ) then raise exception 'PRIV-04A failed: authenticated public lookup unavailable'; end if;
  if exists (
    select 1 from public.lookup_report_public_updates('NXS-AAAA000001',repeat('c',64))
  ) then raise exception 'PRIV-02A failed: authenticated wrong secret exposed public update'; end if;
end
$authenticated_public_lookup$;
reset role;

-- A related new case receives a server-generated code and one-time secret; source contact/secret are never copied.
-- Capture the RPC result under the authenticated caller, then verify the stored hash as the test owner.
create temporary table related_case_result (
  report_id uuid, report_code text, lookup_secret text
);
grant insert, select on pg_temp.related_case_result to authenticated;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
insert into pg_temp.related_case_result
select * from public.workflow_create_related_report(
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'Khác',
  'Phản ánh mới có nội dung độc lập, liên quan tới hồ sơ trước đó.',
  'Khu vực kiểm thử A mở rộng',
  null
);
reset role;
do $related$
declare v_new record; v_hash text;
begin
  select * into v_new from pg_temp.related_case_result;
  if left(v_new.report_code,4) <> 'NXS-' or char_length(v_new.report_code) <> 14 then
    raise exception 'REL-01 failed: invalid generated report code';
  end if;
  if v_new.lookup_secret !~ ('^[a-f0-9]{48}' || chr(36)) then
    raise exception 'REL-02 failed: invalid one-time secret';
  end if;
  select lookup_secret_hash into v_hash from public.reports where id=v_new.report_id;
  if v_hash <> encode(extensions.digest(convert_to(v_new.lookup_secret,'UTF8'),'sha256'),'hex') then
    raise exception 'REL-03 failed: server did not store the matching secret hash';
  end if;
  if exists(select 1 from public.reports where id=v_new.report_id
    and contact='LIÊN HỆ RIÊNG TƯ KHÔNG ĐƯỢC SAO CHÉP') then
    raise exception 'REL-04 failed: source contact was copied';
  end if;
  if not exists(select 1 from public.report_relations
    where report_id=v_new.report_id and related_report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and relation_type='related_to') then
    raise exception 'REL-05 failed: relation missing';
  end if;
  if exists(select 1 from public.report_events
    where report_id in (v_new.report_id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')
      and details::text like '%' || v_new.lookup_secret || '%') then
    raise exception 'REL-06 failed: plaintext lookup secret leaked into audit';
  end if;
end
$related$;
drop table pg_temp.related_case_result;

-- Reopened cases retain prior closure history and can be closed again on a new outcome.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_reopen_report(
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'Có thông tin mới cần kiểm tra lại kết quả xử lý.'
);
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select public.workflow_submit_outcome(
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'Kết quả cập nhật sau khi mở lại hồ sơ, có căn cứ bổ sung.',
  'Bằng chứng bổ sung trong kiểm thử.'
);
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_review_outcome(
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  (select id from public.report_outcomes where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' order by created_at desc,id desc limit 1),
  'approved','Review after reopening'
);
select public.workflow_approve_closure(
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  (select id from public.report_reviews where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' order by reviewed_at desc,id desc limit 1),
  'Phê duyệt đóng lại sau khi đã xử lý thông tin bổ sung.'
);
do $reclose$
begin
  if (select count(*) from public.report_closures
      where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') <> 2 then
    raise exception 'STATE-REOPEN-01 failed: expected two immutable closure records';
  end if;
  if (select workflow_status from public.reports
      where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') <> 'closed' then
    raise exception 'STATE-REOPEN-02 failed: report did not return to closed';
  end if;
end
$reclose$;
reset role;

-- system_admin fixture can manage deadline policy, but cannot be confused with operator.
set role authenticated;
select set_config('request.jwt.claim.sub','44444444-4444-4444-8444-444444444444',false);
do $$
declare v_policy uuid;
begin
  v_policy := public.workflow_admin_create_deadline_policy('CI policy','Khác',24);
  if not exists(select 1 from public.deadline_policies where id=v_policy and is_active) then
    raise exception 'deadline policy create failed';
  end if;
  perform public.workflow_admin_deactivate_deadline_policy(v_policy,'CI deactivation');
  if exists(select 1 from public.deadline_policies where id=v_policy and is_active) then
    raise exception 'deadline policy deactivation failed';
  end if;
end $$;

-- SECURITY-01: every exposed SECURITY DEFINER RPC must revoke EXECUTE from PUBLIC.
do $public_acl$
declare r record;
begin
  for r in
    select p.oid, p.proname, p.proacl, p.proowner
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public'
      and (p.proname like 'workflow_%' or p.proname='lookup_report_public_updates')
      and p.prosecdef
  loop
    if exists (
      select 1
      from aclexplode(coalesce(r.proacl,acldefault('f',r.proowner))) acl
      where acl.grantee=0 and acl.privilege_type='EXECUTE'
    ) then
      raise exception 'SECURITY-01 failed: PUBLIC retains EXECUTE on public.%',r.proname;
    end if;
  end loop;
end
$public_acl$;

-- SECURITY-02: system_admin is configuration-only; operator cannot administer roles.
set role authenticated;
select set_config('request.jwt.claim.sub','44444444-4444-4444-8444-444444444444',false);
do $admin_scope$
begin
  begin
    perform public.workflow_assign_report(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      '22222222-2222-4222-8222-222222222222',
      'system_admin must not act as operator'
    );
    raise exception 'SECURITY-02 failed: system_admin gained operator permission';
  exception when insufficient_privilege then null;
  end;
end
$admin_scope$;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $operator_scope$
begin
  begin
    perform public.workflow_admin_set_user_role(
      '22222222-2222-4222-8222-222222222222','processor',false,
      'operator must not administer roles'
    );
    raise exception 'SECURITY-02 failed: operator gained system_admin permission';
  exception when insufficient_privilege then null;
  end;
end
$operator_scope$;
reset role;

-- Direct browser mutation of append-only history must fail.
do $$
begin
  begin
    update public.report_events set details='{}'::jsonb
    where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    raise exception 'AUDIT-02 failed: event mutation succeeded';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- Legacy reports status is not rewritten by workflow status transitions.
do $$
begin
  if (select status from public.reports where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') <> 'received' then
    raise exception 'DATA compatibility failed: legacy status unexpectedly changed';
  end if;
  if (select workflow_status from public.reports where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') <> 'closed' then
    raise exception 'closure workflow status was not persisted';
  end if;
end $$;

-- Citizen lookup must reflect public workflow states, not stale legacy status values.
-- These IDs are deliberately separate from pre-migration and concurrency sentinels.
insert into public.reports(
  id,report_code,category,description,location_text,status,lookup_secret_hash,workflow_status
) values
 ('16161616-1616-4161-8161-161616161616','NXS-1616161616','Khác',
  'Hồ sơ kiểm thử ánh xạ trạng thái đã đóng.','Khu vực kiểm thử 16',
  'received',repeat('6',64),'closed'),
 ('17171717-1717-4171-8171-171717171717','NXS-1717171717','Khác',
  'Hồ sơ kiểm thử trạng thái bị từ chối.','Khu vực kiểm thử 17',
  'processing',repeat('7',64),'rejected'),
 ('18181818-1818-4181-8181-181818181818','NXS-1818181818','Khác',
  'Hồ sơ kiểm thử trạng thái chờ cơ quan.','Khu vực kiểm thử 18',
  'processing',repeat('8',64),'awaiting_agency'),
 ('19191919-1919-4191-8191-191919191919','NXS-1919191919','Khác',
  'Hồ sơ kiểm thử trạng thái đang xác minh.','Khu vực kiểm thử 19',
  'received',repeat('9',64),'checking');

insert into public.report_public_updates(report_id,author_id,content,is_published,published_at)
values (
 '18181818-1818-4181-8181-181818181818',
 '11111111-1111-4111-8111-111111111111',
 'Đã chuyển hồ sơ đến cơ quan có thẩm quyền và đang theo dõi phản hồi.',
 true, now()
);

set role anon;
do $public_update_status$
begin
  if (select public_status from public.lookup_report_public_updates(
       'NXS-1818181818',repeat('8',64)
     ) limit 1) <> 'transferred' then
    raise exception 'PUBLIC-UPDATE-01 failed: published update status differs from citizen lookup';
  end if;
end
$public_update_status$;
reset role;

do $public_status$
begin
  if (select status from public.lookup_report_status('NXS-1616161616',repeat('6',64))) <> 'resolved' then
    raise exception 'PUBLIC-STATUS-01 failed: closed workflow was not mapped to resolved';
  end if;
  if (select status from public.lookup_report_status('NXS-1717171717',repeat('7',64))) <> 'rejected' then
    raise exception 'PUBLIC-STATUS-02 failed: rejected workflow was not disclosed accurately';
  end if;
  if (select status from public.lookup_report_status('NXS-1818181818',repeat('8',64))) <> 'transferred' then
    raise exception 'PUBLIC-STATUS-03 failed: awaiting_agency was not mapped to transferred';
  end if;
  if (select status from public.lookup_report_status('NXS-1919191919',repeat('9',64))) <> 'verifying' then
    raise exception 'PUBLIC-STATUS-04 failed: checking was not mapped to verifying';
  end if;
  if exists (
    select 1 from public.lookup_report_status('NXS-1616161616',repeat('0',64))
  ) then
    raise exception 'PUBLIC-STATUS-05 failed: lookup returned data for an incorrect secret';
  end if;
end
$public_status$;

-- Existing citizen status lookup also remains an invoker wrapper around the secret-gated internal function.
do $legacy_lookup_security$
begin
  if (select prosecdef from pg_proc where oid='public.lookup_report_status(text,text)'::regprocedure) then
    raise exception 'SECURITY check failed: public.lookup_report_status must be SECURITY INVOKER';
  end if;
  if not (select prosecdef from pg_proc where oid='ninh_xa_internal.lookup_report_status(text,text)'::regprocedure) then
    raise exception 'SECURITY check failed: internal lookup_report_status must be SECURITY DEFINER';
  end if;
  if not has_function_privilege('anon','public.lookup_report_status(text,text)','EXECUTE')
     or not has_function_privilege('anon','ninh_xa_internal.lookup_report_status(text,text)','EXECUTE') then
    raise exception 'SECURITY check failed: secret-gated legacy lookup must remain callable by anon';
  end if;
end
$legacy_lookup_security$;

-- Public RPCs must be SECURITY INVOKER; privileged implementations stay in the unexposed schema.
do $security$
declare r record;
begin
  for r in
    select p.oid,p.proname,p.prosecdef,p.proconfig
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname like 'workflow_%'
  loop
    if r.prosecdef then
      raise exception 'SECURITY check failed: public.% must not be SECURITY DEFINER',r.proname;
    end if;
    if not coalesce(r.proconfig @> array['search_path=""']::text[],false) then
      raise exception 'SECURITY check failed: public.% does not pin an empty search_path (%)',r.proname,r.proconfig;
    end if;
    if has_function_privilege('anon',r.oid,'EXECUTE') then
      raise exception 'SECURITY check failed: anon can execute public.%',r.proname;
    end if;
    if not has_function_privilege('authenticated',r.oid,'EXECUTE') then
      raise exception 'SECURITY check failed: authenticated cannot execute public.%',r.proname;
    end if;
  end loop;
  for r in
    select p.oid,p.proname,p.prosecdef,p.proconfig
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='ninh_xa_internal' and p.proname like 'workflow_%'
  loop
    if not r.prosecdef then
      raise exception 'SECURITY check failed: internal workflow.% must be SECURITY DEFINER',r.proname;
    end if;
    if not coalesce(r.proconfig @> array['search_path=""']::text[],false) then
      raise exception 'SECURITY check failed: internal workflow.% does not pin empty search_path',r.proname;
    end if;
    if has_function_privilege('anon',r.oid,'EXECUTE') then
      raise exception 'SECURITY check failed: anon can execute internal workflow.%',r.proname;
    end if;
    if not has_function_privilege('authenticated',r.oid,'EXECUTE') then
      raise exception 'SECURITY check failed: authenticated cannot execute internal workflow.%',r.proname;
    end if;
  end loop;
  if has_function_privilege('anon','ninh_xa_internal.require_workflow_role(text)','EXECUTE')
     or has_function_privilege('authenticated','ninh_xa_internal.require_workflow_role(text)','EXECUTE') then
    raise exception 'SECURITY check failed: private role assertion helper is callable by browser roles';
  end if;
  if not has_function_privilege('anon','public.lookup_report_public_updates(text,text)','EXECUTE')
     or not has_function_privilege('anon','ninh_xa_internal.lookup_report_public_updates(text,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.lookup_report_public_updates(text,text)','EXECUTE')
     or not has_function_privilege('authenticated','ninh_xa_internal.lookup_report_public_updates(text,text)','EXECUTE') then
    raise exception 'SECURITY check failed: secret-gated public lookup lacks anon/authenticated execution grants';
  end if;
  if (select prosecdef from pg_proc where oid='public.lookup_report_public_updates(text,text)'::regprocedure) then
    raise exception 'SECURITY check failed: public lookup wrapper must be SECURITY INVOKER';
  end if;
  if not (select prosecdef from pg_proc where oid='ninh_xa_internal.lookup_report_public_updates(text,text)'::regprocedure) then
    raise exception 'SECURITY check failed: internal secret-gated lookup must be SECURITY DEFINER';
  end if;
end
$security$;

-- Verify the append-only trigger itself, not only the absence of browser UPDATE grants.
do $append_only$
begin
  begin
    update public.report_events set details = '{}'::jsonb
    where report_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    raise exception 'AUDIT trigger failed: report_events was modified';
  exception when insufficient_privilege then null;
  end;
end
$append_only$;

select 'workflow V1.1 supplementary smoke tests passed' as result;
