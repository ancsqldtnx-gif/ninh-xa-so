\set ON_ERROR_STOP on
-- Isolated CI test for workflow V1.1 draft SQL.
-- Runs only against the ephemeral PostgreSQL service in GitHub Actions.

insert into auth.users(id) values
 ('11111111-1111-4111-8111-111111111111'), -- operator + reviewer
 ('22222222-2222-4222-8222-222222222222'), -- processor
 ('33333333-3333-4333-8333-333333333333'), -- transfer coordinator
 ('44444444-4444-4444-8444-444444444444'), -- system admin fixture only
 ('55555555-5555-4555-8555-555555555555')  -- authenticated user without workflow role
on conflict do nothing;

insert into public.admin_members(user_id)
values ('11111111-1111-4111-8111-111111111111')
on conflict do nothing;

insert into public.user_roles(user_id, role_key, is_active, assigned_by) values
 ('11111111-1111-4111-8111-111111111111','operator',true,'11111111-1111-4111-8111-111111111111'),
 ('11111111-1111-4111-8111-111111111111','reviewer',true,'11111111-1111-4111-8111-111111111111'),
 ('22222222-2222-4222-8222-222222222222','processor',true,'11111111-1111-4111-8111-111111111111'),
 ('33333333-3333-4333-8333-333333333333','transfer_coordinator',true,'11111111-1111-4111-8111-111111111111'),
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

-- If the mandatory audit insert fails, the business mutation must roll back atomically.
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

-- Processor can submit outcome only for the assigned case, not a different report.
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $$
begin
  begin
    perform public.workflow_submit_outcome(
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Cross-case outcome must be rejected',null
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

-- Same account is explicitly permitted to review and approve closure in phase one.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.workflow_review_outcome(
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 (select id from public.report_outcomes where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' order by created_at desc limit 1),
 'approved','Same-account review allowed by current business decision'
);
select public.workflow_approve_closure(
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 (select id from public.report_reviews where report_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' order by reviewed_at desc limit 1),
 'Đã kiểm tra kết quả và phê duyệt đóng hồ sơ trong test.'
);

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

-- A related new case gets a new server-generated code and one-time secret; no source contact/secret is copied.
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
do $related$
declare
  v_new record;
  v_hash text;
begin
  select * into v_new from public.workflow_create_related_report(
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    'Khác',
    'Phản ánh mới có nội dung độc lập, liên quan tới hồ sơ trước đó.',
    'Khu vực kiểm thử A mở rộng',
    null
  );
  if v_new.report_code !~ '^NXS-[A-F0-9]{10}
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

-- SECURITY DEFINER RPCs must pin search_path and have no anonymous/PUBLIC execution.
do $security$
declare r record;
begin
  for r in
    select p.oid, p.proname, p.prosecdef, p.proconfig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like 'workflow_%'
  loop
    if not r.prosecdef then
      raise exception 'SECURITY check failed: public.% is not SECURITY DEFINER', r.proname;
    end if;
    if not coalesce(r.proconfig @> array['search_path=""']::text[], false) then
      raise exception 'SECURITY check failed: public.% does not pin an empty search_path (%).', r.proname, r.proconfig;
    end if;
    if has_function_privilege('anon', r.oid, 'EXECUTE') then
      raise exception 'SECURITY check failed: anon can execute public.%', r.proname;
    end if;
    if not has_function_privilege('authenticated', r.oid, 'EXECUTE') then
      raise exception 'SECURITY check failed: authenticated cannot execute public.%', r.proname;
    end if;
  end loop;
  if has_function_privilege('anon','ninh_xa_internal.require_workflow_role(text)','EXECUTE')
     or has_function_privilege('authenticated','ninh_xa_internal.require_workflow_role(text)','EXECUTE') then
    raise exception 'SECURITY check failed: private role assertion helper is callable by browser roles';
  end if;
  if not has_function_privilege('anon','public.lookup_report_public_updates(text,text)','EXECUTE') then
    raise exception 'SECURITY check failed: secret-gated public lookup is not callable by anon';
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
 then
    raise exception 'REL-01 failed: invalid generated report code';
  end if;
  if v_new.lookup_secret !~ '^[a-f0-9]{48}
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

-- SECURITY DEFINER RPCs must pin search_path and have no anonymous/PUBLIC execution.
do $security$
declare r record;
begin
  for r in
    select p.oid, p.proname, p.prosecdef, p.proconfig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like 'workflow_%'
  loop
    if not r.prosecdef then
      raise exception 'SECURITY check failed: public.% is not SECURITY DEFINER', r.proname;
    end if;
    if not coalesce(r.proconfig @> array['search_path=""']::text[], false) then
      raise exception 'SECURITY check failed: public.% does not pin an empty search_path (%).', r.proname, r.proconfig;
    end if;
    if has_function_privilege('anon', r.oid, 'EXECUTE') then
      raise exception 'SECURITY check failed: anon can execute public.%', r.proname;
    end if;
    if not has_function_privilege('authenticated', r.oid, 'EXECUTE') then
      raise exception 'SECURITY check failed: authenticated cannot execute public.%', r.proname;
    end if;
  end loop;
  if has_function_privilege('anon','ninh_xa_internal.require_workflow_role(text)','EXECUTE')
     or has_function_privilege('authenticated','ninh_xa_internal.require_workflow_role(text)','EXECUTE') then
    raise exception 'SECURITY check failed: private role assertion helper is callable by browser roles';
  end if;
  if not has_function_privilege('anon','public.lookup_report_public_updates(text,text)','EXECUTE') then
    raise exception 'SECURITY check failed: secret-gated public lookup is not callable by anon';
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
 then
    raise exception 'REL-02 failed: invalid one-time secret';
  end if;
  select lookup_secret_hash into v_hash from public.reports where id=v_new.report_id;
  if v_hash <> encode(public.digest(convert_to(v_new.lookup_secret,'UTF8'),'sha256'),'hex') then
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
reset role;

-- A reopened case retains its prior closure history and can be closed again on a new outcome.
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
    raise exception 'STATE-REOPEN-01 failed: expected two immutable closure records after reclosure';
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

-- SECURITY DEFINER RPCs must pin search_path and have no anonymous/PUBLIC execution.
do $security$
declare r record;
begin
  for r in
    select p.oid, p.proname, p.prosecdef, p.proconfig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like 'workflow_%'
  loop
    if not r.prosecdef then
      raise exception 'SECURITY check failed: public.% is not SECURITY DEFINER', r.proname;
    end if;
    if not coalesce(r.proconfig @> array['search_path=""']::text[], false) then
      raise exception 'SECURITY check failed: public.% does not pin an empty search_path (%).', r.proname, r.proconfig;
    end if;
    if has_function_privilege('anon', r.oid, 'EXECUTE') then
      raise exception 'SECURITY check failed: anon can execute public.%', r.proname;
    end if;
    if not has_function_privilege('authenticated', r.oid, 'EXECUTE') then
      raise exception 'SECURITY check failed: authenticated cannot execute public.%', r.proname;
    end if;
  end loop;
  if has_function_privilege('anon','ninh_xa_internal.require_workflow_role(text)','EXECUTE')
     or has_function_privilege('authenticated','ninh_xa_internal.require_workflow_role(text)','EXECUTE') then
    raise exception 'SECURITY check failed: private role assertion helper is callable by browser roles';
  end if;
  if not has_function_privilege('anon','public.lookup_report_public_updates(text,text)','EXECUTE') then
    raise exception 'SECURITY check failed: secret-gated public lookup is not callable by anon';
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
