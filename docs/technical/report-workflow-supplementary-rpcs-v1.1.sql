-- NINH XA SO workflow V1.1 - supplementary RPC implementation draft.
-- STATUS: REVIEW ONLY. Do not apply to the shared Supabase project.
-- Preconditions: base workflow tables + helpers from report-workflow-sql-rls-rpc-draft-v1.1.md.
-- Related-report creation is included below. The citizen's initial submit flow still uses its
-- legacy browser-generated code/secret until a separately approved compatibility migration.

begin;

-- Administrative audit is separate because report_events requires a report_id.
create table public.workflow_admin_events (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid not null references auth.users(id) on delete restrict,
  subject_user_id uuid references auth.users(id) on delete restrict,
  event_type text not null check (event_type in ('role_activated','role_deactivated','deadline_policy_created','deadline_policy_deactivated')),
  role_key text check (role_key is null or role_key in
    ('system_admin','operator','intake','processor','transfer_coordinator','reviewer')),
  reason text not null check (char_length(btrim(reason)) between 3 and 1000),
  created_at timestamptz not null default now()
);
alter table public.workflow_admin_events enable row level security;
revoke all on public.workflow_admin_events from public, anon, authenticated;
grant select on public.workflow_admin_events to authenticated;
create policy workflow_admin_events_read_admin on public.workflow_admin_events
for select to authenticated
using (ninh_xa_internal.has_workflow_role('system_admin'));

-- Prevent browser roles from mutating append-only records even if a future grant/policy is added.
create or replace function ninh_xa_internal.reject_workflow_history_mutation()
returns trigger
language plpgsql
set search_path = ''
as $fn$
begin
  raise exception 'Workflow history is append-only' using errcode = '42501';
end;
$fn$;
revoke all on function ninh_xa_internal.reject_workflow_history_mutation() from public, anon, authenticated;

drop trigger if exists report_events_no_update_delete on public.report_events;
create trigger report_events_no_update_delete
before update or delete on public.report_events
for each row execute function ninh_xa_internal.reject_workflow_history_mutation();
drop trigger if exists report_reviews_no_update_delete on public.report_reviews;
create trigger report_reviews_no_update_delete
before update or delete on public.report_reviews
for each row execute function ninh_xa_internal.reject_workflow_history_mutation();
drop trigger if exists report_closures_no_update_delete on public.report_closures;
create trigger report_closures_no_update_delete
before update or delete on public.report_closures
for each row execute function ninh_xa_internal.reject_workflow_history_mutation();

-- Role changes are only available to an already bootstrapped system_admin.
-- This function cannot bootstrap the first system_admin or let a caller self-promote.
create or replace function ninh_xa_internal.workflow_admin_set_user_role(
  p_user_id uuid, p_role_key text, p_is_active boolean, p_reason text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_actor uuid;
  v_old_active boolean;
  v_event uuid;
begin
  v_actor := ninh_xa_internal.require_workflow_role('system_admin');
  if p_user_id is null or p_role_key not in
    ('system_admin','operator','intake','processor','transfer_coordinator','reviewer')
    or p_is_active is null
    or p_reason is null or char_length(btrim(p_reason)) not between 3 and 1000 then
    raise exception 'Invalid role change request' using errcode = '22023';
  end if;
  if p_role_key = 'system_admin' and p_user_id = v_actor and p_is_active then
    raise exception 'Self-promotion to system_admin is forbidden' using errcode = '42501';
  end if;
  if not exists (select 1 from auth.users u where u.id = p_user_id) then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('workflow-role-admin', 0));
  select ur.is_active into v_old_active
  from public.user_roles ur
  where ur.user_id = p_user_id and ur.role_key = p_role_key
  for update;

  if p_role_key = 'system_admin' and not p_is_active
     and coalesce(v_old_active, false)
     and (select count(*) from public.user_roles
          where role_key = 'system_admin' and is_active) <= 1 then
    raise exception 'Cannot deactivate the last active system_admin' using errcode = '23514';
  end if;

  insert into public.user_roles(user_id, role_key, is_active, assigned_by)
  values (p_user_id, p_role_key, p_is_active, v_actor)
  on conflict (user_id, role_key)
  do update set is_active = excluded.is_active, assigned_by = excluded.assigned_by;

  insert into public.workflow_admin_events(actor_id, subject_user_id, event_type, role_key, reason)
  values (v_actor, p_user_id,
          case when p_is_active then 'role_activated' else 'role_deactivated' end,
          p_role_key, btrim(p_reason))
  returning id into v_event;
  return v_event;
end;
$fn$;

-- Create task: only operator assigns; recipient must have a task-capable active role.
alter table public.report_tasks
  add column if not exists task_type text not null default 'processing'
  check (task_type in ('processing','agency_followup'));

create or replace function ninh_xa_internal.workflow_create_task(
  p_report_id uuid, p_assignee_id uuid, p_task_type text, p_title text,
  p_description text default null, p_due_at timestamptz default null
) returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_actor uuid;
  v_status text;
  v_task uuid;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  perform 1 from public.reports where id = p_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;
  select workflow_status into v_status from public.reports where id = p_report_id;
  if v_status is null or v_status in ('closed','rejected') then
    raise exception 'Cannot create task for a closed or rejected report' using errcode = '22023';
  end if;
  if p_task_type not in ('processing','agency_followup') then
    raise exception 'Invalid task type' using errcode = '22023';
  end if;
  if p_title is null or char_length(btrim(p_title)) not between 3 and 180 then
    raise exception 'Task title must be 3..180 characters' using errcode = '22023';
  end if;
  if p_due_at is not null and p_due_at <= now() then
    raise exception 'Task due date must be in the future' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.user_roles
    where user_id = p_assignee_id and is_active
      and role_key = case when p_task_type = 'agency_followup'
                           then 'transfer_coordinator' else 'processor' end
  ) then
    raise exception 'Assignee must have an active processor or transfer_coordinator role'
      using errcode = '22023';
  end if;

  insert into public.report_tasks(report_id, task_type, title, description, assignee_id, created_by, due_at)
  values (p_report_id, p_task_type, btrim(p_title), nullif(btrim(p_description), ''),
          p_assignee_id, v_actor, p_due_at)
  returning id into v_task;
  insert into public.report_events(report_id, actor_id, event_type, details)
  values (p_report_id, v_actor, 'task_created',
          '{}'::jsonb);
  return v_task;
end;
$fn$;

create or replace function ninh_xa_internal.workflow_update_task(
  p_task_id uuid, p_status text, p_note text default null
) returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_actor uuid;
  v_task public.report_tasks%rowtype;
  v_report_id uuid;
  v_operator boolean;
begin
  v_actor := (select auth.uid());
  if v_actor is null then raise exception 'Authentication required' using errcode = '28000'; end if;
  v_operator := ninh_xa_internal.has_workflow_role('operator');
  if not v_operator and not ninh_xa_internal.has_workflow_role('processor')
     and not ninh_xa_internal.has_workflow_role('transfer_coordinator') then
    raise exception 'Insufficient workflow permission' using errcode = '42501';
  end if;

  -- All case-scoped writes lock report first, then the child record.
  select report_id into v_report_id from public.report_tasks where id = p_task_id;
  if not found then raise exception 'Task not found' using errcode = 'P0002'; end if;
  perform 1 from public.reports where id = v_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;
  select * into v_task from public.report_tasks where id = p_task_id for update;
  if not found or v_task.report_id <> v_report_id then
    raise exception 'Task not found or changed' using errcode = 'P0002';
  end if;
  if not v_operator and v_task.assignee_id <> v_actor then
    raise exception 'Task is not assigned to current user' using errcode = '42501';
  end if;
  -- Match the active role to the task type; holding either task role is not sufficient.
  if not v_operator and v_task.task_type = 'processing'
     and not ninh_xa_internal.has_workflow_role('processor') then
    raise exception 'Processor role required for processing task' using errcode = '42501';
  end if;
  if not v_operator and v_task.task_type = 'agency_followup'
     and not ninh_xa_internal.has_workflow_role('transfer_coordinator') then
    raise exception 'Transfer coordinator role required for agency follow-up task' using errcode = '42501';
  end if;
  if p_status not in ('open','in_progress','blocked','completed','cancelled') then
    raise exception 'Invalid task status' using errcode = '22023';
  end if;
  if v_task.status in ('completed','cancelled') then
    raise exception 'Completed/cancelled task is immutable; create a new task instead'
      using errcode = '22023';
  end if;
  if not (
    (v_task.status = 'open' and p_status in ('in_progress','blocked','completed','cancelled')) or
    (v_task.status = 'in_progress' and p_status in ('blocked','completed','cancelled')) or
    (v_task.status = 'blocked' and p_status in ('in_progress','cancelled'))
  ) then
    raise exception 'Invalid task state transition' using errcode = '22023';
  end if;

  update public.report_tasks
  set status = p_status,
      completed_at = case when p_status = 'completed' then now() else completed_at end
  where id = p_task_id;
  insert into public.report_events(report_id, actor_id, event_type, details)
  values (v_task.report_id, v_actor, 'task_status_changed',
          jsonb_build_object('from',v_task.status,'to',p_status,'note',nullif(btrim(p_note),'')));
end;
$fn$;

-- System-admin policy management; deactivation is soft and preserves historical policy references.
create or replace function ninh_xa_internal.workflow_admin_create_deadline_policy(
  p_name text, p_category text, p_duration_hours integer
) returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_id uuid;
begin
  v_actor := ninh_xa_internal.require_workflow_role('system_admin');
  if p_name is null or char_length(btrim(p_name)) not between 3 and 180
     or p_duration_hours not between 1 and 8760 then
    raise exception 'Invalid deadline policy' using errcode = '22023';
  end if;
  insert into public.deadline_policies(name, category, duration_hours, created_by)
  values (btrim(p_name), nullif(btrim(p_category), ''), p_duration_hours, v_actor)
  returning id into v_id;
  insert into public.workflow_admin_events(actor_id, subject_user_id, event_type, role_key, reason)
  values (v_actor, null, 'deadline_policy_created', null,
          'Deadline policy ' || v_id::text || ' created: ' || btrim(p_name));
  return v_id;
end;
$fn$;

create or replace function ninh_xa_internal.workflow_admin_deactivate_deadline_policy(
  p_policy_id uuid, p_reason text
) returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare v_actor uuid;
begin
  v_actor := ninh_xa_internal.require_workflow_role('system_admin');
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 1000 then
    raise exception 'A reason is required' using errcode = '22023';
  end if;
  perform 1 from public.deadline_policies where id = p_policy_id for update;
  if not found then raise exception 'Deadline policy not found' using errcode = 'P0002'; end if;
  update public.deadline_policies set is_active = false where id = p_policy_id;
  insert into public.workflow_admin_events(actor_id, subject_user_id, event_type, role_key, reason)
  values (v_actor, null, 'deadline_policy_deactivated', null,
          'Deadline policy ' || p_policy_id::text || ': ' || btrim(p_reason));
end;
$fn$;

-- Replace deadline application with report locking, future-date and category compatibility checks.
create or replace function ninh_xa_internal.workflow_apply_deadline(
  p_report_id uuid, p_policy_id uuid, p_due_at timestamptz, p_reason text default null
) returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_actor uuid;
  v_deadline uuid;
  v_category text;
  v_workflow_status text;
  v_policy public.deadline_policies%rowtype;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  perform 1 from public.reports where id = p_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;
  select category, workflow_status into v_category, v_workflow_status
  from public.reports where id = p_report_id;
  if v_workflow_status is null then
    raise exception 'Legacy report requires manual workflow classification before applying a deadline'
      using errcode = '22023';
  end if;
  if v_workflow_status in ('closed','rejected') then
    raise exception 'Cannot apply a deadline to a closed or rejected report'
      using errcode = '22023';
  end if;
  if p_due_at is null or p_due_at <= now() then
    raise exception 'Deadline must be in the future' using errcode = '22023';
  end if;
  if p_policy_id is not null then
    select * into v_policy from public.deadline_policies
    where id = p_policy_id and is_active for update;
    if not found then raise exception 'Deadline policy is inactive or missing' using errcode = '22023'; end if;
    if v_policy.category is not null and v_policy.category <> v_category then
      raise exception 'Deadline policy category does not match report category' using errcode = '22023';
    end if;
  end if;
  insert into public.report_deadlines(report_id, policy_id, applied_by, due_at, reason)
  values (p_report_id, p_policy_id, v_actor, p_due_at, nullif(btrim(p_reason), ''))
  returning id into v_deadline;
  insert into public.report_events(report_id, actor_id, event_type, details)
  values (p_report_id, v_actor, 'deadline_applied',
          jsonb_build_object('due_at',p_due_at));
  return v_deadline;
end;
$fn$;

-- Public updates are created as drafts and can only be published by operator.
create or replace function ninh_xa_internal.workflow_create_public_update(
  p_report_id uuid, p_content text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_id uuid;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  perform 1 from public.reports where id = p_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;
  if p_content is null or char_length(btrim(p_content)) not between 3 and 5000 then
    raise exception 'Public update must be 3..5000 characters' using errcode = '22023';
  end if;
  insert into public.report_public_updates(report_id, author_id, content)
  values (p_report_id, v_actor, btrim(p_content))
  returning id into v_id;
  insert into public.report_events(report_id, actor_id, event_type, details)
  values (p_report_id, v_actor, 'public_update_drafted',
          '{}'::jsonb);
  return v_id;
end;
$fn$;

create or replace function ninh_xa_internal.workflow_publish_public_update(p_update_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_update public.report_public_updates%rowtype; v_report_id uuid;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  select report_id into v_report_id from public.report_public_updates where id = p_update_id;
  if not found then raise exception 'Public update not found' using errcode = 'P0002'; end if;
  perform 1 from public.reports where id = v_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;
  -- Consistent lock order for all report-scoped writes: report first, child row second.
  select * into v_update from public.report_public_updates where id = p_update_id for update;
  if not found or v_update.report_id <> v_report_id then
    raise exception 'Public update not found or changed' using errcode = 'P0002';
  end if;
  if v_update.is_published then raise exception 'Public update is already published' using errcode = '22023'; end if;
  update public.report_public_updates
  set is_published = true, published_at = now()
  where id = p_update_id;
  insert into public.report_events(report_id, actor_id, event_type, details)
  values (v_update.report_id, v_actor, 'public_update_published',
          '{}'::jsonb);
end;
$fn$;

create or replace function ninh_xa_internal.workflow_unpublish_public_update(
  p_update_id uuid, p_reason text
) returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_update public.report_public_updates%rowtype; v_report_id uuid;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 1000 then
    raise exception 'A reason is required' using errcode = '22023';
  end if;
  select report_id into v_report_id from public.report_public_updates where id = p_update_id;
  if not found then raise exception 'Public update not found' using errcode = 'P0002'; end if;
  perform 1 from public.reports where id = v_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;
  -- Consistent lock order for all report-scoped writes: report first, child row second.
  select * into v_update from public.report_public_updates where id = p_update_id for update;
  if not found or v_update.report_id <> v_report_id then
    raise exception 'Public update not found or changed' using errcode = 'P0002';
  end if;
  update public.report_public_updates
  set is_published = false, published_at = null
  where id = p_update_id;
  insert into public.report_events(report_id, actor_id, event_type, details)
  values (v_update.report_id, v_actor, 'public_update_unpublished',
          jsonb_build_object('reason',btrim(p_reason)));
end;
$fn$;

-- Citizen-facing response is a strict whitelist and still requires the existing report secret.
-- It does not return report UUID, contact, secret hash, internal events, outcomes or assignments.
create or replace function ninh_xa_internal.lookup_report_public_updates(
  p_report_code text, p_secret_hash text
) returns table(report_code text, public_status text, content text, published_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $fn$
  select r.report_code,
    case
      when r.workflow_status = 'closed' then 'resolved'
      when r.workflow_status = 'rejected' then 'rejected'
      when r.workflow_status = 'awaiting_agency' then 'transferred'
      when r.workflow_status = 'new' then 'received'
      when r.workflow_status in ('checking','awaiting_assignment') then 'verifying'
      when r.workflow_status in ('in_progress','awaiting_citizen',
                                 'awaiting_review','awaiting_closure','paused') then 'processing'
      else r.status
    end,
    u.content, u.published_at
  from public.reports r
  join public.report_public_updates u on u.report_id = r.id
  where r.report_code = upper(btrim(p_report_code))
    and r.lookup_secret_hash = lower(btrim(p_secret_hash))
    and u.is_published = true
  order by u.published_at desc;
$fn$;

-- Create a genuinely new, linked case. Never copy the source contact or lookup secret.
-- The new citizen lookup secret is generated server-side, returned once, and stored only as SHA-256.
create or replace function ninh_xa_internal.workflow_create_related_report(
  p_source_report_id uuid,
  p_category text,
  p_description text,
  p_location_text text,
  p_contact text default null
) returns table(report_id uuid, report_code text, lookup_secret text)
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_actor uuid;
  v_report_id uuid;
  v_code text;
  v_secret text;
  v_hash text;
  v_attempt integer;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');

  perform 1 from public.reports where id = p_source_report_id for update;
  if not found then raise exception 'Source report not found' using errcode = 'P0002'; end if;

  if p_category is null or p_category not in (
    'An ninh, trật tự','Phòng cháy, chữa cháy','Vệ sinh môi trường',
    'Trật tự đô thị','Giao thông','Đường, điện, thoát nước','Khác'
  ) then
    raise exception 'Invalid report category' using errcode = '22023';
  end if;
  if p_description is null or char_length(btrim(p_description)) not between 15 and 3000 then
    raise exception 'Description must be 15..3000 characters' using errcode = '22023';
  end if;
  if p_location_text is null or char_length(btrim(p_location_text)) not between 3 and 500 then
    raise exception 'Location must be 3..500 characters' using errcode = '22023';
  end if;
  if p_contact is not null and char_length(btrim(p_contact)) > 120 then
    raise exception 'Contact must be at most 120 characters' using errcode = '22023';
  end if;

  v_secret := encode(extensions.gen_random_bytes(24), 'hex');
  v_hash := encode(extensions.digest(convert_to(v_secret, 'UTF8'), 'sha256'), 'hex');

  -- Retry report-code collisions; the unique constraint remains the final concurrency guard.
  for v_attempt in 1..5 loop
    v_code := 'NXS-' || upper(encode(extensions.gen_random_bytes(5), 'hex'));
    begin
      insert into public.reports(
        report_code, lookup_secret_hash, category, description, location_text, contact, status
      ) values (
        v_code, v_hash, p_category, btrim(p_description), btrim(p_location_text),
        nullif(btrim(p_contact), ''), 'received'
      ) returning id into v_report_id;
      exit;
    exception when unique_violation then
      if v_attempt = 5 then
        raise exception 'Could not allocate a unique report code; retry the operation'
          using errcode = '23505';
      end if;
    end;
  end loop;

  insert into public.report_relations(report_id, related_report_id, relation_type, created_by)
  values (v_report_id, p_source_report_id, 'related_to', v_actor);

  -- Relation table is the canonical dual-scope-protected record.
  -- Do not expose the other report ID or relation existence through a per-report event stream.
  insert into public.report_events(report_id, actor_id, event_type, details)
  values (v_report_id, v_actor, 'report_created', '{}'::jsonb);

  return query select v_report_id, v_code, v_secret;
end;
$fn$;

-- Public RPCs are SECURITY INVOKER wrappers around non-exposed privileged functions.
-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_admin_set_user_role(
  p_user_id uuid, p_role_key text, p_is_active boolean, p_reason text
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_admin_set_user_role($1, $2, $3, $4);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_create_task(
  p_report_id uuid, p_assignee_id uuid, p_task_type text, p_title text,
  p_description text default null, p_due_at timestamptz default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_create_task($1, $2, $3, $4, $5, $6);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_update_task(
  p_task_id uuid, p_status text, p_note text default null
)
returns void
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_update_task($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_admin_create_deadline_policy(
  p_name text, p_category text, p_duration_hours integer
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_admin_create_deadline_policy($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_admin_deactivate_deadline_policy(
  p_policy_id uuid, p_reason text
)
returns void
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_admin_deactivate_deadline_policy($1, $2);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_apply_deadline(
  p_report_id uuid, p_policy_id uuid, p_due_at timestamptz, p_reason text default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_apply_deadline($1, $2, $3, $4);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_create_public_update(
  p_report_id uuid, p_content text
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_create_public_update($1, $2);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_publish_public_update(p_update_id uuid)
returns void
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_publish_public_update($1);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_unpublish_public_update(
  p_update_id uuid, p_reason text
)
returns void
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_unpublish_public_update($1, $2);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.lookup_report_public_updates(
  p_report_code text, p_secret_hash text
)
returns table(report_code text, public_status text, content text, published_at timestamptz)
language sql
security invoker
set search_path = ''
as $wrapper$
  select * from ninh_xa_internal.lookup_report_public_updates($1, $2);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_create_related_report(
  p_source_report_id uuid,
  p_category text,
  p_description text,
  p_location_text text,
  p_contact text default null
)
returns table(report_id uuid, report_code text, lookup_secret text)
language sql
security invoker
set search_path = ''
as $wrapper$
  select * from ninh_xa_internal.workflow_create_related_report($1, $2, $3, $4, $5);
$wrapper$;

-- The internal schema must remain excluded from Supabase Data API exposed schemas.
grant usage on schema ninh_xa_internal to authenticated, anon;
-- Privileged implementation functions require explicit grants; public wrappers are invoker-only.
revoke all on function ninh_xa_internal.workflow_admin_set_user_role(uuid,text,boolean,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_admin_set_user_role(uuid,text,boolean,text) to authenticated;
revoke all on function public.workflow_admin_set_user_role(uuid,text,boolean,text) from public, anon, authenticated;
grant execute on function public.workflow_admin_set_user_role(uuid,text,boolean,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_create_task(uuid,uuid,text,text,text,timestamptz) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_create_task(uuid,uuid,text,text,text,timestamptz) to authenticated;
revoke all on function public.workflow_create_task(uuid,uuid,text,text,text,timestamptz) from public, anon, authenticated;
grant execute on function public.workflow_create_task(uuid,uuid,text,text,text,timestamptz) to authenticated;
revoke all on function ninh_xa_internal.workflow_update_task(uuid,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_update_task(uuid,text,text) to authenticated;
revoke all on function public.workflow_update_task(uuid,text,text) from public, anon, authenticated;
grant execute on function public.workflow_update_task(uuid,text,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_admin_create_deadline_policy(text,text,integer) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_admin_create_deadline_policy(text,text,integer) to authenticated;
revoke all on function public.workflow_admin_create_deadline_policy(text,text,integer) from public, anon, authenticated;
grant execute on function public.workflow_admin_create_deadline_policy(text,text,integer) to authenticated;
revoke all on function ninh_xa_internal.workflow_admin_deactivate_deadline_policy(uuid,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_admin_deactivate_deadline_policy(uuid,text) to authenticated;
revoke all on function public.workflow_admin_deactivate_deadline_policy(uuid,text) from public, anon, authenticated;
grant execute on function public.workflow_admin_deactivate_deadline_policy(uuid,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_apply_deadline(uuid,uuid,timestamptz,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_apply_deadline(uuid,uuid,timestamptz,text) to authenticated;
revoke all on function public.workflow_apply_deadline(uuid,uuid,timestamptz,text) from public, anon, authenticated;
grant execute on function public.workflow_apply_deadline(uuid,uuid,timestamptz,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_create_public_update(uuid,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_create_public_update(uuid,text) to authenticated;
revoke all on function public.workflow_create_public_update(uuid,text) from public, anon, authenticated;
grant execute on function public.workflow_create_public_update(uuid,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_publish_public_update(uuid) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_publish_public_update(uuid) to authenticated;
revoke all on function public.workflow_publish_public_update(uuid) from public, anon, authenticated;
grant execute on function public.workflow_publish_public_update(uuid) to authenticated;
revoke all on function ninh_xa_internal.workflow_unpublish_public_update(uuid,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_unpublish_public_update(uuid,text) to authenticated;
revoke all on function public.workflow_unpublish_public_update(uuid,text) from public, anon, authenticated;
grant execute on function public.workflow_unpublish_public_update(uuid,text) to authenticated;
revoke all on function ninh_xa_internal.lookup_report_public_updates(text,text) from public, anon, authenticated;
-- The internal SECURITY DEFINER lookup is callable by anon and authenticated because the public SECURITY INVOKER wrapper delegates to it; both callers remain secret-gated.
grant execute on function ninh_xa_internal.lookup_report_public_updates(text,text) to anon, authenticated;
revoke all on function public.lookup_report_public_updates(text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.lookup_report_public_updates(text,text) to anon;
grant execute on function public.lookup_report_public_updates(text,text) to anon, authenticated;
revoke all on function ninh_xa_internal.workflow_create_related_report(uuid,text,text,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_create_related_report(uuid,text,text,text,text) to authenticated;
revoke all on function public.workflow_create_related_report(uuid,text,text,text,text) from public, anon, authenticated;
grant execute on function public.workflow_create_related_report(uuid,text,text,text,text) to authenticated;

commit;
