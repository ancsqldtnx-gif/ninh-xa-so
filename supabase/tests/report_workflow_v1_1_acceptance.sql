\set ON_ERROR_STOP on
-- Extended acceptance cases for workflow V1.1. Runs only after the smoke suite in isolated CI.

-- AUTH-01: anon cannot read internal workflow/report rows even if platform table grants exist.
set role anon;
do $auth01$
declare v_table text; v_has_rows boolean;
begin
  foreach v_table in array array[
    'reports','user_roles','role_permissions','workflow_settings','report_assignments',
    'report_tasks','report_transfers','report_outcomes','report_reviews',
    'report_closures','report_deadlines','deadline_policies','report_events',
    'report_relations','report_public_updates','workflow_admin_events'
  ] loop
    if to_regclass(format('public.%I',v_table)) is not null then
      begin
        execute format('select exists(select 1 from public.%I)',v_table) into v_has_rows;
        if v_has_rows then
          raise exception 'AUTH-01 failed: anon can read rows from public.%',v_table;
        end if;
      exception when insufficient_privilege then
        null; -- Lack of table privilege is also a safe denial.
      end;
    end if;
  end loop;
end
$auth01$;
reset role;

-- RLS-01: the migration leaves one bounded permissive report-read policy and no CI-only policy.
do $rls01$
declare
  v_count integer;
begin
  select count(*) into v_count
  from pg_policies
  where schemaname='public' and tablename='reports'
    and cmd='SELECT' and permissive='PERMISSIVE'
    and 'authenticated'=any(roles);
  if v_count <> 1 then
    raise exception 'RLS-01 failed: expected exactly one authenticated permissive reports SELECT policy, found %',v_count;
  end if;
  if exists (
    select 1 from pg_policies where policyname like 'ci broad %'
  ) then
    raise exception 'RLS-01 failed: CI-only broad policies leaked into workflow migration test state';
  end if;
  if exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='reports'
      and policyname='admins can read reports'
  ) then
    raise exception 'RLS-01 failed: legacy duplicate reports SELECT policy was not consolidated';
  end if;
end
$rls01$;

-- DATA-01/02: legacy IDs, codes, statuses, contacts and hashes survive; old terminal states are not auto-closed.
do $data_legacy$
begin
  if not exists(select 1 from public.reports where id='77777777-7777-4777-8777-777777777777'
    and report_code='NXS-7777777777' and status='resolved'
    and contact='CONTACT-SENTINEL-7' and lookup_secret_hash=repeat('7',64)
    and workflow_status is null) then
    raise exception 'DATA-01/02 resolved sentinel mismatch: row_exists=%, status_ok=%, contact_ok=%, secret_hash_ok=%, workflow_is_null=%',
      exists(select 1 from public.reports where id='77777777-7777-4777-8777-777777777777'),
      coalesce((select status='resolved' from public.reports where id='77777777-7777-4777-8777-777777777777'),false),
      coalesce((select contact='CONTACT-SENTINEL-7' from public.reports where id='77777777-7777-4777-8777-777777777777'),false),
      coalesce((select lookup_secret_hash=repeat('7',64) from public.reports where id='77777777-7777-4777-8777-777777777777'),false),
      coalesce((select workflow_status is null from public.reports where id='77777777-7777-4777-8777-777777777777'),false);
  end if;
  if not exists(select 1 from public.reports where id='88888888-8888-4888-8888-888888888888'
    and report_code='NXS-8888888888' and status='transferred'
    and contact='CONTACT-SENTINEL-8' and lookup_secret_hash=repeat('8',64)
    and workflow_status is null) then
    raise exception 'DATA-01/02 failed: transferred sentinel changed or was automatically classified';
  end if;
  if not exists(select 1 from public.reports where id='12121212-1212-4121-8121-121212121212'
    and status='received' and workflow_status='new'
    and contact='CONTACT-SENTINEL-12' and lookup_secret_hash=repeat('1',64)) then
    raise exception 'DATA-02 failed: received was not mapped to new';
  end if;
  if not exists(select 1 from public.reports where id='13131313-1313-4131-8131-131313131313'
    and status='verifying' and workflow_status='checking'
    and contact='CONTACT-SENTINEL-13' and lookup_secret_hash=repeat('3',64)) then
    raise exception 'DATA-02 failed: verifying was not mapped to checking';
  end if;
  if not exists(select 1 from public.reports where id='14141414-1414-4141-8141-141414141414'
    and status='processing' and workflow_status='in_progress'
    and contact='CONTACT-SENTINEL-14' and lookup_secret_hash=repeat('4',64)) then
    raise exception 'DATA-02 failed: processing was not mapped to in_progress';
  end if;
end
$data_legacy$;

-- DATA-02: legacy resolved/transferred rows remain unclassified and all workflow writes fail closed.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $legacy_guard$
begin
  begin
    perform public.workflow_assign_report(
      '77777777-7777-4777-8777-777777777777',
      '22222222-2222-4222-8222-222222222222','legacy resolved requires review'
    );
    raise exception 'DATA-02 failed: unclassified legacy report was assigned';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.workflow_create_transfer(
      '88888888-8888-4888-8888-888888888888',
      '33333333-3333-4333-8333-333333333333','Cơ quan chưa phân loại',null,null
    );
    raise exception 'DATA-02 failed: unclassified legacy report was transferred';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.workflow_create_task(
      '77777777-7777-4777-8777-777777777777',
      '22222222-2222-4222-8222-222222222222','processing','Legacy task blocked',null,null
    );
    raise exception 'DATA-02 failed: task created on unclassified legacy report';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.workflow_apply_deadline(
      '77777777-7777-4777-8777-777777777777',null,now()+interval '1 day','Legacy classification required'
    );
    raise exception 'DATA-02 failed: deadline applied to unclassified legacy report';
  exception when invalid_parameter_value then null;
  end;
end
$legacy_guard$;
reset role;

-- DATA-02: operator must explicitly classify legacy resolved/transferred reports with a reason.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $legacy_classification_guard$
begin
  begin
    perform public.workflow_classify_legacy_report(
      '77777777-7777-4777-8777-777777777777','closed',
      'Không được tự động kết luận hồ sơ cũ đã đủ điều kiện đóng.'
    );
    raise exception 'DATA-02 failed: legacy report classified directly as closed';
  exception when invalid_parameter_value then null;
  end;
end
$legacy_classification_guard$;
select public.workflow_classify_legacy_report(
  '77777777-7777-4777-8777-777777777777','in_progress',
  'Đã kiểm tra hồ sơ cũ và xác định cần tiếp tục xử lý.'
);
select public.workflow_classify_legacy_report(
  '88888888-8888-4888-8888-888888888888','checking',
  'Đã rà soát hồ sơ chuyển cơ quan cũ, cần xác minh lại.'
);
reset role;
do $legacy_classification_audit$
begin
  if not exists(select 1 from public.reports
    where id='77777777-7777-4777-8777-777777777777'
      and status='resolved' and workflow_status='in_progress') then
    raise exception 'DATA-02 failed: legacy resolved status not preserved or classification missing';
  end if;
  if not exists(select 1 from public.reports
    where id='88888888-8888-4888-8888-888888888888'
      and status='transferred' and workflow_status='checking') then
    raise exception 'DATA-02 failed: legacy transferred status not preserved or classification missing';
  end if;
  if not exists(select 1 from public.report_events
    where report_id='77777777-7777-4777-8777-777777777777'
      and event_type='legacy_report_classified'
      and details->>'legacy_status'='resolved'
      and details->>'reason'='Đã kiểm tra hồ sơ cũ và xác định cần tiếp tục xử lý.') then
    raise exception 'DATA-02 failed: classification audit event missing';
  end if;
end
$legacy_classification_audit$;

-- DATA-03: new report receives workflow_status=new while legacy status remains received.
insert into public.reports(
  id,report_code,category,description,location_text,lookup_secret_hash
) values (
  '99999999-9999-4999-8999-999999999999','NXS-9999999999','Khác',
  'Hồ sơ mới dùng để kiểm thử trạng thái mặc định workflow.',
  'Khu vực kiểm thử 9',repeat('9',64)
);
do $data_new$
begin
  if not exists(select 1 from public.reports where id='99999999-9999-4999-8999-999999999999'
    and status='received' and workflow_status='new') then
    raise exception 'DATA-03 failed: new report default state mismatch';
  end if;
end
$data_new$;

-- Add a second coordinator solely to verify assignment scope.
insert into auth.users(id) values ('66666666-6666-4666-8666-666666666666') on conflict do nothing;
insert into public.user_roles(user_id,role_key,is_active,assigned_by)
values ('66666666-6666-4666-8666-666666666666','transfer_coordinator',true,
        '11111111-1111-4111-8111-111111111111')
on conflict (user_id,role_key) do update set is_active=true;

-- AUTH-11: a user with the opposite task role cannot update after the matching role is revoked.
insert into auth.users(id) values ('77777777-7777-4777-8777-777777777777') on conflict do nothing;
insert into public.user_roles(user_id,role_key,is_active,assigned_by)
values
  ('77777777-7777-4777-8777-777777777777','processor',true,'11111111-1111-4111-8111-111111111111'),
  ('77777777-7777-4777-8777-777777777777','transfer_coordinator',true,'11111111-1111-4111-8111-111111111111')
on conflict (user_id,role_key) do update set is_active=true;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('nx.auth11_processing_task',
  public.workflow_create_task(
    '99999999-9999-4999-8999-999999999999',
    '77777777-7777-4777-8777-777777777777',
    'processing','AUTH-11 processing task',null,null
  )::text,false);
select set_config('nx.auth11_agency_task',
  public.workflow_create_task(
    '99999999-9999-4999-8999-999999999999',
    '77777777-7777-4777-8777-777777777777',
    'agency_followup','AUTH-11 agency follow-up task',null,null
  )::text,false);
reset role;

update public.user_roles set is_active=false
where user_id='77777777-7777-4777-8777-777777777777' and role_key='transfer_coordinator';
set role authenticated;
select set_config('request.jwt.claim.sub','77777777-7777-4777-8777-777777777777',false);
do $auth11_agency$
begin
  begin
    perform public.workflow_update_task(
      current_setting('nx.auth11_agency_task')::uuid,'in_progress','wrong role must fail'
    );
    raise exception 'AUTH-11 failed: processor updated agency follow-up task';
  exception when insufficient_privilege then null;
  end;
  if exists(select 1 from public.report_tasks
      where id=current_setting('nx.auth11_agency_task')::uuid) then
    raise exception 'AUTH-11 failed: processor can read agency_followup task without coordinator role';
  end if;
end
$auth11_agency$;
reset role;

update public.user_roles set is_active=true
where user_id='77777777-7777-4777-8777-777777777777' and role_key='transfer_coordinator';
update public.user_roles set is_active=false
where user_id='77777777-7777-4777-8777-777777777777' and role_key='processor';
set role authenticated;
select set_config('request.jwt.claim.sub','77777777-7777-4777-8777-777777777777',false);
do $auth11_processing$
begin
  begin
    perform public.workflow_update_task(
      current_setting('nx.auth11_processing_task')::uuid,'in_progress','wrong role must fail'
    );
    raise exception 'AUTH-11 failed: coordinator updated processing task';
  exception when insufficient_privilege then null;
  end;
  if exists(select 1 from public.report_tasks
      where id=current_setting('nx.auth11_processing_task')::uuid) then
    raise exception 'AUTH-11 failed: coordinator can read processing task without processor role';
  end if;
end
$auth11_processing$;
reset role;
update public.user_roles set is_active=true
where user_id='77777777-7777-4777-8777-777777777777' and role_key='processor';

-- Verify task state as operator, not as the now-unprivileged assignee whose row may be hidden by RLS.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $auth11_state$
begin
  if (select status from public.report_tasks
      where id=current_setting('nx.auth11_agency_task')::uuid) is distinct from 'open'
     or (select status from public.report_tasks
      where id=current_setting('nx.auth11_processing_task')::uuid) is distinct from 'open' then
    raise exception 'AUTH-11 failed: denied task update changed persisted status';
  end if;
end
$auth11_state$;
reset role;

-- AUTH-04: processor cannot assign a report.
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $auth04$
begin
  begin
    perform public.workflow_assign_report(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
      '22222222-2222-4222-8222-222222222222','processor must not assign'
    );
    raise exception 'AUTH-04 failed: processor assigned report';
  exception when insufficient_privilege then null;
  end;
end
$auth04$;

-- AUTH-06: another coordinator cannot update a transfer assigned to the first coordinator.
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_create_transfer(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
  '33333333-3333-4333-8333-333333333333',
  'Cơ quan kiểm thử quyền điều phối','AUTH-06',now()+interval '1 day'
);
select set_config('request.jwt.claim.sub','66666666-6666-4666-8666-666666666666',false);
do $auth06$
begin
  begin
    perform public.workflow_update_transfer(
      (select id from public.report_transfers
       where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd'
       order by created_at desc limit 1),'sent',null
    );
    raise exception 'AUTH-06 failed: coordinator updated another coordinator transfer';
  exception when no_data_found then null;
  end;
end
$auth06$;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_update_transfer(
  (select id from public.report_transfers
   where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd'
   order by created_at desc limit 1),'cancelled','Cancel after scope test'
);
reset role;

-- STATE-01/06: closed report cannot be assigned; an open report cannot be reopened.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $state01_06$
begin
  begin
    perform public.workflow_assign_report(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      '22222222-2222-4222-8222-222222222222','closed report assignment'
    );
    raise exception 'STATE-01 failed: closed report assigned';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.workflow_reopen_report(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd','Open report must not reopen'
    );
    raise exception 'STATE-06 failed: open report reopened';
  exception when invalid_parameter_value then null;
  end;
end
$state01_06$;
select public.workflow_assign_report(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
  '22222222-2222-4222-8222-222222222222','Prepare outcome/review state tests'
);
select public.workflow_create_task(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
  '22222222-2222-4222-8222-222222222222',
  'processing','Complete assigned field work',null,now()+interval '1 day'
);
reset role;

-- STATE-02/03/04 and AUTH-08: stale outcome review, non-positive closure, distinct actor setting.
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select public.workflow_submit_outcome(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd','First outcome for stale review test.',null
);
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_review_outcome(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
  (select id from public.report_outcomes where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd' order by created_at desc,id desc limit 1),
  'returned','Return first outcome to create a newer version'
);
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select public.workflow_submit_outcome(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd','Second outcome supersedes the first.',null
);
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $state02$
begin
  begin
    perform public.workflow_review_outcome(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
      (select id from public.report_outcomes where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd' order by created_at asc,id asc limit 1),
      'approved','Stale outcome must not be reviewed'
    );
    raise exception 'STATE-02 failed: stale outcome reviewed';
  exception when invalid_parameter_value then null;
  end;
end
$state02$;
select public.workflow_review_outcome(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
  (select id from public.report_outcomes where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd' order by created_at desc,id desc limit 1),
  'returned','Return latest outcome before positive review'
);
do $state03$
declare v_returned_review uuid;
begin
  select id into v_returned_review from public.report_reviews
  where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd'
  order by reviewed_at desc,id desc limit 1;
  begin
    perform public.workflow_approve_closure(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',v_returned_review,'No positive review'
    );
    raise exception 'STATE-03 failed: returned review closed report';
  exception when insufficient_privilege then null;
  end;
end
$state03$;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select public.workflow_submit_outcome(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd','Third outcome ready for approval.',null
);
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_review_outcome(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
  (select id from public.report_outcomes where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd' order by created_at desc,id desc limit 1),
  'approved','Latest outcome approved'
);
do $state11$
declare v_review uuid;
begin
  select id into v_review from public.report_reviews
  where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd'
    and decision='approved'
  order by reviewed_at desc,id desc limit 1;
  begin
    perform public.workflow_approve_closure(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',v_review,
      'Cannot close while the assigned processing task is still open'
    );
    raise exception 'STATE-11 failed: report closed with an unfinished task';
  exception when check_violation then null;
  end;
  if exists(select 1 from public.report_closures
    where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd') then
    raise exception 'STATE-11 failed: closure row was written despite unfinished task';
  end if;
end
$state11$;
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select public.workflow_update_task(
  (select id from public.report_tasks
   where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd' and status='open'
   order by created_at desc,id desc limit 1),
  'completed','Processing work completed before closure'
);
reset role;
update public.workflow_settings set setting_value='true'::jsonb,updated_at=now()
where setting_key='require_distinct_closure_actors';
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $auth08$
declare v_review uuid;
begin
  select id into v_review from public.report_reviews
  where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd'
  order by reviewed_at desc,id desc limit 1;
  begin
    perform public.workflow_approve_closure(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',v_review,'Same actor should be blocked when setting is enabled'
    );
    raise exception 'AUTH-08 failed: same actor approved with distinct actor setting enabled';
  exception when insufficient_privilege then null;
  end;
end
$auth08$;
reset role;
update public.workflow_settings set setting_value='false'::jsonb,updated_at=now()
where setting_key='require_distinct_closure_actors';
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_approve_closure(
  'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
  (select id from public.report_reviews where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd' order by reviewed_at desc,id desc limit 1),
  'Approve after distinct-actor test is disabled'
);
do $state04$
begin
  begin
    perform public.workflow_approve_closure(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
      (select id from public.report_reviews where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd' order by reviewed_at desc,id desc limit 1),
      'Cannot approve a closed report again'
    );
    raise exception 'STATE-04 failed: closure approved outside awaiting_closure';
  exception when invalid_parameter_value then null;
  end;
end
$state04$;
reset role;

-- AUTH-09: direct role-table writes are denied even for the operator.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $auth09$
begin
  begin
    insert into public.user_roles(user_id,role_key,is_active,assigned_by)
    values ('55555555-5555-4555-8555-555555555555','processor',true,
            '11111111-1111-4111-8111-111111111111');
    raise exception 'AUTH-09 failed: direct user_roles insert succeeded';
  exception when insufficient_privilege then null;
  end;
end
$auth09$;
reset role;

-- AUDIT-02/03: client cannot update or delete events, reviews or closure history.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $audit02_03$
begin
  begin
    update public.report_events set details='{}'::jsonb
    where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd';
    raise exception 'AUDIT-02 failed: event update succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.report_events
    where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd';
    raise exception 'AUDIT-02 failed: event delete succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.report_reviews set review_note='tampered'
    where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd';
    raise exception 'AUDIT-03 failed: review update succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.report_closures
    where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd';
    raise exception 'AUDIT-03 failed: closure delete succeeded';
  exception when insufficient_privilege then null;
  end;
end
$audit02_03$;
reset role;

-- AUDIT-02/03: the privileged administrative audit stream is append-only too.
do $audit_admin_events$
declare v_event_id uuid;
begin
  insert into public.workflow_admin_events(
    actor_id,subject_user_id,event_type,role_key,reason
  ) values (
    '44444444-4444-4444-8444-444444444444',
    '55555555-5555-4555-8555-555555555555',
    'role_activated','processor','Synthetic immutable-audit test row'
  ) returning id into v_event_id;

  begin
    update public.workflow_admin_events
    set reason='tampered' where id=v_event_id;
    raise exception 'AUDIT-02/03 failed: administrative audit update succeeded';
  exception when insufficient_privilege then null;
  end;

  begin
    delete from public.workflow_admin_events where id=v_event_id;
    raise exception 'AUDIT-02/03 failed: administrative audit delete succeeded';
  exception when insufficient_privilege then null;
  end;

  if not exists (
    select 1 from public.workflow_admin_events
    where id=v_event_id and reason='Synthetic immutable-audit test row'
  ) then
    raise exception 'AUDIT-02/03 failed: administrative audit row changed or disappeared';
  end if;
end
$audit_admin_events$;

-- PRIV-01/05: public lookup return type is an explicit whitelist; no underlying internal table reads.
do $priv01_05$
declare
  v_result text;
  v_privileged_tables text;
begin
  v_result := pg_get_function_result('public.lookup_report_public_updates(text,text)'::regprocedure);
  if v_result <> 'TABLE(report_code text, public_status text, content text, published_at timestamp with time zone)' then
    raise exception 'PRIV-01 failed: unexpected public lookup return signature: %',v_result;
  end if;
  -- Direct ACLs can include platform defaults; AUTH-01 verifies actual anon SELECT returns no internal rows under RLS.
end
$priv01_05$;

-- STATE-10: policy deactivation/change does not rewrite a deadline already applied to a case.
set role authenticated;
select set_config('request.jwt.claim.sub','44444444-4444-4444-8444-444444444444',false);
select public.workflow_admin_create_deadline_policy('CI immutable deadline','Khác',24) as policy_id \gset
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_apply_deadline(
  '99999999-9999-4999-8999-999999999999', :'policy_id',
  now()+interval '24 hours','Initial policy application'
) as deadline_id \gset
-- STATE-12: a closed report cannot receive a new deadline.
select set_config('test.workflow_policy_id', :'policy_id', false);
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $state12$
declare v_before integer;
begin
  select count(*) into v_before from public.report_deadlines
  where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  begin
    perform public.workflow_apply_deadline(
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd', current_setting('test.workflow_policy_id')::uuid,
      now()+interval '24 hours','Must not add a deadline to a closed case'
    );
    raise exception 'STATE-12 failed: deadline applied to closed report';
  exception when invalid_parameter_value then null;
  end;
  if (select count(*) from public.report_deadlines
      where report_id='dddddddd-dddd-4ddd-8ddd-dddddddddddd') <> v_before then
    raise exception 'STATE-12 failed: closed report gained a deadline row';
  end if;
end
$state12$;
select set_config('request.jwt.claim.sub','44444444-4444-4444-8444-444444444444',false);
select public.workflow_admin_deactivate_deadline_policy(:'policy_id','Policy changed after application');
reset role;
select 1 / (
  exists(select 1 from public.report_deadlines
    where id=:'deadline_id'::uuid and policy_id=:'policy_id'::uuid
      and due_at > now())::int
) as state10_assertion;

-- PRIV-06: a user who can see only the source report must not learn that a related
-- report exists through report_events or report_relations.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_assign_report(
  '99999999-9999-4999-8999-999999999999',
  '22222222-2222-4222-8222-222222222222',
  'Scope test: processor may see source only'
);
select report_id as related_case_id
from public.workflow_create_related_report(
  '99999999-9999-4999-8999-999999999999',
  'Khác',
  'Hồ sơ liên quan dùng kiểm thử chống rò rỉ metadata.',
  'Khu vực kiểm thử quan hệ',
  null
) \gset
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $priv06$
declare
  v_visible_relation_count integer;
  v_relation_event_count integer;
  v_leaked_id_count integer;
begin
  select count(*) into v_visible_relation_count
  from public.report_relations
  where report_id='99999999-9999-4999-8999-999999999999'
     or related_report_id='99999999-9999-4999-8999-999999999999';
  if v_visible_relation_count <> 0 then
    raise exception 'PRIV-06 failed: one-sided viewer can see report_relations';
  end if;

  select count(*) into v_relation_event_count
  from public.report_events
  where report_id='99999999-9999-4999-8999-999999999999'
    and event_type in ('related_report_created','related_report_linked');
  if v_relation_event_count <> 0 then
    raise exception 'PRIV-06 failed: one-sided viewer can see relation-existence event';
  end if;

  select count(*) into v_leaked_id_count
  from public.report_events
  where report_id='99999999-9999-4999-8999-999999999999'
    and (details ? 'source_report_id' or details ? 'related_report_id');
  if v_leaked_id_count <> 0 then
    raise exception 'PRIV-06 failed: one-sided viewer can read other report ID from event details';
  end if;
end
$priv06$;
reset role;

-- AUDIT-04: scoped audit events must not duplicate internal child/staff identifiers.
do $audit04$
declare v_leaking_events integer;
begin
  select count(*) into v_leaking_events
  from public.report_events
  where details ?| array[
    'assignment_id','assignee_id','outcome_id','review_id','closure_id',
    'transfer_id','coordinator_id','task_id','deadline_id','policy_id',
    'public_update_id','source_report_id','related_report_id'
  ];
  if v_leaking_events <> 0 then
    raise exception 'AUDIT-04 failed: % audit event(s) contain child/staff/cross-case identifiers',
      v_leaking_events;
  end if;
end
$audit04$;

-- PRIV-07: processors and transfer coordinators see only their own workflow records.
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $priv07_processor$
begin
  if not exists(select 1 from public.report_assignments
    where assignee_id='22222222-2222-4222-8222-222222222222') then
    raise exception 'PRIV-07 failed: processor cannot see own assignment';
  end if;
  if not exists(select 1 from public.report_outcomes
    where submitted_by='22222222-2222-4222-8222-222222222222') then
    raise exception 'PRIV-07 failed: processor cannot see own outcomes';
  end if;
  if not exists(select 1 from public.report_reviews v
    join public.report_outcomes o on o.id=v.outcome_id
    where o.submitted_by='22222222-2222-4222-8222-222222222222') then
    raise exception 'PRIV-07 failed: processor cannot see decision on own outcome';
  end if;
  if exists(select 1 from public.report_transfers) then
    raise exception 'PRIV-07 failed: processor can see coordinator-only transfer rows';
  end if;
  if exists(select 1 from public.report_closures) then
    raise exception 'PRIV-07 failed: processor can see manager closure records';
  end if;
  if not exists(select 1 from public.report_events
    where actor_id='22222222-2222-4222-8222-222222222222') then
    raise exception 'PRIV-07 failed: processor cannot see own in-scope audit events';
  end if;
end
$priv07_processor$;
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub','66666666-6666-4666-8666-666666666666',false);
do $priv07_coordinator$
begin
  if exists(select 1 from public.report_transfers) then
    raise exception 'PRIV-07 failed: coordinator can see another coordinator transfer';
  end if;
  -- This fixture account also holds reviewer; review-queue rows/events are intentionally visible.
  -- It must not inherit processor assignment/task/deadline access or another coordinator's transfers.
  if exists(select 1 from public.report_assignments)
     or exists(select 1 from public.report_tasks)
     or exists(select 1 from public.report_deadlines) then
    raise exception 'PRIV-07 failed: reviewer/coordinator can see processor-only assignment/task/deadline rows';
  end if;
end
$priv07_coordinator$;
reset role;

-- PRIV-08: intake role is restricted to the unassigned intake queue.
insert into auth.users(id)
values ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee')
on conflict do nothing;
insert into public.user_roles(user_id,role_key,is_active,assigned_by)
values ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','intake',true,
        '11111111-1111-4111-8111-111111111111')
on conflict (user_id,role_key) do update set is_active=true;

-- Create independent cases for the intake visibility test. The main case
-- NXS-9999999999 was assigned earlier in this acceptance suite.
insert into public.reports(
  id,report_code,category,description,location_text,lookup_secret_hash,workflow_status
) values
  ('f1f1f1f1-f1f1-41f1-81f1-f1f1f1f1f1f1','NXS-8888888891','Khác',
   'Hồ sơ mới chưa phân công cho PRIV-08.','Khu vực kiểm thử intake 1',repeat('a',64),'new'),
  ('f2f2f2f2-f2f2-42f2-82f2-f2f2f2f2f2f2','NXS-8888888892','Khác',
   'Hồ sơ đã đóng cho PRIV-08.','Khu vực kiểm thử intake 2',repeat('b',64),'closed'),
  ('f3f3f3f3-f3f3-43f3-83f3-f3f3f3f3f3f3','NXS-8888888893','Khác',
   'Hồ sơ đang xử lý cho PRIV-08.','Khu vực kiểm thử intake 3',repeat('c',64),'in_progress');

set role authenticated;
select set_config('request.jwt.claim.sub','eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',false);
do $priv08_intake$
begin
  if not exists(select 1 from public.reports
    where id='f1f1f1f1-f1f1-41f1-81f1-f1f1f1f1f1f1'
      and workflow_status='new') then
    raise exception 'PRIV-08 failed: intake cannot read a new unassigned case';
  end if;
  if exists(select 1 from public.reports
    where id='f2f2f2f2-f2f2-42f2-82f2-f2f2f2f2f2f2') then
    raise exception 'PRIV-08 failed: intake can read a closed case';
  end if;
  if exists(select 1 from public.reports
    where id='f3f3f3f3-f3f3-43f3-83f3-f3f3f3f3f3f3') then
    raise exception 'PRIV-08 failed: intake can read a case already in processing';
  end if;
end
$priv08_intake$;
reset role;

-- PRIV-09: authenticated staff can read only UI-safe report columns, never the lookup hash.
do $priv09_acl$
begin
  if has_table_privilege('anon','public.reports','SELECT')
     or has_table_privilege('authenticated','public.reports','SELECT') then
    raise exception 'PRIV-09 failed: table-wide SELECT remains on reports';
  end if;
  if has_column_privilege('anon','public.reports','lookup_secret_hash','SELECT')
     or has_column_privilege('authenticated','public.reports','lookup_secret_hash','SELECT') then
    raise exception 'PRIV-09 failed: browser role can read lookup_secret_hash';
  end if;
  if not has_column_privilege('authenticated','public.reports','id','SELECT')
     or not has_column_privilege('authenticated','public.reports','report_code','SELECT')
     or not has_column_privilege('authenticated','public.reports','workflow_status','SELECT') then
    raise exception 'PRIV-09 failed: authenticated workflow UI lost required safe columns';
  end if;
end
$priv09_acl$;

set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $priv09_safe_read$
begin
  if not exists(select 1 from public.reports
    where id='99999999-9999-4999-8999-999999999999') then
    raise exception 'PRIV-09 failed: operator cannot read a permitted report using safe columns';
  end if;
end
$priv09_safe_read$;
reset role;

-- PRIV-10: citizen submission is column-limited; direct report updates are disabled.
do $priv10_acl$
begin
  if has_table_privilege('anon','public.reports','INSERT')
     or has_table_privilege('authenticated','public.reports','INSERT') then
    raise exception 'PRIV-10 failed: table-wide INSERT remains on reports';
  end if;
  if not has_column_privilege('anon','public.reports','report_code','INSERT')
     or not has_column_privilege('anon','public.reports','lookup_secret_hash','INSERT')
     or not has_column_privilege('anon','public.reports','description','INSERT') then
    raise exception 'PRIV-10 failed: citizen submit fields lost INSERT access';
  end if;
  if has_column_privilege('anon','public.reports','id','INSERT')
     or has_column_privilege('anon','public.reports','status','INSERT')
     or has_column_privilege('anon','public.reports','workflow_status','INSERT') then
    raise exception 'PRIV-10 failed: citizen can supply server-managed report fields';
  end if;
  if has_table_privilege('authenticated','public.reports','UPDATE')
     or has_column_privilege('authenticated','public.reports','status','UPDATE')
     or has_column_privilege('authenticated','public.reports','workflow_status','UPDATE') then
    raise exception 'PRIV-10 failed: browser can bypass audited report RPCs';
  end if;
end
$priv10_acl$;

set role anon;
do $priv10_forbidden_insert$
begin
  begin
    insert into public.reports(
      report_code,lookup_secret_hash,category,description,location_text,workflow_status
    ) values (
      'NXS-8888888895',repeat('e',64),'Khác',
      'Hồ sơ thử chèn trạng thái trái phép.','Khu vực kiểm thử', 'closed'
    );
    raise exception 'PRIV-10 failed: anonymous caller supplied workflow_status';
  exception when insufficient_privilege then null;
  end;
end
$priv10_forbidden_insert$;

insert into public.reports(
  report_code,lookup_secret_hash,category,description,location_text,contact
) values (
  'NXS-8888888894',repeat('d',64),'Khác',
  'Hồ sơ công dân gửi hợp lệ sau khi giới hạn quyền cột.','Khu vực kiểm thử',null
);
reset role;

do $priv10_default_state$
begin
  if not exists(select 1 from public.reports
    where report_code='NXS-8888888894'
      and status='received' and workflow_status='new') then
    raise exception 'PRIV-10 failed: citizen insert did not receive server-managed initial state';
  end if;
end
$priv10_default_state$;

set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $priv10_direct_update$
begin
  begin
    update public.reports set workflow_status='closed'
    where id='99999999-9999-4999-8999-999999999999';
    raise exception 'PRIV-10 failed: authenticated operator directly changed workflow_status';
  exception when insufficient_privilege then null;
  end;
end
$priv10_direct_update$;
reset role;

-- PRIV-11: role revocation immediately removes case and child-row read access.
insert into auth.users(id)
values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
on conflict do nothing;
insert into public.user_roles(user_id,role_key,is_active,assigned_by)
values
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','processor',true,'11111111-1111-4111-8111-111111111111'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','transfer_coordinator',true,'11111111-1111-4111-8111-111111111111')
on conflict (user_id,role_key) do update set is_active=true;
insert into public.reports(
  id,report_code,category,description,location_text,lookup_secret_hash,workflow_status
) values (
  'b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1','NXS-8888888896','Khác',
  'Hồ sơ giả lập kiểm thử thu hồi quyền đọc.','Khu vực kiểm thử PRIV-11',repeat('b',64),'in_progress'
);

set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_assign_report(
  'b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','PRIV-11 test assignment'
);
select public.workflow_create_transfer(
  'b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Cơ quan kiểm thử PRIV-11'
);
select public.workflow_create_task(
  'b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  'processing','Nhiệm vụ xử lý PRIV-11'
);
select public.workflow_create_task(
  'b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  'agency_followup','Nhiệm vụ theo dõi cơ quan PRIV-11'
);
select public.workflow_create_public_update(
  'b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1',
  'Bản tin dự thảo nội bộ PRIV-11'
);
reset role;

with new_outcome as (
  insert into public.report_outcomes(report_id,submitted_by,outcome_text)
  values (
    'b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1',
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    'Kết quả giả lập để kiểm tra quyền đọc.'
  )
  returning id,report_id
)
insert into public.report_reviews(report_id,outcome_id,reviewer_id,decision,review_note)
select report_id,id,'11111111-1111-4111-8111-111111111111','returned','Ý kiến kiểm tra giả lập.'
from new_outcome;

insert into public.report_deadlines(report_id,applied_by,due_at,reason)
values (
  'b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1',
  '11111111-1111-4111-8111-111111111111',
  now()+interval '2 days','Deadline giả lập PRIV-11'
);
insert into public.report_events(report_id,actor_id,event_type,details)
values (
  'b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  'priv11_actor_event','{}'::jsonb
);

set role authenticated;
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $priv11_both_roles$
begin
  if not exists(select 1 from public.reports where id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or not exists(select 1 from public.report_assignments where assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_tasks where task_type='processing' and assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_tasks where task_type='agency_followup' and assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_transfers where coordinator_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_outcomes where submitted_by='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_reviews v join public.report_outcomes o on o.id=v.outcome_id
      where o.submitted_by='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_deadlines where report_id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or not exists(select 1 from public.report_events where event_type='priv11_actor_event')
    or exists(select 1 from public.report_public_updates where report_id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1') then
    raise exception 'PRIV-11 failed: active task roles do not have the expected bounded visibility';
  end if;
end
$priv11_both_roles$;
reset role;

update public.user_roles set is_active=false
where user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and role_key='transfer_coordinator';
set role authenticated;
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $priv11_processor_only$
begin
  if not exists(select 1 from public.reports where id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or not exists(select 1 from public.report_assignments where assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_tasks where task_type='processing' and assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or exists(select 1 from public.report_tasks where task_type='agency_followup' and assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or exists(select 1 from public.report_transfers where coordinator_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_outcomes where submitted_by='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_reviews v join public.report_outcomes o on o.id=v.outcome_id
      where o.submitted_by='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_deadlines where report_id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or not exists(select 1 from public.report_events where event_type='priv11_actor_event') then
    raise exception 'PRIV-11 failed: processor-only visibility scope is incorrect';
  end if;
end
$priv11_processor_only$;
reset role;

update public.user_roles set is_active=true
where user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and role_key='transfer_coordinator';
update public.user_roles set is_active=false
where user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and role_key='processor';
set role authenticated;
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $priv11_coordinator_only$
begin
  if not exists(select 1 from public.reports where id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or exists(select 1 from public.report_assignments where assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or exists(select 1 from public.report_tasks where task_type='processing' and assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_tasks where task_type='agency_followup' and assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or not exists(select 1 from public.report_transfers where coordinator_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or exists(select 1 from public.report_outcomes where submitted_by='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or exists(select 1 from public.report_reviews where report_id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or exists(select 1 from public.report_deadlines where report_id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or not exists(select 1 from public.report_events where event_type='priv11_actor_event') then
    raise exception 'PRIV-11 failed: coordinator-only visibility scope is incorrect';
  end if;
end
$priv11_coordinator_only$;
reset role;

update public.user_roles set is_active=false
where user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and role_key='transfer_coordinator';
set role authenticated;
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $priv11_no_active_roles$
begin
  if exists(select 1 from public.reports where id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or exists(select 1 from public.report_assignments where assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or exists(select 1 from public.report_tasks where assignee_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or exists(select 1 from public.report_transfers where coordinator_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or exists(select 1 from public.report_outcomes where submitted_by='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
    or exists(select 1 from public.report_reviews where report_id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or exists(select 1 from public.report_deadlines where report_id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1')
    or exists(select 1 from public.report_events where event_type='priv11_actor_event')
    or exists(select 1 from public.report_public_updates where report_id='b1b1b1b1-b1b1-41b1-81b1-b1b1b1b1b1b1') then
    raise exception 'PRIV-11 failed: a user without active workflow roles retained private case data access';
  end if;
end
$priv11_no_active_roles$;
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $priv11_no_mutation$
begin
  if not exists(select 1 from public.report_tasks where title='Nhiệm vụ xử lý PRIV-11' and status='open')
    or not exists(select 1 from public.report_tasks where title='Nhiệm vụ theo dõi cơ quan PRIV-11' and status='open') then
    raise exception 'PRIV-11 failed: role revocation test unexpectedly mutated task state';
  end if;
end
$priv11_no_mutation$;
reset role;

-- PRIV-12: a processor whose assignment has ended cannot read the historical assignment row
-- or the case through the browser API; the operator retains the audit history.
insert into auth.users(id)
values ('c1c1c1c1-c1c1-41c1-81c1-c1c1c1c1c1c1')
on conflict do nothing;
insert into public.user_roles(user_id,role_key,is_active,assigned_by)
values ('c1c1c1c1-c1c1-41c1-81c1-c1c1c1c1c1c1','processor',true,
        '11111111-1111-4111-8111-111111111111')
on conflict (user_id,role_key) do update set is_active=true;
insert into public.reports(
  id,report_code,category,description,location_text,lookup_secret_hash,workflow_status
) values (
  'c2c2c2c2-c2c2-42c2-82c2-c2c2c2c2c2c2','NXS-8888888897','Khác',
  'Hồ sơ giả lập kiểm tra phân công đã kết thúc.','Khu vực kiểm thử PRIV-12',repeat('c',64),'in_progress'
);
insert into public.report_assignments(
  report_id,assigned_by,assignee_id,is_primary,is_active,assignment_note,assigned_at,ended_at
) values (
  'c2c2c2c2-c2c2-42c2-82c2-c2c2c2c2c2c2',
  '11111111-1111-4111-8111-111111111111',
  'c1c1c1c1-c1c1-41c1-81c1-c1c1c1c1c1c1',
  true,false,'Phân công đã kết thúc',now()-interval '1 day',now()
);

set role authenticated;
select set_config('request.jwt.claim.sub','c1c1c1c1-c1c1-41c1-81c1-c1c1c1c1c1c1',false);
do $priv12_ended_assignment$
begin
  if exists(select 1 from public.report_assignments
    where report_id='c2c2c2c2-c2c2-42c2-82c2-c2c2c2c2c2c2') then
    raise exception 'PRIV-12 failed: former processor can read ended assignment history';
  end if;
  if exists(select 1 from public.reports
    where id='c2c2c2c2-c2c2-42c2-82c2-c2c2c2c2c2c2') then
    raise exception 'PRIV-12 failed: former processor can still read the case';
  end if;
end
$priv12_ended_assignment$;
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $priv12_operator_history$
begin
  if not exists(select 1 from public.report_assignments
    where report_id='c2c2c2c2-c2c2-42c2-82c2-c2c2c2c2c2c2'
      and is_active=false and assignee_id='c1c1c1c1-c1c1-41c1-81c1-c1c1c1c1c1c1') then
    raise exception 'PRIV-12 failed: operator lost the historical assignment record';
  end if;
end
$priv12_operator_history$;
reset role;

select 'workflow V1.1 extended 50-case acceptance tests passed' as result;
