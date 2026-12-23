-- NINH XA SO: internal case-management workflow (branch-only migration).
-- Do not apply to the connected production Supabase project during preview development.
-- Existing citizen intake remains on public.reports; this adds controlled internal workflow data.

alter table public.reports
  drop constraint if exists reports_status_check;
alter table public.reports
  add constraint reports_status_check check (status in (
    'received','verifying','assigned','processing','transferred',
    'awaiting_authority','result_received','review_pending',
    'completed','paused','out_of_scope','insufficient_info','resolved'
  ));

create table if not exists public.report_staff (
  id uuid primary key default gen_random_uuid(),
  display_name text not null check (char_length(btrim(display_name)) between 2 and 100),
  role_key text not null check (role_key in ('intake','leader','assignee','coordinator','reviewer')),
  user_id uuid null unique references auth.users(id) on delete set null,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid null references auth.users(id)
);

create table if not exists public.report_assignments (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  staff_id uuid not null references public.report_staff(id) on delete restrict,
  assigned_by uuid not null references auth.users(id),
  assigned_at timestamptz not null default now(),
  due_at timestamptz null,
  note text not null default '',
  is_current boolean not null default true,
  closed_at timestamptz null,
  check ((is_current and closed_at is null) or (not is_current and closed_at is not null))
);
create unique index if not exists report_assignments_one_current
  on public.report_assignments(report_id) where is_current;
create index if not exists report_assignments_staff_due
  on public.report_assignments(staff_id, due_at) where is_current;

create table if not exists public.report_events (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  event_type text not null check (event_type in (
    'received','classified','assigned','reassigned','status_changed','note_added',
    'transferred','authority_response','evidence_added','reviewed','reopened'
  )),
  from_status text null,
  to_status text null,
  title text not null check (char_length(btrim(title)) between 2 and 180),
  detail text not null default '',
  visibility text not null default 'internal' check (visibility in ('internal','citizen')),
  actor_id uuid null references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists report_events_report_time
  on public.report_events(report_id, created_at desc);

create table if not exists public.report_transfers (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  agency_name text not null check (char_length(btrim(agency_name)) between 2 and 180),
  sent_at timestamptz not null default now(),
  reference_number text null check (reference_number is null or char_length(reference_number) <= 120),
  response_due_at timestamptz null,
  responded_at timestamptz null,
  response_summary text null check (response_summary is null or char_length(response_summary) <= 5000),
  transfer_status text not null default 'sent' check (transfer_status in ('sent','acknowledged','responded','cancelled')),
  created_by uuid null references auth.users(id),
  check (responded_at is null or responded_at >= sent_at)
);
create index if not exists report_transfers_report_time
  on public.report_transfers(report_id, sent_at desc);

create table if not exists public.report_reviews (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete restrict,
  reviewer_id uuid not null references auth.users(id),
  outcome text not null check (outcome in ('approve_close','request_more','reject_close','reopen')),
  note text not null check (char_length(btrim(note)) between 3 and 3000),
  reviewed_at timestamptz not null default now()
);
create index if not exists report_reviews_report_time
  on public.report_reviews(report_id, reviewed_at desc);

alter table public.report_staff enable row level security;
alter table public.report_assignments enable row level security;
alter table public.report_events enable row level security;
alter table public.report_transfers enable row level security;
alter table public.report_reviews enable row level security;

revoke all on public.report_staff, public.report_assignments, public.report_events,
  public.report_transfers, public.report_reviews from public, anon, authenticated;
grant select, insert, update on public.report_staff to authenticated;
grant select, insert, update on public.report_assignments to authenticated;
grant select, insert on public.report_events to authenticated;
grant select, insert, update on public.report_transfers to authenticated;
grant select, insert on public.report_reviews to authenticated;

create policy report_staff_admin_all on public.report_staff
  for all to authenticated
  using (ninh_xa_internal.current_user_is_admin())
  with check (ninh_xa_internal.current_user_is_admin());
create policy report_assignments_admin_all on public.report_assignments
  for all to authenticated
  using (ninh_xa_internal.current_user_is_admin())
  with check (ninh_xa_internal.current_user_is_admin());
create policy report_events_admin_read on public.report_events
  for select to authenticated using (ninh_xa_internal.current_user_is_admin());
create policy report_events_admin_insert on public.report_events
  for insert to authenticated with check (
    ninh_xa_internal.current_user_is_admin()
    and (actor_id is null or actor_id = (select auth.uid()))
  );
create policy report_transfers_admin_all on public.report_transfers
  for all to authenticated
  using (ninh_xa_internal.current_user_is_admin())
  with check (
    ninh_xa_internal.current_user_is_admin()
    and (created_by is null or created_by = (select auth.uid()))
  );
create policy report_reviews_admin_read on public.report_reviews
  for select to authenticated using (ninh_xa_internal.current_user_is_admin());
create policy report_reviews_admin_insert on public.report_reviews
  for insert to authenticated with check (
    ninh_xa_internal.current_user_is_admin()
    and reviewer_id = (select auth.uid())
  );

-- Events are append-only: authenticated clients cannot update or delete them.
revoke update, delete on public.report_events, public.report_reviews from authenticated;
revoke delete on public.report_assignments, public.report_transfers, public.report_staff from authenticated;

create or replace function public.transition_report_case(
  p_report_id uuid,
  p_new_status text,
  p_title text,
  p_detail text default ''
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  old_status text;
begin
  if not ninh_xa_internal.current_user_is_admin() then
    raise exception 'not_authorized';
  end if;
  if p_new_status not in (
    'received','verifying','assigned','processing','transferred',
    'awaiting_authority','result_received','review_pending',
    'completed','paused','out_of_scope','insufficient_info','resolved'
  ) then
    raise exception 'invalid_status';
  end if;
  if char_length(btrim(coalesce(p_title,''))) < 2 then
    raise exception 'event_title_required';
  end if;

  select status into old_status from public.reports
  where id = p_report_id for update;
  if old_status is null then raise exception 'report_not_found'; end if;
  if old_status = p_new_status then
    raise exception 'status_unchanged';
  end if;
  if p_new_status in ('completed','resolved') and old_status not in ('review_pending','result_received') then
    raise exception 'review_required_before_close';
  end if;

  update public.reports set status = p_new_status where id = p_report_id;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,visibility,actor_id)
  values (
    p_report_id,
    case when p_new_status = 'transferred' then 'transferred'
         when p_new_status = 'completed' then 'reviewed'
         else 'status_changed' end,
    old_status,p_new_status,btrim(p_title),coalesce(p_detail,''),'internal',(select auth.uid())
  );
end;
$$;
revoke all on function public.transition_report_case(uuid,text,text,text) from public, anon, authenticated;
grant execute on function public.transition_report_case(uuid,text,text,text) to authenticated;

-- A new case gets an immutable intake event, including legacy records on first migration.
insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,visibility,actor_id,created_at)
select r.id,'received',null,r.status,'Tiếp nhận phản ánh','Tự động ghi nhận hồ sơ đã tồn tại khi khởi tạo phân hệ quản lý.','internal',null,r.created_at
from public.reports r
where not exists (select 1 from public.report_events e where e.report_id=r.id);


-- Atomic leader review: review record, status transition and audit event commit together.
create or replace function public.review_report_case(
  p_report_id uuid,
  p_outcome text,
  p_note text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  old_status text;
  next_status text;
begin
  if not ninh_xa_internal.current_user_is_admin() then
    raise exception 'not_authorized';
  end if;
  if p_outcome not in ('approve_close','request_more','reject_close','reopen') then
    raise exception 'invalid_review_outcome';
  end if;
  if char_length(btrim(coalesce(p_note,''))) < 3 then
    raise exception 'review_note_required';
  end if;
  select status into old_status from public.reports
    where id=p_report_id for update;
  if old_status is null then raise exception 'report_not_found'; end if;
  if p_outcome='approve_close' and old_status not in ('review_pending','result_received') then
    raise exception 'review_required_before_close';
  end if;
  next_status := case when p_outcome='approve_close' then 'completed' else 'processing' end;
  insert into public.report_reviews(report_id,reviewer_id,outcome,note)
    values(p_report_id,(select auth.uid()),p_outcome,btrim(p_note));
  update public.reports set status=next_status where id=p_report_id;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,visibility,actor_id)
    values(
      p_report_id,
      case when p_outcome='reopen' then 'reopened' else 'reviewed' end,
      old_status,next_status,
      case p_outcome
        when 'approve_close' then 'Lãnh đạo duyệt hoàn tất theo dõi'
        when 'request_more' then 'Yêu cầu bổ sung thông tin'
        when 'reject_close' then 'Chưa chấp thuận đóng hồ sơ'
        else 'Mở lại hồ sơ'
      end,
      btrim(p_note),'internal',(select auth.uid())
    );
end;
$$;
revoke all on function public.review_report_case(uuid,text,text) from public, anon, authenticated;
grant execute on function public.review_report_case(uuid,text,text) to authenticated;


create or replace function public.assign_report_case(
  p_report_id uuid,p_staff_id uuid,p_due_at timestamptz default null,p_note text default ''
)
returns void language plpgsql security definer set search_path = ''
as $$
declare old_status text;
begin
  if not ninh_xa_internal.current_user_is_admin() then raise exception 'not_authorized'; end if;
  if not exists(select 1 from public.report_staff where id=p_staff_id and is_active) then raise exception 'staff_not_active'; end if;
  select status into old_status from public.reports where id=p_report_id for update;
  if old_status is null then raise exception 'report_not_found'; end if;
  update public.report_assignments set is_current=false,closed_at=now()
    where report_id=p_report_id and is_current=true;
  insert into public.report_assignments(report_id,staff_id,assigned_by,due_at,note,is_current)
    values(p_report_id,p_staff_id,(select auth.uid()),p_due_at,coalesce(p_note,''),true);
  if old_status in ('received','verifying') then
    update public.reports set status='assigned' where id=p_report_id;
  end if;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,actor_id)
    values(p_report_id,'assigned',old_status,
      case when old_status in ('received','verifying') then 'assigned' else old_status end,
      'Phân công người phụ trách',coalesce(p_note,''),(select auth.uid()));
end;
$$;
revoke all on function public.assign_report_case(uuid,uuid,timestamptz,text) from public,anon,authenticated;
grant execute on function public.assign_report_case(uuid,uuid,timestamptz,text) to authenticated;

create or replace function public.record_report_transfer(
  p_report_id uuid,p_agency_name text,p_reference_number text default null,p_response_due_at timestamptz default null
)
returns void language plpgsql security definer set search_path = ''
as $$
declare old_status text;
begin
  if not ninh_xa_internal.current_user_is_admin() then raise exception 'not_authorized'; end if;
  if char_length(btrim(coalesce(p_agency_name,''))) not between 2 and 180 then raise exception 'agency_required'; end if;
  select status into old_status from public.reports where id=p_report_id for update;
  if old_status is null then raise exception 'report_not_found'; end if;
  insert into public.report_transfers(report_id,agency_name,reference_number,response_due_at,created_by)
    values(p_report_id,btrim(p_agency_name),nullif(btrim(coalesce(p_reference_number,'')),''),p_response_due_at,(select auth.uid()));
  update public.reports set status='transferred' where id=p_report_id;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,actor_id)
    values(p_report_id,'transferred',old_status,'transferred','Chuyển cơ quan có thẩm quyền',
      'Đơn vị tiếp nhận: '||btrim(p_agency_name)||case when coalesce(btrim(p_reference_number),'')<>'' then '. Số/ký hiệu: '||btrim(p_reference_number) else '' end,
      (select auth.uid()));
end;
$$;
revoke all on function public.record_report_transfer(uuid,text,text,timestamptz) from public,anon,authenticated;
grant execute on function public.record_report_transfer(uuid,text,text,timestamptz) to authenticated;

create or replace function public.record_authority_response(p_transfer_id uuid,p_response_summary text)
returns void language plpgsql security definer set search_path = ''
as $$
declare rid uuid; old_status text;
begin
  if not ninh_xa_internal.current_user_is_admin() then raise exception 'not_authorized'; end if;
  if char_length(btrim(coalesce(p_response_summary,'')))<3 then raise exception 'response_summary_required'; end if;
  select report_id into rid from public.report_transfers where id=p_transfer_id for update;
  if rid is null then raise exception 'transfer_not_found'; end if;
  select status into old_status from public.reports where id=rid for update;
  update public.report_transfers set responded_at=now(),response_summary=btrim(p_response_summary),transfer_status='responded'
    where id=p_transfer_id;
  update public.reports set status='result_received' where id=rid;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,actor_id)
    values(rid,'authority_response',old_status,'result_received','Đã nhận phản hồi từ cơ quan',
      btrim(p_response_summary),(select auth.uid()));
end;
$$;
revoke all on function public.record_authority_response(uuid,text) from public,anon,authenticated;
grant execute on function public.record_authority_response(uuid,text) to authenticated;
