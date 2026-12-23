-- NINH XA SO workflow V1.1 combined migration candidate.
-- STATUS: REVIEW ONLY. Not approved for any shared/production Supabase database.
-- Privileged implementations live in ninh_xa_internal; public RPCs are SECURITY INVOKER wrappers.
-- ninh_xa_internal MUST remain excluded from Supabase Data API exposed schemas.
begin;

-- 0. Preconditions: schema helper hiện hữu đã được tạo trong migration gốc.
do $$
begin
  if to_regnamespace('ninh_xa_internal') is null then
    raise exception 'Missing required schema ninh_xa_internal';
  end if;
  if to_regclass('public.reports') is null
     or to_regclass('public.admin_members') is null then
    raise exception 'Missing required base tables';
  end if;
end $$;

-- 0.1. Harden existing public functions without changing their response contract.
-- The secret-gated citizen lookup implementation stays in the non-exposed internal schema.
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $fn$
begin
  new.updated_at := now();
  return new;
end;
$fn$;



-- 1. Workflow state độc lập, nullable cho hồ sơ cũ.
alter table public.reports
  add column if not exists workflow_status text;

alter table public.reports
  add constraint reports_workflow_status_check
  check (workflow_status is null or workflow_status in (
    'new','checking','awaiting_assignment','in_progress',
    'awaiting_citizen','awaiting_agency','awaiting_review',
    'awaiting_closure','closed','paused','rejected'
  ));

-- Map only legacy states with an unambiguous workflow equivalent.
-- resolved/transferred remain NULL for explicit human review; never auto-close them.
update public.reports
set workflow_status = case status
  when 'received' then 'new'
  when 'verifying' then 'checking'
  when 'processing' then 'in_progress'
  else null
end
where workflow_status is null;

-- Secret-gated citizen lookup maps internal workflow states only after workflow_status exists.
create or replace function ninh_xa_internal.lookup_report_status(
  p_report_code text, p_secret_hash text
) returns table(report_code text, status text, updated_at timestamptz)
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
    end as status,
    r.updated_at
  from public.reports r
  where r.report_code = upper(btrim(p_report_code))
    and r.lookup_secret_hash = lower(btrim(p_secret_hash))
  limit 1;
$fn$;

revoke all on function ninh_xa_internal.lookup_report_status(text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.lookup_report_status(text,text) to anon, authenticated;

create or replace function public.lookup_report_status(
  p_report_code text, p_secret_hash text
) returns table(report_code text, status text, updated_at timestamptz)
language sql
stable
security invoker
set search_path = ''
as $wrapper$
  select * from ninh_xa_internal.lookup_report_status($1,$2);
$wrapper$;

revoke all on function public.lookup_report_status(text,text) from public, anon, authenticated;
grant execute on function public.lookup_report_status(text,text) to anon, authenticated;

create or replace function ninh_xa_internal.set_initial_report_workflow_status()
returns trigger
language plpgsql
set search_path = ''
as $fn$
begin
  if new.workflow_status is null then
    new.workflow_status := 'new';
  end if;
  return new;
end;
$fn$;

revoke all on function ninh_xa_internal.set_initial_report_workflow_status() from public, anon, authenticated;
drop trigger if exists reports_set_initial_workflow_status on public.reports;
create trigger reports_set_initial_workflow_status
before insert on public.reports
for each row execute function ninh_xa_internal.set_initial_report_workflow_status();

-- 2. Vai trò và chính sách.
create table public.user_roles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  role_key text not null check (role_key in
    ('system_admin','operator','intake','processor','transfer_coordinator','reviewer')),
  is_active boolean not null default true,
  assigned_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (user_id, role_key)
);

create table public.workflow_settings (
  setting_key text primary key,
  setting_value jsonb not null,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

insert into public.workflow_settings(setting_key, setting_value)
values ('require_distinct_closure_actors', 'false'::jsonb)
on conflict (setting_key) do nothing;

-- 3. Bảng quy trình.
create table public.report_assignments (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  assigned_by uuid not null references auth.users(id) on delete restrict,
  assignee_id uuid not null references auth.users(id) on delete restrict,
  is_primary boolean not null default true,
  is_active boolean not null default true,
  assignment_note text,
  assigned_at timestamptz not null default now(),
  ended_at timestamptz,
  check ((is_active and ended_at is null) or (not is_active and ended_at is not null))
);
create unique index report_assignments_one_active_primary
  on public.report_assignments(report_id) where is_active and is_primary;
create index report_assignments_assignee_active
  on public.report_assignments(assignee_id, report_id) where is_active;

create table public.report_tasks (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  assignment_id uuid references public.report_assignments(id) on delete restrict,
  title text not null check (char_length(btrim(title)) between 3 and 180),
  description text,
  assignee_id uuid not null references auth.users(id) on delete restrict,
  created_by uuid not null references auth.users(id) on delete restrict,
  status text not null default 'open'
    check (status in ('open','in_progress','blocked','completed','cancelled')),
  due_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now()
);
create index report_tasks_report_status on public.report_tasks(report_id, status);
create index report_tasks_assignee_due on public.report_tasks(assignee_id, due_at);

create table public.report_transfers (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  coordinator_id uuid not null references auth.users(id) on delete restrict,
  agency_name text not null check (char_length(btrim(agency_name)) between 2 and 240),
  transfer_reference text,
  sent_at timestamptz,
  acknowledged_at timestamptz,
  expected_response_at timestamptz,
  response_received_at timestamptz,
  previous_workflow_status text not null check (previous_workflow_status in
    ('new','checking','awaiting_assignment','in_progress')),
  status text not null default 'draft'
    check (status in ('draft','sent','acknowledged','responded','overdue','cancelled')),
  response_summary text,
  created_at timestamptz not null default now()
);
create index report_transfers_report_status on public.report_transfers(report_id, status);
create index report_transfers_coordinator on public.report_transfers(coordinator_id, report_id);

create table public.report_outcomes (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  submitted_by uuid not null references auth.users(id) on delete restrict,
  outcome_text text not null check (char_length(btrim(outcome_text)) between 3 and 10000),
  evidence_note text,
  created_at timestamptz not null default now()
);
create index report_outcomes_report_created on public.report_outcomes(report_id, created_at desc);

create table public.report_reviews (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  outcome_id uuid not null references public.report_outcomes(id) on delete restrict,
  reviewer_id uuid not null references auth.users(id) on delete restrict,
  decision text not null check (decision in ('approved','returned')),
  review_note text,
  reviewed_at timestamptz not null default now()
);
create index report_reviews_report_created on public.report_reviews(report_id, reviewed_at desc);

create table public.report_closures (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  outcome_id uuid not null references public.report_outcomes(id) on delete restrict,
  review_id uuid not null references public.report_reviews(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid not null references auth.users(id) on delete restrict,
  closure_reason text not null check (char_length(btrim(closure_reason)) between 3 and 5000),
  approved_at timestamptz not null default now()
);
create index report_closures_report_approved on public.report_closures(report_id, approved_at desc);

create table public.deadline_policies (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 3 and 180),
  category text,
  duration_hours integer not null check (duration_hours between 1 and 8760),
  is_active boolean not null default true,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table public.report_deadlines (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  policy_id uuid references public.deadline_policies(id) on delete set null,
  applied_by uuid not null references auth.users(id) on delete restrict,
  due_at timestamptz not null,
  reason text,
  created_at timestamptz not null default now()
);
create index report_deadlines_report_due on public.report_deadlines(report_id, due_at desc);

create table public.report_events (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  actor_id uuid references auth.users(id) on delete set null,
  event_type text not null,
  from_status text,
  to_status text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index report_events_report_created on public.report_events(report_id, created_at desc);

create table public.report_relations (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  related_report_id uuid not null references public.reports(id) on delete restrict,
  relation_type text not null check (relation_type in ('reopened_from','related_to','duplicate_of')),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  check (report_id <> related_report_id),
  unique (report_id, related_report_id, relation_type)
);

create table public.report_public_updates (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  author_id uuid not null references auth.users(id) on delete restrict,
  content text not null check (char_length(btrim(content)) between 3 and 5000),
  is_published boolean not null default false,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  check ((is_published and published_at is not null) or (not is_published and published_at is null))
);
create index report_public_updates_published
  on public.report_public_updates(report_id, published_at desc) where is_published;

-- 4. RLS helpers. These are private-schema functions; they must not be callable by browser roles.
create or replace function ninh_xa_internal.has_workflow_role(p_role text)
returns boolean
language sql stable security definer
set search_path = ''
as $fn$
  select exists (
    select 1 from public.user_roles ur
    where ur.user_id = (select auth.uid())
      and ur.role_key = p_role and ur.is_active
  );
$fn$;

create or replace function ninh_xa_internal.can_view_workflow_report(p_report_id uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $fn$
  select
    ninh_xa_internal.has_workflow_role('operator')
    or (
      ninh_xa_internal.has_workflow_role('intake')
      and exists (
        select 1 from public.reports r
        where r.id = p_report_id
          and r.workflow_status in ('new','checking','awaiting_assignment')
      )
    )
    or (
      ninh_xa_internal.has_workflow_role('reviewer')
      and exists (
        select 1 from public.reports r
        where r.id = p_report_id
          and r.workflow_status in ('awaiting_review','awaiting_closure')
      )
    )
    or exists (
      select 1 from public.report_assignments a
      where a.report_id = p_report_id and a.assignee_id = (select auth.uid()) and a.is_active
    )
    or exists (
      select 1 from public.report_transfers t
      where t.report_id = p_report_id and t.coordinator_id = (select auth.uid())
    )
    or exists (
      select 1 from public.report_reviews v
      where v.report_id = p_report_id and v.reviewer_id = (select auth.uid())
    );
$fn$;

create or replace function ninh_xa_internal.can_view_assignment(p_assignee_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $fn$ select ninh_xa_internal.has_workflow_role('operator') or p_assignee_id = (select auth.uid()); $fn$;

create or replace function ninh_xa_internal.can_view_task(p_assignee_id uuid, p_created_by uuid)
returns boolean language sql stable security definer set search_path = ''
as $fn$ select ninh_xa_internal.has_workflow_role('operator')
  or p_assignee_id = (select auth.uid()) or p_created_by = (select auth.uid()); $fn$;

create or replace function ninh_xa_internal.can_view_transfer(p_coordinator_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $fn$ select ninh_xa_internal.has_workflow_role('operator') or p_coordinator_id = (select auth.uid()); $fn$;

create or replace function ninh_xa_internal.can_view_outcome(p_report_id uuid, p_submitted_by uuid)
returns boolean language sql stable security definer set search_path = ''
as $fn$
  select ninh_xa_internal.has_workflow_role('operator')
    or p_submitted_by = (select auth.uid())
    or (ninh_xa_internal.has_workflow_role('reviewer')
      and ninh_xa_internal.can_view_workflow_report(p_report_id));
$fn$;

create or replace function ninh_xa_internal.can_view_review(p_reviewer_id uuid, p_outcome_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $fn$
  select ninh_xa_internal.has_workflow_role('operator')
    or p_reviewer_id = (select auth.uid())
    or exists (select 1 from public.report_outcomes o
      where o.id=p_outcome_id and o.submitted_by=(select auth.uid()));
$fn$;

create or replace function ninh_xa_internal.can_view_closure(
  p_report_id uuid, p_requested_by uuid, p_approved_by uuid
) returns boolean language sql stable security definer set search_path = ''
as $fn$
  select ninh_xa_internal.has_workflow_role('operator')
    or p_requested_by=(select auth.uid()) or p_approved_by=(select auth.uid())
    or (ninh_xa_internal.has_workflow_role('reviewer')
      and ninh_xa_internal.can_view_workflow_report(p_report_id));
$fn$;

create or replace function ninh_xa_internal.can_view_deadline(p_report_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $fn$
  select ninh_xa_internal.has_workflow_role('operator')
    or exists (select 1 from public.report_assignments a
      where a.report_id=p_report_id and a.assignee_id=(select auth.uid()) and a.is_active);
$fn$;

create or replace function ninh_xa_internal.can_view_event(p_report_id uuid, p_actor_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $fn$
  select ninh_xa_internal.can_view_workflow_report(p_report_id)
    and (
      ninh_xa_internal.has_workflow_role('operator')
      or p_actor_id=(select auth.uid())
      or ninh_xa_internal.has_workflow_role('reviewer')
    );
$fn$;

create or replace function ninh_xa_internal.can_view_public_update(p_report_id uuid, p_author_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $fn$
  select ninh_xa_internal.has_workflow_role('operator')
    or p_author_id=(select auth.uid())
    or exists (select 1 from public.report_assignments a
      where a.report_id=p_report_id and a.assignee_id=(select auth.uid()) and a.is_active)
    or (ninh_xa_internal.has_workflow_role('reviewer')
      and ninh_xa_internal.can_view_workflow_report(p_report_id));
$fn$;

revoke all on function ninh_xa_internal.has_workflow_role(text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.can_view_workflow_report(uuid) from public, anon, authenticated;
-- RLS policy expressions execute as the requesting role; grant only these read-only predicates.
grant usage on schema ninh_xa_internal to authenticated;
grant execute on function ninh_xa_internal.has_workflow_role(text) to authenticated;
grant execute on function ninh_xa_internal.can_view_workflow_report(uuid) to authenticated;
revoke all on function ninh_xa_internal.can_view_assignment(uuid) from public, anon, authenticated;
revoke all on function ninh_xa_internal.can_view_task(uuid,uuid) from public, anon, authenticated;
revoke all on function ninh_xa_internal.can_view_transfer(uuid) from public, anon, authenticated;
revoke all on function ninh_xa_internal.can_view_outcome(uuid,uuid) from public, anon, authenticated;
revoke all on function ninh_xa_internal.can_view_review(uuid,uuid) from public, anon, authenticated;
revoke all on function ninh_xa_internal.can_view_closure(uuid,uuid,uuid) from public, anon, authenticated;
revoke all on function ninh_xa_internal.can_view_deadline(uuid) from public, anon, authenticated;
revoke all on function ninh_xa_internal.can_view_event(uuid,uuid) from public, anon, authenticated;
revoke all on function ninh_xa_internal.can_view_public_update(uuid,uuid) from public, anon, authenticated;
grant execute on function ninh_xa_internal.can_view_assignment(uuid) to authenticated;
grant execute on function ninh_xa_internal.can_view_task(uuid,uuid) to authenticated;
grant execute on function ninh_xa_internal.can_view_transfer(uuid) to authenticated;
grant execute on function ninh_xa_internal.can_view_outcome(uuid,uuid) to authenticated;
grant execute on function ninh_xa_internal.can_view_review(uuid,uuid) to authenticated;
grant execute on function ninh_xa_internal.can_view_closure(uuid,uuid,uuid) to authenticated;
grant execute on function ninh_xa_internal.can_view_deadline(uuid) to authenticated;
grant execute on function ninh_xa_internal.can_view_event(uuid,uuid) to authenticated;
grant execute on function ninh_xa_internal.can_view_public_update(uuid,uuid) to authenticated;


-- 5. RLS and least-privilege grants.
alter table public.user_roles enable row level security;
alter table public.workflow_settings enable row level security;
alter table public.report_assignments enable row level security;
alter table public.report_tasks enable row level security;
alter table public.report_transfers enable row level security;
alter table public.report_outcomes enable row level security;
alter table public.report_reviews enable row level security;
alter table public.report_closures enable row level security;
alter table public.deadline_policies enable row level security;
alter table public.report_deadlines enable row level security;
alter table public.report_events enable row level security;
alter table public.report_relations enable row level security;
alter table public.report_public_updates enable row level security;

revoke all on public.user_roles, public.workflow_settings, public.report_assignments,
  public.report_tasks, public.report_transfers, public.report_outcomes, public.report_reviews,
  public.report_closures, public.deadline_policies, public.report_deadlines,
  public.report_events, public.report_relations, public.report_public_updates
from public, anon, authenticated;

grant select on public.user_roles, public.workflow_settings, public.report_assignments,
  public.report_tasks, public.report_transfers, public.report_outcomes, public.report_reviews,
  public.report_closures, public.deadline_policies, public.report_deadlines,
  public.report_events, public.report_relations, public.report_public_updates
to authenticated;

-- Reports remain row-scoped by RLS. Browser roles can read only safe columns.
-- The citizen lookup hash is write-only for submission and is never readable through the Data API.
revoke select on table public.reports from public, anon, authenticated;
revoke select (lookup_secret_hash) on table public.reports from public, anon, authenticated;
grant select (
  id, report_code, category, description, location_text, contact,
  status, created_at, updated_at, workflow_status
) on table public.reports to authenticated;

-- All workflow state changes must use audited RPCs; no browser role may update reports directly.
revoke update on table public.reports from public, anon, authenticated;
revoke update (
  id, report_code, category, description, location_text, contact,
  status, created_at, updated_at, lookup_secret_hash, workflow_status
) on table public.reports from public, anon, authenticated;

-- Citizens may insert only the fields required by the existing submit flow.
-- id/status/timestamps/workflow_status are generated or set by defaults/triggers.
revoke insert on table public.reports from public, anon, authenticated;
revoke insert (
  id, report_code, category, description, location_text, contact,
  status, created_at, updated_at, lookup_secret_hash, workflow_status
) on table public.reports from public, anon, authenticated;
grant insert (
  report_code, lookup_secret_hash, category, description, location_text, contact
) on table public.reports to anon, authenticated;

-- Extend the existing restrictive reports policy so workflow roles can read only
-- cases within their assignment/review scope. Legacy admin_members retain full access.
drop policy if exists "restrict report reads to admins" on public.reports;
create policy "restrict report reads to admins"
on public.reports as restrictive for select
to anon, authenticated
using (
  ninh_xa_internal.current_user_is_admin()
  or ninh_xa_internal.can_view_workflow_report(id)
);

create policy workflow_roles_read_self_or_admin on public.user_roles
for select to authenticated
using (user_id = (select auth.uid()) or ninh_xa_internal.has_workflow_role('system_admin'));

create policy workflow_settings_read_admin on public.workflow_settings
for select to authenticated
using (ninh_xa_internal.has_workflow_role('system_admin'));

-- Consolidate legacy admin_members and workflow-role reads into one permissive policy.
-- The restrictive fence above independently enforces the same upper bound.
drop policy if exists "admins can read reports" on public.reports;
create policy reports_workflow_read_scope on public.reports
for select to authenticated
using (
  ninh_xa_internal.current_user_is_admin()
  or ninh_xa_internal.can_view_workflow_report(id)
);

-- Remove legacy direct update path; workflow changes are made only through audited RPCs.
drop policy if exists "admins can update reports" on public.reports;
drop policy if exists "restrict report updates to admins" on public.reports;

-- Citizen inserts must land in the intake queue; internal workflow states are never client supplied.
drop policy if exists "restrict report inserts to valid citizen fields" on public.reports;
create policy "restrict report inserts to valid citizen fields"
on public.reports as restrictive for insert
to anon, authenticated
with check (
  status = 'received'
  and workflow_status = 'new'
  and char_length(description) between 15 and 3000
  and char_length(location_text) between 3 and 500
  and (lookup_secret_hash is null or lookup_secret_hash ~ '^[a-f0-9]{64}

create policy workflow_assignments_read_scope on public.report_assignments
for select to authenticated
using (ninh_xa_internal.can_view_assignment(assignee_id));

create policy workflow_tasks_read_scope on public.report_tasks
for select to authenticated
using (ninh_xa_internal.can_view_task(assignee_id, created_by));

create policy workflow_transfers_read_scope on public.report_transfers
for select to authenticated
using (ninh_xa_internal.can_view_transfer(coordinator_id));

create policy workflow_outcomes_read_scope on public.report_outcomes
for select to authenticated
using (ninh_xa_internal.can_view_outcome(report_id, submitted_by));

create policy workflow_reviews_read_scope on public.report_reviews
for select to authenticated
using (ninh_xa_internal.can_view_review(reviewer_id, outcome_id));

create policy workflow_closures_read_scope on public.report_closures
for select to authenticated
using (ninh_xa_internal.can_view_closure(report_id, requested_by, approved_by));

create policy workflow_deadline_policies_read_operator on public.deadline_policies
for select to authenticated
using (ninh_xa_internal.has_workflow_role('operator')
  or ninh_xa_internal.has_workflow_role('system_admin'));

create policy workflow_deadlines_read_scope on public.report_deadlines
for select to authenticated
using (ninh_xa_internal.can_view_deadline(report_id));

create policy workflow_events_read_scope on public.report_events
for select to authenticated
using (ninh_xa_internal.can_view_event(report_id, actor_id));

create policy workflow_relations_read_scope on public.report_relations
for select to authenticated
using (ninh_xa_internal.can_view_workflow_report(report_id)
  and ninh_xa_internal.can_view_workflow_report(related_report_id));

create policy workflow_public_updates_read_scope on public.report_public_updates
for select to authenticated
using (ninh_xa_internal.can_view_public_update(report_id, author_id));

-- No INSERT/UPDATE/DELETE policies are created for workflow tables.
-- Browser clients may SELECT only rows allowed above; all mutations go through RPC.

-- 6. Private assertion helper for RPC functions.
create or replace function ninh_xa_internal.require_workflow_role(p_role text)
returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_uid uuid;
begin
  v_uid := (select auth.uid());
  if v_uid is null then raise exception 'Authentication required' using errcode = '28000'; end if;
  if not ninh_xa_internal.has_workflow_role(p_role) then
    raise exception 'Insufficient workflow permission' using errcode = '42501';
  end if;
  return v_uid;
end;
$fn$;
revoke all on function ninh_xa_internal.require_workflow_role(text) from public, anon, authenticated;

-- 7. RPC: operator explicitly classifies unresolved legacy reports; no implicit closure/transfer.
create or replace function ninh_xa_internal.workflow_classify_legacy_report(
  p_report_id uuid, p_target_status text, p_reason text
) returns void
language plpgsql security definer
set search_path = ''
as $fn$
declare
  v_actor uuid;
  v_legacy_status text;
  v_current_workflow_status text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  perform 1 from public.reports where id = p_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;

  select status, workflow_status into v_legacy_status, v_current_workflow_status
  from public.reports where id = p_report_id;
  if p_target_status is null then
    raise exception 'Target workflow status is required' using errcode = '22023';
  end if;
  if p_target_status not in ('checking','awaiting_assignment','in_progress','paused') then
    raise exception 'Legacy reports may only be classified to checking, awaiting_assignment, in_progress or paused'
      using errcode = '22023';
  end if;
  if v_legacy_status is null or v_legacy_status not in ('resolved','transferred') then
    raise exception 'Only legacy resolved/transferred reports require manual classification'
      using errcode = '22023';
  end if;
  if v_current_workflow_status is not null then
    raise exception 'Report has already been classified' using errcode = '23505';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 10 and 1000 then
    raise exception 'Classification reason must be 10..1000 characters' using errcode = '22023';
  end if;
  if exists(select 1 from public.report_assignments where report_id = p_report_id)
     or exists(select 1 from public.report_tasks where report_id = p_report_id)
     or exists(select 1 from public.report_transfers where report_id = p_report_id)
     or exists(select 1 from public.report_outcomes where report_id = p_report_id)
     or exists(select 1 from public.report_reviews where report_id = p_report_id)
     or exists(select 1 from public.report_closures where report_id = p_report_id) then
    raise exception 'Legacy report has workflow records and requires a dedicated reconciliation'
      using errcode = '23514';
  end if;

  update public.reports
  set workflow_status = p_target_status, updated_at = now()
  where id = p_report_id;

  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
  values (
    p_report_id,v_actor,'legacy_report_classified',null,p_target_status,
    jsonb_build_object('legacy_status',v_legacy_status,'reason',btrim(p_reason))
  );
end;
$fn$;

-- 7. RPC: operator assigns a primary processor. Previous primary assignment is ended, never deleted.
create or replace function ninh_xa_internal.workflow_assign_report(
  p_report_id uuid, p_assignee_id uuid, p_note text default null
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_assignment uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  perform 1 from public.reports where id = p_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is null or v_from not in ('new','checking','awaiting_assignment','in_progress') then
    raise exception 'Report cannot be assigned in its current state' using errcode='22023';
  end if;
  if not exists (select 1 from public.user_roles where user_id=p_assignee_id and role_key='processor' and is_active) then
    raise exception 'Assignee must have active processor role' using errcode = '22023';
  end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  update public.report_assignments set is_active=false, ended_at=now()
    where report_id=p_report_id and is_active and is_primary;
  insert into public.report_assignments(report_id,assigned_by,assignee_id,assignment_note)
    values(p_report_id,v_actor,p_assignee_id,nullif(btrim(p_note),'')) returning id into v_assignment;
  update public.reports set workflow_status='in_progress', updated_at=now() where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'assigned',v_from,'in_progress',
      '{}'::jsonb);
  return v_assignment;
end;
$fn$;

-- RPC: processor submits an outcome. A new outcome invalidates no history; it returns workflow to review.
create or replace function ninh_xa_internal.workflow_submit_outcome(
  p_report_id uuid, p_outcome_text text, p_evidence_note text default null
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_outcome uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('processor');
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  if not exists (select 1 from public.report_assignments
    where report_id=p_report_id and assignee_id=v_actor and is_active) then
    raise exception 'Report is not assigned to current processor' using errcode='42501';
  end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is null or v_from not in ('in_progress','awaiting_citizen') then
    raise exception 'Report is not ready for an outcome' using errcode='22023';
  end if;
  insert into public.report_outcomes(report_id,submitted_by,outcome_text,evidence_note)
    values(p_report_id,v_actor,btrim(p_outcome_text),nullif(btrim(p_evidence_note),'')) returning id into v_outcome;
  update public.reports set workflow_status='awaiting_review',updated_at=now() where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'outcome_submitted',v_from,'awaiting_review','{}'::jsonb);
  return v_outcome;
end;
$fn$;

-- RPC: reviewer checks a specific outcome; current operator account may also hold reviewer role.
create or replace function ninh_xa_internal.workflow_review_outcome(
  p_report_id uuid, p_outcome_id uuid, p_decision text, p_note text default null
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_review uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('reviewer');
  if p_decision not in ('approved','returned') then raise exception 'Invalid review decision' using errcode='22023'; end if;
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  if not exists (select 1 from public.report_outcomes o where o.id=p_outcome_id and o.report_id=p_report_id
    and o.id=(select o2.id from public.report_outcomes o2 where o2.report_id=p_report_id
      order by o2.created_at desc, o2.id desc limit 1)) then
    raise exception 'Outcome is not the latest outcome for this report' using errcode='22023';
  end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is distinct from 'awaiting_review' then raise exception 'Report is not awaiting review' using errcode='22023'; end if;
  insert into public.report_reviews(report_id,outcome_id,reviewer_id,decision,review_note)
    values(p_report_id,p_outcome_id,v_actor,p_decision,nullif(btrim(p_note),'')) returning id into v_review;
  update public.reports set workflow_status=case when p_decision='approved'
    then 'awaiting_closure' else 'in_progress' end, updated_at=now()
    where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,case when p_decision='approved' then 'review_approved' else 'review_returned' end,
      v_from,case when p_decision='approved' then 'awaiting_closure' else 'in_progress' end,
      jsonb_build_object('decision',p_decision));
  return v_review;
end;
$fn$;

-- RPC: operator approves closure only against a positive review of the latest submitted outcome.
-- The same account may review and approve in the current phase. The setting can enforce separation later.
create or replace function ninh_xa_internal.workflow_approve_closure(
  p_report_id uuid, p_review_id uuid, p_reason text
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_review public.report_reviews%rowtype; v_closure uuid; v_from text; v_require_distinct boolean;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 5000 then
    raise exception 'A closure reason of 3..5000 characters is required' using errcode='22023';
  end if;
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  select * into v_review from public.report_reviews
    where id=p_review_id and report_id=p_report_id and decision='approved'
    order by reviewed_at desc, id desc limit 1;
  if not found then raise exception 'A positive review is required before closure' using errcode='42501'; end if;
  if (select workflow_status from public.reports where id=p_report_id) is distinct from 'awaiting_closure' then
    raise exception 'Report is not awaiting closure or is already closed' using errcode='22023';
  end if;
  if exists(select 1 from public.report_closures
    where report_id=p_report_id and outcome_id=v_review.outcome_id and review_id=p_review_id) then
    raise exception 'This review has already been used to close the report' using errcode='22023';
  end if;
  if not exists (select 1 from public.report_outcomes o
    where o.id=v_review.outcome_id and o.report_id=p_report_id
      and o.id=(select o2.id from public.report_outcomes o2 where o2.report_id=p_report_id
        order by o2.created_at desc, o2.id desc limit 1)) then
    raise exception 'Review is not for the latest outcome' using errcode='42501';
  end if;
  if v_review.id <> (select v.id from public.report_reviews v
    where v.report_id=p_report_id and v.outcome_id=v_review.outcome_id
    order by v.reviewed_at desc, v.id desc limit 1) then
    raise exception 'A newer review decision exists for this outcome' using errcode='42501';
  end if;
  select coalesce((setting_value #>> '{}')::boolean,false) into v_require_distinct
    from public.workflow_settings where setting_key='require_distinct_closure_actors';
  if coalesce(v_require_distinct,false) and v_review.reviewer_id=v_actor then
    raise exception 'Reviewer and approver must be different users' using errcode='42501';
  end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  insert into public.report_closures(report_id,outcome_id,review_id,requested_by,approved_by,closure_reason)
    values(p_report_id,v_review.outcome_id,p_review_id,v_review.reviewer_id,v_actor,btrim(p_reason))
    returning id into v_closure;
  update public.reports set workflow_status='closed',updated_at=now() where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'closure_approved',v_from,'closed',
      '{}'::jsonb);
  return v_closure;
end;
$fn$;

-- RPC: only operator reopens; old closure and events remain untouched.
create or replace function ninh_xa_internal.workflow_reopen_report(
  p_report_id uuid, p_reason text
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_event uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 1000 then
    raise exception 'A reopening reason of 3..1000 characters is required' using errcode='22023';
  end if;
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is distinct from 'closed' then raise exception 'Only closed reports can be reopened' using errcode='22023'; end if;
  -- Reopening the same case is an event, not a self-relation. Historical closure rows remain intact.
  update public.reports set workflow_status='in_progress',updated_at=now() where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'report_reopened',v_from,'in_progress',jsonb_build_object('reason',btrim(p_reason)))
    returning id into v_event;
  return v_event;
end;
$fn$;

-- RPC: transfer record creation, tracked by an assigned coordinator.
create or replace function ninh_xa_internal.workflow_create_transfer(
  p_report_id uuid, p_coordinator_id uuid, p_agency_name text,
  p_reference text default null, p_expected_response_at timestamptz default null
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_transfer uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is null or v_from not in ('new','checking','awaiting_assignment','in_progress') then
    raise exception 'Report cannot be transferred in its current state' using errcode='22023';
  end if;
  if p_agency_name is null or char_length(btrim(p_agency_name)) not between 2 and 240 then
    raise exception 'Agency name must be 2..240 characters' using errcode='22023';
  end if;
  if p_expected_response_at is not null and p_expected_response_at <= now() then
    raise exception 'Expected response time must be in the future' using errcode='22023';
  end if;
  if p_coordinator_id is null or not exists(select 1 from public.user_roles where user_id=p_coordinator_id
    and role_key='transfer_coordinator' and is_active) then
    raise exception 'Coordinator must have active transfer_coordinator role' using errcode='22023';
  end if;
  if exists(select 1 from public.report_transfers
    where report_id=p_report_id and status in ('draft','sent','acknowledged','overdue')) then
    raise exception 'An active agency transfer already exists for this report' using errcode='23505';
  end if;
  insert into public.report_transfers(report_id,coordinator_id,agency_name,transfer_reference,expected_response_at,previous_workflow_status)
    values(p_report_id,p_coordinator_id,btrim(p_agency_name),nullif(btrim(p_reference),''),p_expected_response_at,v_from)
    returning id into v_transfer;
  -- A draft is not yet sent; the case remains in its current processing state.
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'transfer_created',v_from,v_from,'{}'::jsonb);
  return v_transfer;
end;
$fn$;

-- RPC: coordinator records dispatch/acknowledgement/response; no automatic closure.
create or replace function ninh_xa_internal.workflow_update_transfer(
  p_transfer_id uuid, p_status text, p_response_summary text default null
) returns void
language plpgsql security definer
set search_path = ''
as $fn$
declare
  v_actor uuid;
  v_report_id uuid;
  v_report_status text;
  v_next_report_status text;
  v_transfer public.report_transfers%rowtype;
begin
  v_actor := (select auth.uid());
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not ninh_xa_internal.has_workflow_role('transfer_coordinator')
    and not ninh_xa_internal.has_workflow_role('operator') then
    raise exception 'Insufficient workflow permission' using errcode='42501';
  end if;

  -- Lock order is always report -> transfer, matching the other workflow RPCs.
  select report_id into v_report_id from public.report_transfers where id=p_transfer_id;
  if not found then raise exception 'Transfer not found' using errcode='P0002'; end if;
  perform 1 from public.reports where id=v_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  select workflow_status into v_report_status from public.reports where id=v_report_id;
  if v_report_status is null or v_report_status in ('closed','rejected') then
    raise exception 'Cannot update transfer for a closed or rejected report' using errcode='22023';
  end if;
  select * into v_transfer from public.report_transfers where id=p_transfer_id for update;
  if not found or v_transfer.report_id <> v_report_id then
    raise exception 'Transfer not found or changed' using errcode='P0002';
  end if;
  if v_transfer.coordinator_id <> v_actor
    and not ninh_xa_internal.has_workflow_role('operator') then
    -- Do not disclose whether another coordinator's transfer ID exists.
    raise exception 'Transfer not found' using errcode='P0002';
  end if;
  if p_status not in ('sent','acknowledged','responded','overdue','cancelled') then
    raise exception 'Invalid transfer status' using errcode='22023';
  end if;
  if not (
    (v_transfer.status='draft' and p_status in ('sent','cancelled')) or
    (v_transfer.status='sent' and p_status in ('acknowledged','overdue','cancelled')) or
    (v_transfer.status='acknowledged' and p_status in ('responded','overdue','cancelled')) or
    (v_transfer.status='overdue' and p_status in ('acknowledged','responded','cancelled'))
  ) then raise exception 'Invalid transfer state transition' using errcode='22023'; end if;
  if p_status='overdue' and
     (v_transfer.expected_response_at is null or v_transfer.expected_response_at > now()) then
    raise exception 'Transfer cannot be marked overdue before its expected response time' using errcode='22023';
  end if;
  if p_status='responded' and v_report_status <> 'awaiting_agency' then
    raise exception 'Report is not waiting for an agency response' using errcode='22023';
  end if;
  update public.report_transfers set status=p_status,
    sent_at=case when p_status='sent' then coalesce(sent_at,now()) else sent_at end,
    acknowledged_at=case when p_status='acknowledged' then coalesce(acknowledged_at,now()) else acknowledged_at end,
    response_received_at=case when p_status='responded' then coalesce(response_received_at,now()) else response_received_at end,
    response_summary=coalesce(nullif(btrim(p_response_summary),''),response_summary)
    where id=p_transfer_id;
  v_next_report_status := v_report_status;
  if p_status='sent' then
    v_next_report_status := 'awaiting_agency';
  elsif p_status='responded' then
    v_next_report_status := 'in_progress';
  elsif p_status='cancelled' then
    v_next_report_status := coalesce(v_transfer.previous_workflow_status,'in_progress');
  end if;
  if v_next_report_status <> v_report_status then
    update public.reports set workflow_status=v_next_report_status,updated_at=now() where id=v_report_id;
  end if;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(v_report_id,v_actor,'transfer_status_changed',v_report_status,v_next_report_status,
      jsonb_build_object('from',v_transfer.status,'to',p_status));
end;
$fn$;

-- RPC: operator applies a per-case deadline; existing deadlines are preserved as history.

-- Public RPCs are SECURITY INVOKER wrappers around non-exposed privileged functions.
-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_classify_legacy_report(
  p_report_id uuid, p_target_status text, p_reason text
)
returns void
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_classify_legacy_report($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_assign_report(
  p_report_id uuid, p_assignee_id uuid, p_note text default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_assign_report($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_submit_outcome(
  p_report_id uuid, p_outcome_text text, p_evidence_note text default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_submit_outcome($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_review_outcome(
  p_report_id uuid, p_outcome_id uuid, p_decision text, p_note text default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_review_outcome($1, $2, $3, $4);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_approve_closure(
  p_report_id uuid, p_review_id uuid, p_reason text
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_approve_closure($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_reopen_report(
  p_report_id uuid, p_reason text
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_reopen_report($1, $2);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_create_transfer(
  p_report_id uuid, p_coordinator_id uuid, p_agency_name text,
  p_reference text default null, p_expected_response_at timestamptz default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_create_transfer($1, $2, $3, $4, $5);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_update_transfer(
  p_transfer_id uuid, p_status text, p_response_summary text default null
)
returns void
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_update_transfer($1, $2, $3);
$wrapper$;


-- The internal schema must remain excluded from Supabase Data API exposed schemas.
grant usage on schema ninh_xa_internal to authenticated, anon;
-- Privileged implementation functions require explicit grants; public wrappers are invoker-only.
revoke all on function ninh_xa_internal.workflow_classify_legacy_report(uuid,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_classify_legacy_report(uuid,text,text) to authenticated;
revoke all on function public.workflow_classify_legacy_report(uuid,text,text) from public, anon, authenticated;
grant execute on function public.workflow_classify_legacy_report(uuid,text,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_assign_report(uuid,uuid,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_assign_report(uuid,uuid,text) to authenticated;
revoke all on function public.workflow_assign_report(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.workflow_assign_report(uuid,uuid,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_submit_outcome(uuid,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_submit_outcome(uuid,text,text) to authenticated;
revoke all on function public.workflow_submit_outcome(uuid,text,text) from public, anon, authenticated;
grant execute on function public.workflow_submit_outcome(uuid,text,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_review_outcome(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_review_outcome(uuid,uuid,text,text) to authenticated;
revoke all on function public.workflow_review_outcome(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.workflow_review_outcome(uuid,uuid,text,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_approve_closure(uuid,uuid,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_approve_closure(uuid,uuid,text) to authenticated;
revoke all on function public.workflow_approve_closure(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.workflow_approve_closure(uuid,uuid,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_reopen_report(uuid,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_reopen_report(uuid,text) to authenticated;
revoke all on function public.workflow_reopen_report(uuid,text) from public, anon, authenticated;
grant execute on function public.workflow_reopen_report(uuid,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_create_transfer(uuid,uuid,text,text,timestamptz) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_create_transfer(uuid,uuid,text,text,timestamptz) to authenticated;
revoke all on function public.workflow_create_transfer(uuid,uuid,text,text,timestamptz) from public, anon, authenticated;
grant execute on function public.workflow_create_transfer(uuid,uuid,text,text,timestamptz) to authenticated;
revoke all on function ninh_xa_internal.workflow_update_transfer(uuid,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_update_transfer(uuid,text,text) to authenticated;
revoke all on function public.workflow_update_transfer(uuid,text,text) from public, anon, authenticated;
grant execute on function public.workflow_update_transfer(uuid,text,text) to authenticated;

-- Supplementary RPCs override selected internal implementations; wrappers delegate by stable signature.
-- NINH XA SO workflow V1.1 - supplementary RPC implementation draft.
-- STATUS: REVIEW ONLY. Do not apply to the shared Supabase project.
-- Preconditions: base workflow tables + helpers from report-workflow-sql-rls-rpc-draft-v1.1.md.
-- Related-report creation is included below. The citizen's initial submit flow still uses its
-- legacy browser-generated code/secret until a separately approved compatibility migration.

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
          jsonb_build_object('from', v_task.status,
                             'to', p_status, 'note', nullif(btrim(p_note), '')));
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
          jsonb_build_object('due_at', p_due_at));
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
          jsonb_build_object('reason', btrim(p_reason)));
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

  -- The relation table is the canonical, dual-scope-protected record.
  -- Do not place the other report ID or relation-existence marker in either
  -- report's event stream: event visibility is scoped per report, not per relation.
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
grant execute on function ninh_xa_internal.lookup_report_public_updates(text,text) to authenticated;
revoke all on function public.lookup_report_public_updates(text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.lookup_report_public_updates(text,text) to anon;
grant execute on function public.lookup_report_public_updates(text,text) to anon, authenticated;
revoke all on function ninh_xa_internal.workflow_create_related_report(uuid,text,text,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_create_related_report(uuid,text,text,text,text) to authenticated;
revoke all on function public.workflow_create_related_report(uuid,text,text,text,text) from public, anon, authenticated;
grant execute on function public.workflow_create_related_report(uuid,text,text,text,text) to authenticated;

commit;
)
);

create policy workflow_assignments_read_scope on public.report_assignments
for select to authenticated
using (ninh_xa_internal.can_view_assignment(assignee_id));

create policy workflow_tasks_read_scope on public.report_tasks
for select to authenticated
using (ninh_xa_internal.can_view_task(assignee_id, created_by));

create policy workflow_transfers_read_scope on public.report_transfers
for select to authenticated
using (ninh_xa_internal.can_view_transfer(coordinator_id));

create policy workflow_outcomes_read_scope on public.report_outcomes
for select to authenticated
using (ninh_xa_internal.can_view_outcome(report_id, submitted_by));

create policy workflow_reviews_read_scope on public.report_reviews
for select to authenticated
using (ninh_xa_internal.can_view_review(reviewer_id, outcome_id));

create policy workflow_closures_read_scope on public.report_closures
for select to authenticated
using (ninh_xa_internal.can_view_closure(report_id, requested_by, approved_by));

create policy workflow_deadline_policies_read_operator on public.deadline_policies
for select to authenticated
using (ninh_xa_internal.has_workflow_role('operator')
  or ninh_xa_internal.has_workflow_role('system_admin'));

create policy workflow_deadlines_read_scope on public.report_deadlines
for select to authenticated
using (ninh_xa_internal.can_view_deadline(report_id));

create policy workflow_events_read_scope on public.report_events
for select to authenticated
using (ninh_xa_internal.can_view_event(report_id, actor_id));

create policy workflow_relations_read_scope on public.report_relations
for select to authenticated
using (ninh_xa_internal.can_view_workflow_report(report_id)
  and ninh_xa_internal.can_view_workflow_report(related_report_id));

create policy workflow_public_updates_read_scope on public.report_public_updates
for select to authenticated
using (ninh_xa_internal.can_view_public_update(report_id, author_id));

-- No INSERT/UPDATE/DELETE policies are created for workflow tables.
-- Browser clients may SELECT only rows allowed above; all mutations go through RPC.

-- 6. Private assertion helper for RPC functions.
create or replace function ninh_xa_internal.require_workflow_role(p_role text)
returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_uid uuid;
begin
  v_uid := (select auth.uid());
  if v_uid is null then raise exception 'Authentication required' using errcode = '28000'; end if;
  if not ninh_xa_internal.has_workflow_role(p_role) then
    raise exception 'Insufficient workflow permission' using errcode = '42501';
  end if;
  return v_uid;
end;
$fn$;
revoke all on function ninh_xa_internal.require_workflow_role(text) from public, anon, authenticated;

-- 7. RPC: operator explicitly classifies unresolved legacy reports; no implicit closure/transfer.
create or replace function ninh_xa_internal.workflow_classify_legacy_report(
  p_report_id uuid, p_target_status text, p_reason text
) returns void
language plpgsql security definer
set search_path = ''
as $fn$
declare
  v_actor uuid;
  v_legacy_status text;
  v_current_workflow_status text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  perform 1 from public.reports where id = p_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;

  select status, workflow_status into v_legacy_status, v_current_workflow_status
  from public.reports where id = p_report_id;
  if p_target_status is null then
    raise exception 'Target workflow status is required' using errcode = '22023';
  end if;
  if p_target_status not in ('checking','awaiting_assignment','in_progress','paused') then
    raise exception 'Legacy reports may only be classified to checking, awaiting_assignment, in_progress or paused'
      using errcode = '22023';
  end if;
  if v_legacy_status is null or v_legacy_status not in ('resolved','transferred') then
    raise exception 'Only legacy resolved/transferred reports require manual classification'
      using errcode = '22023';
  end if;
  if v_current_workflow_status is not null then
    raise exception 'Report has already been classified' using errcode = '23505';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 10 and 1000 then
    raise exception 'Classification reason must be 10..1000 characters' using errcode = '22023';
  end if;
  if exists(select 1 from public.report_assignments where report_id = p_report_id)
     or exists(select 1 from public.report_tasks where report_id = p_report_id)
     or exists(select 1 from public.report_transfers where report_id = p_report_id)
     or exists(select 1 from public.report_outcomes where report_id = p_report_id)
     or exists(select 1 from public.report_reviews where report_id = p_report_id)
     or exists(select 1 from public.report_closures where report_id = p_report_id) then
    raise exception 'Legacy report has workflow records and requires a dedicated reconciliation'
      using errcode = '23514';
  end if;

  update public.reports
  set workflow_status = p_target_status, updated_at = now()
  where id = p_report_id;

  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
  values (
    p_report_id,v_actor,'legacy_report_classified',null,p_target_status,
    jsonb_build_object('legacy_status',v_legacy_status,'reason',btrim(p_reason))
  );
end;
$fn$;

-- 7. RPC: operator assigns a primary processor. Previous primary assignment is ended, never deleted.
create or replace function ninh_xa_internal.workflow_assign_report(
  p_report_id uuid, p_assignee_id uuid, p_note text default null
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_assignment uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  perform 1 from public.reports where id = p_report_id for update;
  if not found then raise exception 'Report not found' using errcode = 'P0002'; end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is null or v_from not in ('new','checking','awaiting_assignment','in_progress') then
    raise exception 'Report cannot be assigned in its current state' using errcode='22023';
  end if;
  if not exists (select 1 from public.user_roles where user_id=p_assignee_id and role_key='processor' and is_active) then
    raise exception 'Assignee must have active processor role' using errcode = '22023';
  end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  update public.report_assignments set is_active=false, ended_at=now()
    where report_id=p_report_id and is_active and is_primary;
  insert into public.report_assignments(report_id,assigned_by,assignee_id,assignment_note)
    values(p_report_id,v_actor,p_assignee_id,nullif(btrim(p_note),'')) returning id into v_assignment;
  update public.reports set workflow_status='in_progress', updated_at=now() where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'assigned',v_from,'in_progress',
      '{}'::jsonb);
  return v_assignment;
end;
$fn$;

-- RPC: processor submits an outcome. A new outcome invalidates no history; it returns workflow to review.
create or replace function ninh_xa_internal.workflow_submit_outcome(
  p_report_id uuid, p_outcome_text text, p_evidence_note text default null
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_outcome uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('processor');
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  if not exists (select 1 from public.report_assignments
    where report_id=p_report_id and assignee_id=v_actor and is_active) then
    raise exception 'Report is not assigned to current processor' using errcode='42501';
  end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is null or v_from not in ('in_progress','awaiting_citizen') then
    raise exception 'Report is not ready for an outcome' using errcode='22023';
  end if;
  insert into public.report_outcomes(report_id,submitted_by,outcome_text,evidence_note)
    values(p_report_id,v_actor,btrim(p_outcome_text),nullif(btrim(p_evidence_note),'')) returning id into v_outcome;
  update public.reports set workflow_status='awaiting_review',updated_at=now() where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'outcome_submitted',v_from,'awaiting_review','{}'::jsonb);
  return v_outcome;
end;
$fn$;

-- RPC: reviewer checks a specific outcome; current operator account may also hold reviewer role.
create or replace function ninh_xa_internal.workflow_review_outcome(
  p_report_id uuid, p_outcome_id uuid, p_decision text, p_note text default null
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_review uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('reviewer');
  if p_decision not in ('approved','returned') then raise exception 'Invalid review decision' using errcode='22023'; end if;
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  if not exists (select 1 from public.report_outcomes o where o.id=p_outcome_id and o.report_id=p_report_id
    and o.id=(select o2.id from public.report_outcomes o2 where o2.report_id=p_report_id
      order by o2.created_at desc, o2.id desc limit 1)) then
    raise exception 'Outcome is not the latest outcome for this report' using errcode='22023';
  end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is distinct from 'awaiting_review' then raise exception 'Report is not awaiting review' using errcode='22023'; end if;
  insert into public.report_reviews(report_id,outcome_id,reviewer_id,decision,review_note)
    values(p_report_id,p_outcome_id,v_actor,p_decision,nullif(btrim(p_note),'')) returning id into v_review;
  update public.reports set workflow_status=case when p_decision='approved'
    then 'awaiting_closure' else 'in_progress' end, updated_at=now()
    where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,case when p_decision='approved' then 'review_approved' else 'review_returned' end,
      v_from,case when p_decision='approved' then 'awaiting_closure' else 'in_progress' end,
      jsonb_build_object('decision',p_decision));
  return v_review;
end;
$fn$;

-- RPC: operator approves closure only against a positive review of the latest submitted outcome.
-- The same account may review and approve in the current phase. The setting can enforce separation later.
create or replace function ninh_xa_internal.workflow_approve_closure(
  p_report_id uuid, p_review_id uuid, p_reason text
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_review public.report_reviews%rowtype; v_closure uuid; v_from text; v_require_distinct boolean;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 5000 then
    raise exception 'A closure reason of 3..5000 characters is required' using errcode='22023';
  end if;
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  select * into v_review from public.report_reviews
    where id=p_review_id and report_id=p_report_id and decision='approved'
    order by reviewed_at desc, id desc limit 1;
  if not found then raise exception 'A positive review is required before closure' using errcode='42501'; end if;
  if (select workflow_status from public.reports where id=p_report_id) is distinct from 'awaiting_closure' then
    raise exception 'Report is not awaiting closure or is already closed' using errcode='22023';
  end if;
  if exists(select 1 from public.report_closures
    where report_id=p_report_id and outcome_id=v_review.outcome_id and review_id=p_review_id) then
    raise exception 'This review has already been used to close the report' using errcode='22023';
  end if;
  if not exists (select 1 from public.report_outcomes o
    where o.id=v_review.outcome_id and o.report_id=p_report_id
      and o.id=(select o2.id from public.report_outcomes o2 where o2.report_id=p_report_id
        order by o2.created_at desc, o2.id desc limit 1)) then
    raise exception 'Review is not for the latest outcome' using errcode='42501';
  end if;
  if v_review.id <> (select v.id from public.report_reviews v
    where v.report_id=p_report_id and v.outcome_id=v_review.outcome_id
    order by v.reviewed_at desc, v.id desc limit 1) then
    raise exception 'A newer review decision exists for this outcome' using errcode='42501';
  end if;
  select coalesce((setting_value #>> '{}')::boolean,false) into v_require_distinct
    from public.workflow_settings where setting_key='require_distinct_closure_actors';
  if coalesce(v_require_distinct,false) and v_review.reviewer_id=v_actor then
    raise exception 'Reviewer and approver must be different users' using errcode='42501';
  end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  insert into public.report_closures(report_id,outcome_id,review_id,requested_by,approved_by,closure_reason)
    values(p_report_id,v_review.outcome_id,p_review_id,v_review.reviewer_id,v_actor,btrim(p_reason))
    returning id into v_closure;
  update public.reports set workflow_status='closed',updated_at=now() where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'closure_approved',v_from,'closed',
      '{}'::jsonb);
  return v_closure;
end;
$fn$;

-- RPC: only operator reopens; old closure and events remain untouched.
create or replace function ninh_xa_internal.workflow_reopen_report(
  p_report_id uuid, p_reason text
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_event uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 1000 then
    raise exception 'A reopening reason of 3..1000 characters is required' using errcode='22023';
  end if;
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is distinct from 'closed' then raise exception 'Only closed reports can be reopened' using errcode='22023'; end if;
  -- Reopening the same case is an event, not a self-relation. Historical closure rows remain intact.
  update public.reports set workflow_status='in_progress',updated_at=now() where id=p_report_id;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'report_reopened',v_from,'in_progress',jsonb_build_object('reason',btrim(p_reason)))
    returning id into v_event;
  return v_event;
end;
$fn$;

-- RPC: transfer record creation, tracked by an assigned coordinator.
create or replace function ninh_xa_internal.workflow_create_transfer(
  p_report_id uuid, p_coordinator_id uuid, p_agency_name text,
  p_reference text default null, p_expected_response_at timestamptz default null
) returns uuid
language plpgsql security definer
set search_path = ''
as $fn$
declare v_actor uuid; v_transfer uuid; v_from text;
begin
  v_actor := ninh_xa_internal.require_workflow_role('operator');
  perform 1 from public.reports where id=p_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  select workflow_status into v_from from public.reports where id=p_report_id;
  if v_from is null or v_from not in ('new','checking','awaiting_assignment','in_progress') then
    raise exception 'Report cannot be transferred in its current state' using errcode='22023';
  end if;
  if p_agency_name is null or char_length(btrim(p_agency_name)) not between 2 and 240 then
    raise exception 'Agency name must be 2..240 characters' using errcode='22023';
  end if;
  if p_expected_response_at is not null and p_expected_response_at <= now() then
    raise exception 'Expected response time must be in the future' using errcode='22023';
  end if;
  if p_coordinator_id is null or not exists(select 1 from public.user_roles where user_id=p_coordinator_id
    and role_key='transfer_coordinator' and is_active) then
    raise exception 'Coordinator must have active transfer_coordinator role' using errcode='22023';
  end if;
  if exists(select 1 from public.report_transfers
    where report_id=p_report_id and status in ('draft','sent','acknowledged','overdue')) then
    raise exception 'An active agency transfer already exists for this report' using errcode='23505';
  end if;
  insert into public.report_transfers(report_id,coordinator_id,agency_name,transfer_reference,expected_response_at,previous_workflow_status)
    values(p_report_id,p_coordinator_id,btrim(p_agency_name),nullif(btrim(p_reference),''),p_expected_response_at,v_from)
    returning id into v_transfer;
  -- A draft is not yet sent; the case remains in its current processing state.
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(p_report_id,v_actor,'transfer_created',v_from,v_from,'{}'::jsonb);
  return v_transfer;
end;
$fn$;

-- RPC: coordinator records dispatch/acknowledgement/response; no automatic closure.
create or replace function ninh_xa_internal.workflow_update_transfer(
  p_transfer_id uuid, p_status text, p_response_summary text default null
) returns void
language plpgsql security definer
set search_path = ''
as $fn$
declare
  v_actor uuid;
  v_report_id uuid;
  v_report_status text;
  v_next_report_status text;
  v_transfer public.report_transfers%rowtype;
begin
  v_actor := (select auth.uid());
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not ninh_xa_internal.has_workflow_role('transfer_coordinator')
    and not ninh_xa_internal.has_workflow_role('operator') then
    raise exception 'Insufficient workflow permission' using errcode='42501';
  end if;

  -- Lock order is always report -> transfer, matching the other workflow RPCs.
  select report_id into v_report_id from public.report_transfers where id=p_transfer_id;
  if not found then raise exception 'Transfer not found' using errcode='P0002'; end if;
  perform 1 from public.reports where id=v_report_id for update;
  if not found then raise exception 'Report not found' using errcode='P0002'; end if;
  select workflow_status into v_report_status from public.reports where id=v_report_id;
  if v_report_status is null or v_report_status in ('closed','rejected') then
    raise exception 'Cannot update transfer for a closed or rejected report' using errcode='22023';
  end if;
  select * into v_transfer from public.report_transfers where id=p_transfer_id for update;
  if not found or v_transfer.report_id <> v_report_id then
    raise exception 'Transfer not found or changed' using errcode='P0002';
  end if;
  if v_transfer.coordinator_id <> v_actor
    and not ninh_xa_internal.has_workflow_role('operator') then
    -- Do not disclose whether another coordinator's transfer ID exists.
    raise exception 'Transfer not found' using errcode='P0002';
  end if;
  if p_status not in ('sent','acknowledged','responded','overdue','cancelled') then
    raise exception 'Invalid transfer status' using errcode='22023';
  end if;
  if not (
    (v_transfer.status='draft' and p_status in ('sent','cancelled')) or
    (v_transfer.status='sent' and p_status in ('acknowledged','overdue','cancelled')) or
    (v_transfer.status='acknowledged' and p_status in ('responded','overdue','cancelled')) or
    (v_transfer.status='overdue' and p_status in ('acknowledged','responded','cancelled'))
  ) then raise exception 'Invalid transfer state transition' using errcode='22023'; end if;
  if p_status='overdue' and
     (v_transfer.expected_response_at is null or v_transfer.expected_response_at > now()) then
    raise exception 'Transfer cannot be marked overdue before its expected response time' using errcode='22023';
  end if;
  if p_status='responded' and v_report_status <> 'awaiting_agency' then
    raise exception 'Report is not waiting for an agency response' using errcode='22023';
  end if;
  update public.report_transfers set status=p_status,
    sent_at=case when p_status='sent' then coalesce(sent_at,now()) else sent_at end,
    acknowledged_at=case when p_status='acknowledged' then coalesce(acknowledged_at,now()) else acknowledged_at end,
    response_received_at=case when p_status='responded' then coalesce(response_received_at,now()) else response_received_at end,
    response_summary=coalesce(nullif(btrim(p_response_summary),''),response_summary)
    where id=p_transfer_id;
  v_next_report_status := v_report_status;
  if p_status='sent' then
    v_next_report_status := 'awaiting_agency';
  elsif p_status='responded' then
    v_next_report_status := 'in_progress';
  elsif p_status='cancelled' then
    v_next_report_status := coalesce(v_transfer.previous_workflow_status,'in_progress');
  end if;
  if v_next_report_status <> v_report_status then
    update public.reports set workflow_status=v_next_report_status,updated_at=now() where id=v_report_id;
  end if;
  insert into public.report_events(report_id,actor_id,event_type,from_status,to_status,details)
    values(v_report_id,v_actor,'transfer_status_changed',v_report_status,v_next_report_status,
      jsonb_build_object('from',v_transfer.status,'to',p_status));
end;
$fn$;

-- RPC: operator applies a per-case deadline; existing deadlines are preserved as history.

-- Public RPCs are SECURITY INVOKER wrappers around non-exposed privileged functions.
-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_classify_legacy_report(
  p_report_id uuid, p_target_status text, p_reason text
)
returns void
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_classify_legacy_report($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_assign_report(
  p_report_id uuid, p_assignee_id uuid, p_note text default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_assign_report($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_submit_outcome(
  p_report_id uuid, p_outcome_text text, p_evidence_note text default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_submit_outcome($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_review_outcome(
  p_report_id uuid, p_outcome_id uuid, p_decision text, p_note text default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_review_outcome($1, $2, $3, $4);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_approve_closure(
  p_report_id uuid, p_review_id uuid, p_reason text
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_approve_closure($1, $2, $3);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_reopen_report(
  p_report_id uuid, p_reason text
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_reopen_report($1, $2);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_create_transfer(
  p_report_id uuid, p_coordinator_id uuid, p_agency_name text,
  p_reference text default null, p_expected_response_at timestamptz default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_create_transfer($1, $2, $3, $4, $5);
$wrapper$;

-- Public invoker wrapper; privileged implementation remains in the non-exposed internal schema.
create or replace function public.workflow_update_transfer(
  p_transfer_id uuid, p_status text, p_response_summary text default null
)
returns void
language sql
security invoker
set search_path = ''
as $wrapper$
  select ninh_xa_internal.workflow_update_transfer($1, $2, $3);
$wrapper$;


-- The internal schema must remain excluded from Supabase Data API exposed schemas.
grant usage on schema ninh_xa_internal to authenticated, anon;
-- Privileged implementation functions require explicit grants; public wrappers are invoker-only.
revoke all on function ninh_xa_internal.workflow_classify_legacy_report(uuid,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_classify_legacy_report(uuid,text,text) to authenticated;
revoke all on function public.workflow_classify_legacy_report(uuid,text,text) from public, anon, authenticated;
grant execute on function public.workflow_classify_legacy_report(uuid,text,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_assign_report(uuid,uuid,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_assign_report(uuid,uuid,text) to authenticated;
revoke all on function public.workflow_assign_report(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.workflow_assign_report(uuid,uuid,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_submit_outcome(uuid,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_submit_outcome(uuid,text,text) to authenticated;
revoke all on function public.workflow_submit_outcome(uuid,text,text) from public, anon, authenticated;
grant execute on function public.workflow_submit_outcome(uuid,text,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_review_outcome(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_review_outcome(uuid,uuid,text,text) to authenticated;
revoke all on function public.workflow_review_outcome(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.workflow_review_outcome(uuid,uuid,text,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_approve_closure(uuid,uuid,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_approve_closure(uuid,uuid,text) to authenticated;
revoke all on function public.workflow_approve_closure(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.workflow_approve_closure(uuid,uuid,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_reopen_report(uuid,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_reopen_report(uuid,text) to authenticated;
revoke all on function public.workflow_reopen_report(uuid,text) from public, anon, authenticated;
grant execute on function public.workflow_reopen_report(uuid,text) to authenticated;
revoke all on function ninh_xa_internal.workflow_create_transfer(uuid,uuid,text,text,timestamptz) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_create_transfer(uuid,uuid,text,text,timestamptz) to authenticated;
revoke all on function public.workflow_create_transfer(uuid,uuid,text,text,timestamptz) from public, anon, authenticated;
grant execute on function public.workflow_create_transfer(uuid,uuid,text,text,timestamptz) to authenticated;
revoke all on function ninh_xa_internal.workflow_update_transfer(uuid,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_update_transfer(uuid,text,text) to authenticated;
revoke all on function public.workflow_update_transfer(uuid,text,text) from public, anon, authenticated;
grant execute on function public.workflow_update_transfer(uuid,text,text) to authenticated;

-- Supplementary RPCs override selected internal implementations; wrappers delegate by stable signature.
-- NINH XA SO workflow V1.1 - supplementary RPC implementation draft.
-- STATUS: REVIEW ONLY. Do not apply to the shared Supabase project.
-- Preconditions: base workflow tables + helpers from report-workflow-sql-rls-rpc-draft-v1.1.md.
-- Related-report creation is included below. The citizen's initial submit flow still uses its
-- legacy browser-generated code/secret until a separately approved compatibility migration.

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
          jsonb_build_object('from', v_task.status,
                             'to', p_status, 'note', nullif(btrim(p_note), '')));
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
          jsonb_build_object('due_at', p_due_at));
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
          jsonb_build_object('reason', btrim(p_reason)));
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

  -- The relation table is the canonical, dual-scope-protected record.
  -- Do not place the other report ID or relation-existence marker in either
  -- report's event stream: event visibility is scoped per report, not per relation.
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
grant execute on function ninh_xa_internal.lookup_report_public_updates(text,text) to authenticated;
revoke all on function public.lookup_report_public_updates(text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.lookup_report_public_updates(text,text) to anon;
grant execute on function public.lookup_report_public_updates(text,text) to anon, authenticated;
revoke all on function ninh_xa_internal.workflow_create_related_report(uuid,text,text,text,text) from public, anon, authenticated;
grant execute on function ninh_xa_internal.workflow_create_related_report(uuid,text,text,text,text) to authenticated;
revoke all on function public.workflow_create_related_report(uuid,text,text,text,text) from public, anon, authenticated;
grant execute on function public.workflow_create_related_report(uuid,text,text,text,text) to authenticated;

commit;
