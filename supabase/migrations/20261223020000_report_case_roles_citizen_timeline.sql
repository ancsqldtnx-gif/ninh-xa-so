-- Role-based access, citizen-safe progress timeline and due-date alert support.
-- Staging-only migration. Never apply to the production Supabase project during preview work.

create or replace function ninh_xa_internal.current_report_role()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select s.role_key
  from public.report_staff s
  where s.user_id = (select auth.uid())
    and s.is_active
  limit 1;
$$;
revoke all on function ninh_xa_internal.current_report_role() from public, anon, authenticated;
grant execute on function ninh_xa_internal.current_report_role() to authenticated;

create or replace function ninh_xa_internal.can_access_report(p_report_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    ninh_xa_internal.current_user_is_admin()
    or exists (
      select 1
      from public.report_staff s
      where s.user_id = (select auth.uid())
        and s.is_active
        and (
          s.role_key in ('leader','intake','coordinator','reviewer')
          or (
            s.role_key = 'assignee'
            and exists (
              select 1 from public.report_assignments a
              where a.report_id = p_report_id
                and a.staff_id = s.id
                and a.is_current
            )
          )
        )
    );
$$;
revoke all on function ninh_xa_internal.can_access_report(uuid) from public, anon, authenticated;
grant execute on function ninh_xa_internal.can_access_report(uuid) to authenticated;

create or replace function ninh_xa_internal.can_manage_report(p_action text, p_report_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    ninh_xa_internal.current_user_is_admin()
    or exists (
      select 1
      from public.report_staff s
      where s.user_id = (select auth.uid())
        and s.is_active
        and case p_action
          when 'assign' then s.role_key = 'leader'
          when 'review' then s.role_key in ('leader','reviewer')
          when 'transfer' then s.role_key in ('leader','coordinator')
          when 'respond' then s.role_key in ('leader','coordinator')
          when 'staff' then s.role_key = 'leader'
          when 'read_all' then s.role_key in ('leader','intake','coordinator','reviewer')
          when 'publish' then s.role_key in ('leader','intake','coordinator','reviewer')
          when 'update' then
            s.role_key in ('leader','intake','coordinator')
            or (s.role_key='assignee' and exists (
              select 1 from public.report_assignments a
              where a.report_id=p_report_id and a.staff_id=s.id and a.is_current
            ))
          when 'note' then
            s.role_key in ('leader','intake','coordinator','reviewer')
            or (s.role_key='assignee' and exists (
              select 1 from public.report_assignments a
              where a.report_id=p_report_id and a.staff_id=s.id and a.is_current
            ))
          else false
        end
    );
$$;
revoke all on function ninh_xa_internal.can_manage_report(text,uuid) from public, anon, authenticated;
grant execute on function ninh_xa_internal.can_manage_report(text,uuid) to authenticated;

-- The old admin-only restrictive fence is widened only to explicitly linked,
-- active case staff. Citizen/anonymous clients still cannot read raw reports.
drop policy if exists "restrict report reads to admins" on public.reports;
create policy "restrict report reads to authorized case staff"
on public.reports as restrictive for select
to authenticated
using (ninh_xa_internal.can_access_report(id));

drop policy if exists "restrict report updates to admins" on public.reports;
create policy "restrict report updates to authorized case staff"
on public.reports as restrictive for update
to authenticated
using (ninh_xa_internal.can_manage_report('update',id))
with check (ninh_xa_internal.can_manage_report('update',id));

create policy reports_case_staff_read on public.reports
for select to authenticated
using (ninh_xa_internal.can_access_report(id));

create policy reports_case_staff_update on public.reports
for update to authenticated
using (ninh_xa_internal.can_manage_report('update',id))
with check (ninh_xa_internal.can_manage_report('update',id));

-- Replace broad admin-only table policies with least-privilege staff policies.
drop policy if exists report_staff_admin_all on public.report_staff;
drop policy if exists report_assignments_admin_all on public.report_assignments;
drop policy if exists report_events_admin_read on public.report_events;
drop policy if exists report_events_admin_insert on public.report_events;
drop policy if exists report_transfers_admin_all on public.report_transfers;
drop policy if exists report_reviews_admin_read on public.report_reviews;
drop policy if exists report_reviews_admin_insert on public.report_reviews;

create policy report_staff_read_self_or_leads on public.report_staff
for select to authenticated
using (
  ninh_xa_internal.current_user_is_admin()
  or ninh_xa_internal.can_manage_report('staff',null)
  or user_id = (select auth.uid())
);
create policy report_staff_manage_leads on public.report_staff
for insert to authenticated
with check (ninh_xa_internal.can_manage_report('staff',null));
create policy report_staff_update_leads on public.report_staff
for update to authenticated
using (ninh_xa_internal.can_manage_report('staff',null))
with check (ninh_xa_internal.can_manage_report('staff',null));

create policy report_assignments_read_case_staff on public.report_assignments
for select to authenticated
using (ninh_xa_internal.can_access_report(report_id));
create policy report_assignments_manage_leads on public.report_assignments
for all to authenticated
using (ninh_xa_internal.can_manage_report('assign',report_id))
with check (ninh_xa_internal.can_manage_report('assign',report_id));

create policy report_events_read_case_staff on public.report_events
for select to authenticated
using (ninh_xa_internal.can_access_report(report_id));
create policy report_events_insert_case_staff on public.report_events
for insert to authenticated
with check (
  ninh_xa_internal.can_manage_report('note',report_id)
  and (visibility='internal' or ninh_xa_internal.can_manage_report('publish',report_id))
  and (actor_id is null or actor_id = (select auth.uid()))
);

create policy report_transfers_read_case_staff on public.report_transfers
for select to authenticated
using (ninh_xa_internal.can_access_report(report_id));
create policy report_transfers_manage_coordinators on public.report_transfers
for all to authenticated
using (ninh_xa_internal.can_manage_report('transfer',report_id))
with check (
  ninh_xa_internal.can_manage_report('transfer',report_id)
  and (created_by is null or created_by = (select auth.uid()))
);

create policy report_reviews_read_case_staff on public.report_reviews
for select to authenticated
using (ninh_xa_internal.can_access_report(report_id));
create policy report_reviews_insert_reviewers on public.report_reviews
for insert to authenticated
with check (
  ninh_xa_internal.can_manage_report('review',report_id)
  and reviewer_id = (select auth.uid())
);

-- Revoke direct status updates: state transitions must use audited RPCs.
revoke update(status) on public.reports from authenticated;

-- Tighten the workflow RPCs so each role can only perform its assigned duties.
create or replace function public.transition_report_case(
  p_report_id uuid,p_new_status text,p_title text,p_detail text default ''
)
returns void language plpgsql security definer set search_path = ''
as $$
declare old_status text;
begin
  if not ninh_xa_internal.can_manage_report('update',p_report_id) then raise exception 'not_authorized'; end if;
  if p_new_status not in ('received','verifying','assigned','processing','transferred','awaiting_authority','result_received','review_pending','paused','out_of_scope','insufficient_info') then raise exception 'invalid_status'; end if;
  if char_length(btrim(coalesce(p_title,'')))<2 then raise exception 'event_title_required'; end if;
  select status into old_status from public.reports where id=p_report_id for update;
  if old_status is null then raise exception 'report_not_found'; end if;
  if old_status=p_new_status then raise exception 'status_unchanged'; end if;
  if old_status in ('completed','resolved') then raise exception 'case_closed'; end if;
  if p_new_status in ('transferred','awaiting_authority','result_received','completed','resolved') then raise exception 'use_dedicated_workflow_action'; end if;
  if not (
    (old_status='received' and p_new_status in ('verifying','assigned','paused','out_of_scope','insufficient_info')) or
    (old_status='verifying' and p_new_status in ('assigned','processing','paused','out_of_scope','insufficient_info')) or
    (old_status='assigned' and p_new_status in ('verifying','processing','paused','out_of_scope','insufficient_info')) or
    (old_status='processing' and p_new_status in ('verifying','review_pending','paused','out_of_scope','insufficient_info')) or
    (old_status='paused' and p_new_status in ('verifying','assigned','processing')) or
    (old_status in ('out_of_scope','insufficient_info') and p_new_status='verifying') or
    (old_status in ('transferred','awaiting_authority') and p_new_status='paused')
  ) then raise exception 'invalid_status_transition'; end if;
  update public.reports set status=p_new_status where id=p_report_id;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,visibility,actor_id)
  values(p_report_id,'status_changed',old_status,p_new_status,btrim(p_title),coalesce(p_detail,''),'internal',(select auth.uid()));
end;
$$;
revoke all on function public.transition_report_case(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.transition_report_case(uuid,text,text,text) to authenticated;

create or replace function public.review_report_case(p_report_id uuid,p_outcome text,p_note text)
returns void language plpgsql security definer set search_path = ''
as $$
declare old_status text; next_status text;
begin
  if not ninh_xa_internal.can_manage_report('review',p_report_id) then raise exception 'not_authorized'; end if;
  if p_outcome not in ('approve_close','request_more','reject_close','reopen') then raise exception 'invalid_review_outcome'; end if;
  if char_length(btrim(coalesce(p_note,'')))<3 then raise exception 'review_note_required'; end if;
  select status into old_status from public.reports where id=p_report_id for update;
  if old_status is null then raise exception 'report_not_found'; end if;
  if p_outcome in ('approve_close','request_more','reject_close') and old_status not in ('review_pending','result_received') then raise exception 'review_required_before_close'; end if;
  if p_outcome='reopen' and old_status not in ('completed','resolved') then raise exception 'case_not_closed'; end if;
  next_status := case when p_outcome='approve_close' then 'completed' else 'processing' end;
  insert into public.report_reviews(report_id,reviewer_id,outcome,note)
    values(p_report_id,(select auth.uid()),p_outcome,btrim(p_note));
  update public.reports set status=next_status where id=p_report_id;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,visibility,actor_id)
    values(p_report_id,case when p_outcome='reopen' then 'reopened' else 'reviewed' end,old_status,next_status,
      case p_outcome when 'approve_close' then 'Lãnh đạo duyệt hoàn tất theo dõi' when 'request_more' then 'Yêu cầu bổ sung thông tin' when 'reject_close' then 'Chưa chấp thuận đóng hồ sơ' else 'Mở lại hồ sơ' end,
      btrim(p_note),'internal',(select auth.uid()));
  if p_outcome='approve_close' then
    insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,visibility,actor_id)
      values(p_report_id,'reviewed',old_status,'completed','Hồ sơ đã hoàn tất theo dõi','Lãnh đạo đã duyệt kết quả.','citizen',(select auth.uid()));
  end if;
end;
$$;
revoke all on function public.review_report_case(uuid,text,text) from public,anon,authenticated;
grant execute on function public.review_report_case(uuid,text,text) to authenticated;

create or replace function public.assign_report_case(p_report_id uuid,p_staff_id uuid,p_due_at timestamptz default null,p_note text default '')
returns void language plpgsql security definer set search_path = ''
as $$
declare old_status text;
begin
  if not ninh_xa_internal.can_manage_report('assign',p_report_id) then raise exception 'not_authorized'; end if;
  if not exists(select 1 from public.report_staff where id=p_staff_id and is_active) then raise exception 'staff_not_active'; end if;
  select status into old_status from public.reports where id=p_report_id for update;
  if old_status is null then raise exception 'report_not_found'; end if;
  if old_status in ('completed','resolved','out_of_scope') then raise exception 'case_not_assignable'; end if;
  update public.report_assignments set is_current=false,closed_at=now() where report_id=p_report_id and is_current=true;
  insert into public.report_assignments(report_id,staff_id,assigned_by,due_at,note,is_current)
    values(p_report_id,p_staff_id,(select auth.uid()),p_due_at,coalesce(p_note,''),true);
  if old_status in ('received','verifying') then update public.reports set status='assigned' where id=p_report_id; end if;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,actor_id)
    values(p_report_id,'assigned',old_status,case when old_status in ('received','verifying') then 'assigned' else old_status end,
      'Phân công người phụ trách',coalesce(p_note,''),(select auth.uid()));
end;
$$;
revoke all on function public.assign_report_case(uuid,uuid,timestamptz,text) from public,anon,authenticated;
grant execute on function public.assign_report_case(uuid,uuid,timestamptz,text) to authenticated;

create or replace function public.record_report_transfer(p_report_id uuid,p_agency_name text,p_reference_number text default null,p_response_due_at timestamptz default null)
returns void language plpgsql security definer set search_path = ''
as $$
declare old_status text;
begin
  if not ninh_xa_internal.can_manage_report('transfer',p_report_id) then raise exception 'not_authorized'; end if;
  if char_length(btrim(coalesce(p_agency_name,''))) not between 2 and 180 then raise exception 'agency_required'; end if;
  select status into old_status from public.reports where id=p_report_id for update;
  if old_status is null then raise exception 'report_not_found'; end if;
  if old_status in ('completed','resolved','out_of_scope') then raise exception 'case_not_transferable'; end if;
  insert into public.report_transfers(report_id,agency_name,reference_number,response_due_at,created_by)
    values(p_report_id,btrim(p_agency_name),nullif(btrim(coalesce(p_reference_number,'')),''),p_response_due_at,(select auth.uid()));
  update public.reports set status='transferred' where id=p_report_id;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,actor_id)
    values(p_report_id,'transferred',old_status,'transferred','Chuyển cơ quan có thẩm quyền',
      'Đơn vị tiếp nhận: '||btrim(p_agency_name)||case when coalesce(btrim(p_reference_number),'')<>'' then '. Số/ký hiệu: '||btrim(p_reference_number) else '' end,(select auth.uid()));
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,visibility,actor_id)
    values(p_report_id,'transferred',old_status,'transferred','Đã chuyển cơ quan chuyên môn','Phản ánh đã được chuyển đến cơ quan có thẩm quyền; TDP tiếp tục theo dõi.','citizen',(select auth.uid()));
end;
$$;
revoke all on function public.record_report_transfer(uuid,text,text,timestamptz) from public,anon,authenticated;
grant execute on function public.record_report_transfer(uuid,text,text,timestamptz) to authenticated;

create or replace function public.record_authority_response(p_transfer_id uuid,p_response_summary text)
returns void language plpgsql security definer set search_path = ''
as $$
declare rid uuid; old_status text;
begin
  if char_length(btrim(coalesce(p_response_summary,'')))<3 then raise exception 'response_summary_required'; end if;
  select report_id into rid from public.report_transfers where id=p_transfer_id and transfer_status in ('sent','acknowledged') for update;
  if rid is null or not ninh_xa_internal.can_manage_report('respond',rid) then raise exception 'not_authorized_or_already_responded'; end if;
  select status into old_status from public.reports where id=rid for update;
  if old_status not in ('transferred','awaiting_authority') then raise exception 'case_not_waiting_for_authority'; end if;
  update public.report_transfers set responded_at=now(),response_summary=btrim(p_response_summary),transfer_status='responded'
    where id=p_transfer_id;
  update public.reports set status='result_received' where id=rid;
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,actor_id)
    values(rid,'authority_response',old_status,'result_received','Đã nhận phản hồi từ cơ quan',btrim(p_response_summary),(select auth.uid()));
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,visibility,actor_id)
    values(rid,'authority_response',old_status,'result_received','Đã nhận phản hồi từ cơ quan','TDP đã nhận phản hồi và đang kiểm tra kết quả.','citizen',(select auth.uid()));
end;
$$;
revoke all on function public.record_authority_response(uuid,text) from public,anon,authenticated;
grant execute on function public.record_authority_response(uuid,text) to authenticated;

-- Citizen progress endpoint: requires both the case code and its high-entropy secret.
-- Only explicitly citizen-visible events are returned; internal notes, identities,
-- assignment data, agency reference numbers and contact information are never exposed.
create or replace function public.lookup_report_timeline(p_report_code text,p_secret_hash text)
returns table(
  report_code text,
  status text,
  updated_at timestamptz,
  event_title text,
  event_detail text,
  event_created_at timestamptz
)
language sql stable security definer set search_path = ''
as $$
  select r.report_code,r.status,r.updated_at,e.title,e.detail,e.created_at
  from public.reports r
  left join lateral (
    select ev.title,ev.detail,ev.created_at
    from public.report_events ev
    where ev.report_id=r.id and ev.visibility='citizen'
    order by ev.created_at desc
    limit 20
  ) e on true
  where r.report_code=upper(btrim(p_report_code))
    and r.lookup_secret_hash=lower(btrim(p_secret_hash))
  order by e.created_at desc nulls last;
$$;
revoke all on function public.lookup_report_timeline(text,text) from public,anon,authenticated;
grant execute on function public.lookup_report_timeline(text,text) to anon,authenticated;

-- In-app deadline views use indexed due_at fields; no arbitrary statutory SLA is assumed.
create index if not exists report_transfers_pending_response_due
  on public.report_transfers(response_due_at)
  where transfer_status in ('sent','acknowledged') and response_due_at is not null;



-- Automatically publish only a neutral intake acknowledgement for newly submitted reports.
create or replace function ninh_xa_internal.create_report_intake_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.report_events(report_id,event_type,from_status,to_status,title,detail,visibility,actor_id,created_at)
  values(new.id,'received',null,'received','Đã tiếp nhận phản ánh',
    'Hệ thống đã ghi nhận phản ánh. TDP sẽ kiểm tra và cập nhật tiến trình khi có thông tin phù hợp.',
    'citizen',null,new.created_at);
  return new;
end;
$$;
revoke all on function ninh_xa_internal.create_report_intake_event() from public,anon,authenticated;
drop trigger if exists reports_create_intake_event on public.reports;
create trigger reports_create_intake_event
after insert on public.reports
for each row execute function ninh_xa_internal.create_report_intake_event();

