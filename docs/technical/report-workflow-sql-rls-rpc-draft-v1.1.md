# NINH XÁ SỐ — SQL/RLS/RPC workflow V1.1
> **Trạng thái:** Bản triển khai kỹ thuật để review; CHƯA phải migration được phép chạy trên Supabase dùng thật.
> **Nhánh:** `dev/ninh-xa-so-next`
> **Phạm vi:** Bổ sung quy trình hồ sơ; giữ nguyên reports.status, mã hồ sơ, contact và lookup_secret_hash; chỉ thêm workflow_status và ánh xạ các trạng thái legacy có ý nghĩa rõ ràng; không tự gán vai trò.
> **Quyết định nghiệp vụ:** Giai đoạn hiện tại một tài khoản điều hành chính được mang đồng thời vai trò `operator` và `reviewer`; cùng tài khoản được thực hiện hai bước review và approve. Hai hành động vẫn lưu thành hai bản ghi/sự kiện riêng. Thiết kế có thể bật chính sách tách hai tài khoản ở giai đoạn sau.

## 1. Ranh giới an toàn

- Preview và Production đang dùng chung Supabase project `utmjwnkdtptqdnndqkpj`. Vì vậy không chạy DDL, migration, seed, grant hoặc test ghi dữ liệu trên project đó.
- Tài liệu này nằm trong `docs/technical/`, không nằm trong `supabase/migrations/`; commit tài liệu không kích hoạt database migration.
- Không có UUID tài khoản điều hành được cung cấp trong đặc tả. Bảng `user_roles` để trống sau migration. Việc gán `operator` + `reviewer` chỉ được thực hiện sau khi xác minh đúng UUID và có phê duyệt riêng.
- Không tự động chuyển `reports.status` cũ; không đổi `lookup_secret_hash`; không tự kết luận `resolved` hoặc `transferred` là `closed`.
- Candidate tổng hợp đã được áp dụng trong một transaction trên PostgreSQL 17 CI biệt lập; toàn bộ 38 tình huống acceptance, concurrency và backup/restore CI pass tại commit e9ac6bd48923473881c3f107d6f8093f4e1f58e4. Đây chưa phải Supabase project biệt lập hoàn chỉnh.
- Backup/restore đã được chứng minh trong PostgreSQL CI; vẫn phải chạy lại trên Supabase branch/project biệt lập, kiểm tra Security/Performance Advisors, peer-review và có phê duyệt riêng trước khi áp dụng.

## 2. Những điểm thiết kế đã sửa so với bản phác thảo đầu

1. Không đặt hàm `SECURITY DEFINER` trong schema `public`. Logic đặc quyền nằm trong `ninh_xa_internal` (schema phải không được expose qua Data API); RPC `public` chỉ là lớp `SECURITY INVOKER` chuyển tiếp. Hàm nội bộ cố định `search_path = ''`, xác thực `auth.uid()` và role. Hai hàm tra cứu công dân là ngoại lệ có kiểm soát: implementation nội bộ chỉ trả whitelist sau khi so khớp secret; wrapper public vẫn là `SECURITY INVOKER`.
2. Bật RLS không đồng nghĩa đã an toàn. Tất cả bảng workflow đều bật RLS; không cấp quyền ghi trực tiếp. Ghi dữ liệu chỉ qua RPC để kiểm tra vai trò + cập nhật trạng thái + ghi nhật ký trong cùng transaction.
3. Quyền xem được giới hạn theo vai trò và quan hệ hồ sơ. Operator xem toàn bộ; intake xem để tiếp nhận; processor chỉ xem hồ sơ được giao; transfer coordinator chỉ xem hồ sơ có nhiệm vụ theo dõi; reviewer xem hồ sơ có bước thẩm định.
4. Nhật ký không có RPC sửa/xóa. Event được tạo cùng transaction với hành động nghiệp vụ; nếu insert event lỗi thì toàn bộ transaction lỗi.
5. Chốt một tài khoản hiện tại: không có constraint cấm cùng user review và approve. Có cờ chính sách `require_distinct_closure_actors` để có thể bật sau này.
6. Workflow status tách khỏi `reports.status` cũ để tránh phá ứng dụng đang chạy. Việc đồng bộ giao diện và quy đổi trạng thái là một công việc tích hợp riêng, sau khi migration được duyệt.

## 3. SQL migration dự thảo — một migration additive

> Đoạn SQL dưới đây là bản dự thảo review. Không chạy trên project đang dùng chung. Trước khi biến thành migration chính thức phải kiểm tra lại từng policy với schema thực tế, chạy trên DB biệt lập và rà soát bằng Supabase advisors.

```sql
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

commit;
```

## 4. Những lỗi cần sửa trước khi gọi đây là migration có thể chạy

Bản SQL ở mục 3 là implementation draft và có các điểm phải xử lý/kiểm thử tiếp, không được bỏ qua:

- Mở lại cùng hồ sơ được ghi bằng `report_events`; không tạo self-relation. Quan hệ `reopened_from` chỉ dùng khi tạo hồ sơ mới liên kết hồ sơ cũ.
- `workflow_update_transfer` cho phép coordinator/operator ghi trạng thái nhưng cần bổ sung state transition graph chặt (ví dụ không chuyển ngược responded → sent) và phải cập nhật workflow status khi có phản hồi; không tự đóng.
- `workflow_review_outcome` đã kiểm tra outcome mới nhất và trạng thái `awaiting_review`; vẫn cần kiểm thử cạnh tranh hai review đồng thời.
- `workflow_approve_closure` đã kiểm tra trạng thái chờ đóng, closure hiện hữu và outcome mới nhất; cần kiểm thử kỹ hai yêu cầu phê duyệt đồng thời.
- `workflow_submit_outcome` khóa hồ sơ trước khi kiểm tra assignment và chỉ nhận kết quả ở các trạng thái được phép.
- Thêm RPC tạo task, hoàn thành task, thay deadline policy, tạo/công bố public update, liên kết hồ sơ mới; hiện chưa được bao phủ hết.
- Thêm RPC system_admin quản lý role/policy và kiểm tra không thể tự nâng quyền qua bảng trực tiếp.
- Thêm trigger hoặc RPC kiểm soát append-only đối với `report_events`, `report_reviews`, `report_closures`; quyền SELECT không đủ để chống người có DB owner sửa trực tiếp.
- Cần rà soát kỹ sự tương thích của quyền SELECT trên `reports` cũ: migration gốc đang cấp SELECT cho authenticated và restrictive policy admin-members. Không tự ý thay chính sách đó khi chưa có kế hoạch đồng bộ giao diện.
- Cần kiểm tra role/owner thực tế của các function, schema exposure, grants, extension `pgcrypto/gen_random_uuid`, PostgREST schema cache, và quyền EXECUTE mặc định của function mới.
- Thiết kế `report_relations` cần phân biệt “mở lại cùng hồ sơ” (event) với “tạo hồ sơ mới liên quan hồ sơ cũ” (relation giữa hai report khác nhau).

## 5. Gán vai trò cho tài khoản điều hành (chưa chạy)

Sau khi xác minh UUID tài khoản Supabase Auth chính xác và có lệnh riêng cho bước gán quyền, bootstrap cần gán đồng thời `operator` và `reviewer` cho đúng một tài khoản. Không dùng email suy đoán, không tự động gán mọi thành viên `admin_members`.

Mẫu lệnh chỉ để chuẩn bị; thay UUID sau khi đối chiếu với Auth và `admin_members`:

```sql
-- Chỉ chạy sau khi được duyệt và xác minh UUID; không chạy trong giai đoạn chuẩn bị này.
insert into public.user_roles(user_id, role_key, assigned_by)
select '<VERIFIED_OPERATOR_USER_UUID>'::uuid, role_key, '<VERIFIED_OPERATOR_USER_UUID>'::uuid
from (values ('operator'), ('reviewer')) as roles(role_key)
where exists (
  select 1 from public.admin_members m
  where m.user_id = '<VERIFIED_OPERATOR_USER_UUID>'::uuid
)
on conflict (user_id, role_key) do update set is_active = true;
```

Cần quyết định riêng ai được cấp/thu hồi vai trò sau giai đoạn một tài khoản. Không mở quyền INSERT/UPDATE trực tiếp vào `user_roles` cho client; quản trị vai trò phải qua quy trình quản trị đặc quyền có audit.

## 6. Kiểm thử bắt buộc trên DB biệt lập

### A. Migration / tương thích
- Chạy migration hai lần trong môi trường test (hoặc xác minh migration runner chỉ chạy một lần và rollback test riêng).
- Hồ sơ cũ giữ nguyên ID, mã, mô tả, địa điểm, contact, secret hash và `status`.
- `workflow_status` hồ sơ cũ vẫn NULL; không map `resolved`/ `transferred` thành `closed`.
- Insert hồ sơ mới được trigger gán `new`, nhưng insert cũ qua anon vẫn chỉ ghi các cột đã được grant.

### B. Xác thực và phân quyền
- anon không thể SELECT/INSERT/UPDATE workflow tables hoặc gọi RPC nội bộ.
- authenticated không có role bị từ chối mọi RPC nghiệp vụ.
- operator phân công được; intake/processor/reviewer không thể phân công.
- processor chỉ nộp kết quả cho hồ sơ đang được giao.
- coordinator chỉ cập nhật transfer được giao; operator được giám sát.
- reviewer review được; operator account được cấp đồng thời reviewer + operator có thể review và approve theo quyết định hiện tại.
- khi `require_distinct_closure_actors=true`, cùng một user bị từ chối approve sau review của chính mình.
- không thể cấp role bằng cách INSERT/UPDATE trực tiếp qua Data API.

### C. Transaction / audit / concurrency
- Mỗi RPC thành công tạo event cùng transaction.
- Ép lỗi event insert trong test làm rollback thay đổi hồ sơ và bảng nghiệp vụ.
- Hai operator đồng thời phân công một report không tạo hai primary assignment active.
- Hai request approve đồng thời chỉ một request thành công.
- Không thể approve nếu thiếu review approved, review thuộc outcome cũ, hoặc trạng thái không phải awaiting_closure.
- Không thể đóng hồ sơ hai lần; reopen giữ nguyên closure và event trước.
- Transfer overdue/response không tự động đóng hồ sơ.

### D. Riêng tư
- Công dân chỉ dùng RPC tra cứu hiện tại; không được đọc report_events, outcomes, reviews, closures, assignments hoặc transfer records.
- Không có nội dung ghi chú nội bộ nào được trả qua lookup công khai.
- Chỉ report_public_updates đã publish mới được trả ra API công dân (cần RPC/view public riêng, chưa được tạo trong draft này).
- Không log lookup secret, token, password, ảnh riêng tư hoặc dữ liệu không cần thiết.

### E. Khôi phục và vận hành
- Thử restore backup vào DB test trước migration và sau migration.
- Chạy Supabase security/performance advisors; khắc phục tất cả lỗi nghiêm trọng/cao.
- Đo truy vấn dashboard với dữ liệu mô phỏng tăng dần.
- Lập quy trình rollback: DDL additive không đồng nghĩa rollback tự động an toàn; rollback chỉ sau khi ngừng ghi workflow và có bản backup xác nhận.

## 7. Tài liệu bổ sung và phạm vi còn lại

Đặc tả RPC bổ sung, quy tắc nhật ký, yêu cầu bảo mật và ma trận nghiệm thu chi tiết được ghi tại `docs/technical/report-workflow-rpc-completion-and-acceptance-v1.1.md`. Tài liệu bổ sung là hợp đồng thiết kế, không phải SQL đã implement.

## 8. Trạng thái thực hiện

- [x] Đã xác minh migration nguồn hiện tại trong repo Preview.
- [x] Đã đối chiếu tài liệu Supabase về RLS, quyền và function security.
- [x] Đã phác thảo cấu trúc, quyền đọc theo phạm vi và RPC giao dịch.
- [x] Đã sửa các lỗi logic hiển nhiên phát hiện trong lần rà soát đầu (reopen self-link, thiếu execute grant cho helper RLS, thiếu kiểm tra trạng thái/outcome mới nhất ở review/approve, quyền operator cập nhật transfer).
- [x] Đã lập đặc tả nghiệp vụ/RPC cho task, public update, quản lý role/policy, liên kết hồ sơ mới và bộ test chấp nhận trong tài liệu bổ sung.
- [x] SQL bổ sung đã có role management sau bootstrap, task, deadline policy, public updates, public lookup whitelist, related report và operator-only legacy classification.
- [x] Candidate tổng hợp `docs/technical/report-workflow-v1.1-migration-candidate.sql` gồm một transaction, CI apply thành công trên PostgreSQL 17.
- [x] Ánh xạ legacy: received→new, verifying→checking, processing→in_progress; resolved/transferred giữ NULL, có RPC phân loại thủ công với reason và audit; các thao tác workflow fail-closed khi status còn NULL.
- [x] RPC `workflow_create_related_report` sinh report_code/secret server-side; secret trả một lần, chỉ lưu SHA-256, không sao chép contact/secret hồ sơ nguồn.
- [x] Toàn bộ ma trận 38 tình huống, concurrency tests và backup/restore CI pass tại commit `e9ac6bd48923473881c3f107d6f8093f4e1f58e4`.
- [ ] Chưa hoàn tất chạy Supabase Security/Performance Advisors trên Supabase local stack biệt lập; workflow CI mới đang được xác minh.
- [ ] Chưa peer-review độc lập toàn bộ SECURITY DEFINER/RLS/grants.
- [ ] Chưa tạo migration trong `supabase/migrations` bằng Supabase CLI; candidate hiện vẫn ở docs.
- [ ] Chưa gán vai trò cho tài khoản điều hành; UUID chưa được xác minh và phê duyệt riêng.
- [ ] Chưa kết nối RPC với giao diện.
- [ ] Chưa chạy bất kỳ SQL ghi nào lên Supabase project dùng chung.
- [ ] Chưa triển khai Production.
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

commit;
```

## 4. Những lỗi cần sửa trước khi gọi đây là migration có thể chạy

Bản SQL ở mục 3 là implementation draft và có các điểm phải xử lý/kiểm thử tiếp, không được bỏ qua:

- Mở lại cùng hồ sơ được ghi bằng `report_events`; không tạo self-relation. Quan hệ `reopened_from` chỉ dùng khi tạo hồ sơ mới liên kết hồ sơ cũ.
- `workflow_update_transfer` cho phép coordinator/operator ghi trạng thái nhưng cần bổ sung state transition graph chặt (ví dụ không chuyển ngược responded → sent) và phải cập nhật workflow status khi có phản hồi; không tự đóng.
- `workflow_review_outcome` đã kiểm tra outcome mới nhất và trạng thái `awaiting_review`; vẫn cần kiểm thử cạnh tranh hai review đồng thời.
- `workflow_approve_closure` đã kiểm tra trạng thái chờ đóng, closure hiện hữu và outcome mới nhất; cần kiểm thử kỹ hai yêu cầu phê duyệt đồng thời.
- `workflow_submit_outcome` khóa hồ sơ trước khi kiểm tra assignment và chỉ nhận kết quả ở các trạng thái được phép.
- Thêm RPC tạo task, hoàn thành task, thay deadline policy, tạo/công bố public update, liên kết hồ sơ mới; hiện chưa được bao phủ hết.
- Thêm RPC system_admin quản lý role/policy và kiểm tra không thể tự nâng quyền qua bảng trực tiếp.
- Thêm trigger hoặc RPC kiểm soát append-only đối với `report_events`, `report_reviews`, `report_closures`; quyền SELECT không đủ để chống người có DB owner sửa trực tiếp.
- Cần rà soát kỹ sự tương thích của quyền SELECT trên `reports` cũ: migration gốc đang cấp SELECT cho authenticated và restrictive policy admin-members. Không tự ý thay chính sách đó khi chưa có kế hoạch đồng bộ giao diện.
- Cần kiểm tra role/owner thực tế của các function, schema exposure, grants, extension `pgcrypto/gen_random_uuid`, PostgREST schema cache, và quyền EXECUTE mặc định của function mới.
- Thiết kế `report_relations` cần phân biệt “mở lại cùng hồ sơ” (event) với “tạo hồ sơ mới liên quan hồ sơ cũ” (relation giữa hai report khác nhau).

## 5. Gán vai trò cho tài khoản điều hành (chưa chạy)

Sau khi xác minh UUID tài khoản Supabase Auth chính xác và có lệnh riêng cho bước gán quyền, bootstrap cần gán đồng thời `operator` và `reviewer` cho đúng một tài khoản. Không dùng email suy đoán, không tự động gán mọi thành viên `admin_members`.

Mẫu lệnh chỉ để chuẩn bị; thay UUID sau khi đối chiếu với Auth và `admin_members`:

```sql
-- Chỉ chạy sau khi được duyệt và xác minh UUID; không chạy trong giai đoạn chuẩn bị này.
insert into public.user_roles(user_id, role_key, assigned_by)
select '<VERIFIED_OPERATOR_USER_UUID>'::uuid, role_key, '<VERIFIED_OPERATOR_USER_UUID>'::uuid
from (values ('operator'), ('reviewer')) as roles(role_key)
where exists (
  select 1 from public.admin_members m
  where m.user_id = '<VERIFIED_OPERATOR_USER_UUID>'::uuid
)
on conflict (user_id, role_key) do update set is_active = true;
```

Cần quyết định riêng ai được cấp/thu hồi vai trò sau giai đoạn một tài khoản. Không mở quyền INSERT/UPDATE trực tiếp vào `user_roles` cho client; quản trị vai trò phải qua quy trình quản trị đặc quyền có audit.

## 6. Kiểm thử bắt buộc trên DB biệt lập

### A. Migration / tương thích
- Chạy migration hai lần trong môi trường test (hoặc xác minh migration runner chỉ chạy một lần và rollback test riêng).
- Hồ sơ cũ giữ nguyên ID, mã, mô tả, địa điểm, contact, secret hash và `status`.
- `workflow_status` hồ sơ cũ vẫn NULL; không map `resolved`/ `transferred` thành `closed`.
- Insert hồ sơ mới được trigger gán `new`, nhưng insert cũ qua anon vẫn chỉ ghi các cột đã được grant.

### B. Xác thực và phân quyền
- anon không thể SELECT/INSERT/UPDATE workflow tables hoặc gọi RPC nội bộ.
- authenticated không có role bị từ chối mọi RPC nghiệp vụ.
- operator phân công được; intake/processor/reviewer không thể phân công.
- processor chỉ nộp kết quả cho hồ sơ đang được giao.
- coordinator chỉ cập nhật transfer được giao; operator được giám sát.
- reviewer review được; operator account được cấp đồng thời reviewer + operator có thể review và approve theo quyết định hiện tại.
- khi `require_distinct_closure_actors=true`, cùng một user bị từ chối approve sau review của chính mình.
- không thể cấp role bằng cách INSERT/UPDATE trực tiếp qua Data API.

### C. Transaction / audit / concurrency
- Mỗi RPC thành công tạo event cùng transaction.
- Ép lỗi event insert trong test làm rollback thay đổi hồ sơ và bảng nghiệp vụ.
- Hai operator đồng thời phân công một report không tạo hai primary assignment active.
- Hai request approve đồng thời chỉ một request thành công.
- Không thể approve nếu thiếu review approved, review thuộc outcome cũ, hoặc trạng thái không phải awaiting_closure.
- Không thể đóng hồ sơ hai lần; reopen giữ nguyên closure và event trước.
- Transfer overdue/response không tự động đóng hồ sơ.

### D. Riêng tư
- Công dân chỉ dùng RPC tra cứu hiện tại; không được đọc report_events, outcomes, reviews, closures, assignments hoặc transfer records.
- Không có nội dung ghi chú nội bộ nào được trả qua lookup công khai.
- Chỉ report_public_updates đã publish mới được trả ra API công dân (cần RPC/view public riêng, chưa được tạo trong draft này).
- Không log lookup secret, token, password, ảnh riêng tư hoặc dữ liệu không cần thiết.

### E. Khôi phục và vận hành
- Thử restore backup vào DB test trước migration và sau migration.
- Chạy Supabase security/performance advisors; khắc phục tất cả lỗi nghiêm trọng/cao.
- Đo truy vấn dashboard với dữ liệu mô phỏng tăng dần.
- Lập quy trình rollback: DDL additive không đồng nghĩa rollback tự động an toàn; rollback chỉ sau khi ngừng ghi workflow và có bản backup xác nhận.

## 7. Tài liệu bổ sung và phạm vi còn lại

Đặc tả RPC bổ sung, quy tắc nhật ký, yêu cầu bảo mật và ma trận nghiệm thu chi tiết được ghi tại `docs/technical/report-workflow-rpc-completion-and-acceptance-v1.1.md`. Tài liệu bổ sung là hợp đồng thiết kế, không phải SQL đã implement.

## 8. Trạng thái thực hiện

- [x] Đã xác minh migration nguồn hiện tại trong repo Preview.
- [x] Đã đối chiếu tài liệu Supabase về RLS, quyền và function security.
- [x] Đã phác thảo cấu trúc, quyền đọc theo phạm vi và RPC giao dịch.
- [x] Đã sửa các lỗi logic hiển nhiên phát hiện trong lần rà soát đầu (reopen self-link, thiếu execute grant cho helper RLS, thiếu kiểm tra trạng thái/outcome mới nhất ở review/approve, quyền operator cập nhật transfer).
- [x] Đã lập đặc tả nghiệp vụ/RPC cho task, public update, quản lý role/policy, liên kết hồ sơ mới và bộ test chấp nhận trong tài liệu bổ sung.
- [x] SQL bổ sung đã có role management sau bootstrap, task, deadline policy, public updates, public lookup whitelist, related report và operator-only legacy classification.
- [x] Candidate tổng hợp `docs/technical/report-workflow-v1.1-migration-candidate.sql` gồm một transaction, CI apply thành công trên PostgreSQL 17.
- [x] Ánh xạ legacy: received→new, verifying→checking, processing→in_progress; resolved/transferred giữ NULL, có RPC phân loại thủ công với reason và audit; các thao tác workflow fail-closed khi status còn NULL.
- [x] RPC `workflow_create_related_report` sinh report_code/secret server-side; secret trả một lần, chỉ lưu SHA-256, không sao chép contact/secret hồ sơ nguồn.
- [x] Toàn bộ ma trận 38 tình huống, concurrency tests và backup/restore CI pass tại commit `e9ac6bd48923473881c3f107d6f8093f4e1f58e4`.
- [ ] Chưa hoàn tất chạy Supabase Security/Performance Advisors trên Supabase local stack biệt lập; workflow CI mới đang được xác minh.
- [ ] Chưa peer-review độc lập toàn bộ SECURITY DEFINER/RLS/grants.
- [ ] Chưa tạo migration trong `supabase/migrations` bằng Supabase CLI; candidate hiện vẫn ở docs.
- [ ] Chưa gán vai trò cho tài khoản điều hành; UUID chưa được xác minh và phê duyệt riêng.
- [ ] Chưa kết nối RPC với giao diện.
- [ ] Chưa chạy bất kỳ SQL ghi nào lên Supabase project dùng chung.
- [ ] Chưa triển khai Production.
