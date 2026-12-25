-- Immutable report activity, archive/restore lifecycle and guarded permanent deletion.
-- Retention is 12 months from archived_at; a different administrator must approve deletion.
begin;

alter table public.reports
  add column if not exists archived_at timestamptz,
  add column if not exists archived_by uuid references auth.users(id) on delete set null,
  add column if not exists archive_reason text;

create index if not exists reports_active_created_idx
  on public.reports (created_at desc) where archived_at is null;
create index if not exists reports_archived_at_idx
  on public.reports (archived_at desc) where archived_at is not null;

create table if not exists public.report_activity (
  id bigint generated always as identity primary key,
  report_id uuid not null,
  report_code text not null,
  event_type text not null check (char_length(event_type) between 1 and 60),
  summary text not null check (char_length(summary) between 1 and 500),
  details jsonb not null default '{}'::jsonb,
  actor_id uuid,
  actor_label text,
  created_at timestamptz not null default now()
);
create index if not exists report_activity_report_created_idx
  on public.report_activity (report_id, created_at desc);

alter table public.report_activity enable row level security;
revoke all on public.report_activity from public, anon, authenticated;
grant select on public.report_activity to authenticated;
drop policy if exists "admins read report activity" on public.report_activity;
create policy "admins read report activity" on public.report_activity
for select to authenticated
using (exists (select 1 from public.admin_members m where m.user_id = (select auth.uid())));

create or replace function public.append_report_activity(
  p_report_id uuid, p_report_code text, p_event_type text, p_summary text,
  p_details jsonb default '{}'::jsonb
) returns void
language plpgsql security definer set search_path = '' as $$
declare v_actor_label text;
begin
  select coalesce(nullif(u.raw_user_meta_data->>'full_name',''),
                  nullif(u.raw_user_meta_data->>'name',''), u.email)
    into v_actor_label
  from auth.users u where u.id = auth.uid();
  insert into public.report_activity(report_id, report_code, event_type, summary, details, actor_id, actor_label)
  values (p_report_id, p_report_code, p_event_type, p_summary,
          coalesce(p_details, '{}'::jsonb), auth.uid(), v_actor_label);
end;
$$;
revoke all on function public.append_report_activity(uuid,text,text,text,jsonb) from public, anon, authenticated;

create or replace function public.capture_report_activity()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if TG_OP = 'INSERT' then
    perform public.append_report_activity(new.id, new.report_code, 'received',
      'Phản ánh được tiếp nhận', jsonb_build_object('status', new.status, 'category', new.category, 'location_text', new.location_text));
    return new;
  end if;
  if old.status is distinct from new.status then
    perform public.append_report_activity(new.id, new.report_code, 'status_changed',
      'Thay đổi trạng thái: ' || old.status || ' → ' || new.status,
      jsonb_build_object('from', old.status, 'to', new.status));
  end if;
  if (old.category, old.description, old.location_text, old.contact) is distinct from
     (new.category, new.description, new.location_text, new.contact) then
    perform public.append_report_activity(new.id, new.report_code, 'report_updated',
      'Cập nhật nội dung phản ánh',
      jsonb_build_object('before', jsonb_build_object('category',old.category,'description',old.description,'location_text',old.location_text,'contact',old.contact),
                         'after', jsonb_build_object('category',new.category,'description',new.description,'location_text',new.location_text,'contact',new.contact)));
  end if;
  if old.archived_at is distinct from new.archived_at then
    if new.archived_at is null then
      perform public.append_report_activity(new.id, new.report_code, 'restored', 'Phản ánh được phục hồi về Hộp thư phản ánh', '{}'::jsonb);
    else
      perform public.append_report_activity(new.id, new.report_code, 'archived', 'Phản ánh được đưa vào lưu trữ',
        jsonb_build_object('archived_at',new.archived_at,'archive_reason',new.archive_reason));
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.capture_report_activity() from public, anon, authenticated;
drop trigger if exists reports_capture_activity on public.reports;
create trigger reports_capture_activity
after insert or update on public.reports
for each row execute function public.capture_report_activity();

create or replace function public.capture_workflow_activity()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_code text;
begin
  select report_code into v_code from public.reports where id = new.report_id;
  if TG_OP = 'INSERT' then
    perform public.append_report_activity(new.report_id, v_code, 'assignment_changed',
      'Thiết lập phân công xử lý',
      jsonb_build_object('assignee',new.assignee,'collaborators',new.collaborators,'work_status',new.work_status));
  elsif (old.assignee,old.collaborators,old.work_status) is distinct from
        (new.assignee,new.collaborators,new.work_status) then
    perform public.append_report_activity(new.report_id, v_code, 'assignment_changed',
      'Cập nhật phân công hoặc tình trạng công việc',
      jsonb_build_object('before',jsonb_build_object('assignee',old.assignee,'collaborators',old.collaborators,'work_status',old.work_status),
                         'after',jsonb_build_object('assignee',new.assignee,'collaborators',new.collaborators,'work_status',new.work_status)));
  end if;
  return new;
end;
$$;
revoke all on function public.capture_workflow_activity() from public, anon, authenticated;
drop trigger if exists report_workflow_capture_activity on public.report_workflow;
create trigger report_workflow_capture_activity
after insert or update on public.report_workflow
for each row execute function public.capture_workflow_activity();

create or replace function public.add_report_note(p_report_id uuid, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_code text;
begin
  if not exists (select 1 from public.admin_members m where m.user_id = auth.uid()) then
    raise exception 'not_authorized';
  end if;
  if p_note is null or char_length(btrim(p_note)) < 2 or char_length(p_note) > 2000 then
    raise exception 'invalid_note';
  end if;
  select report_code into v_code from public.reports where id = p_report_id and archived_at is null;
  if v_code is null then raise exception 'report_not_found_or_archived'; end if;
  perform public.append_report_activity(p_report_id, v_code, 'note_added', 'Ghi chú cập nhật xử lý',
    jsonb_build_object('note',btrim(p_note)));
end;
$$;
revoke all on function public.add_report_note(uuid,text) from public, anon;
grant execute on function public.add_report_note(uuid,text) to authenticated;

create or replace function public.archive_report(p_report_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.admin_members m where m.user_id = auth.uid()) then
    raise exception 'not_authorized';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) < 3 or char_length(p_reason) > 1000 then
    raise exception 'archive_reason_required';
  end if;
  update public.reports
     set archived_at = now(), archived_by = auth.uid(), archive_reason = btrim(p_reason), updated_at = now()
   where id = p_report_id and archived_at is null and status = 'resolved';
  if not found then raise exception 'report_must_be_completed_and_active'; end if;
end;
$$;
revoke all on function public.archive_report(uuid,text) from public, anon;
grant execute on function public.archive_report(uuid,text) to authenticated;

create or replace function public.restore_report(p_report_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.admin_members m where m.user_id = auth.uid()) then
    raise exception 'not_authorized';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) < 3 or char_length(p_reason) > 1000 then
    raise exception 'restore_reason_required';
  end if;
  update public.reports
     set archived_at = null, archived_by = null, archive_reason = null,
         status = 'processing', updated_at = now()
   where id = p_report_id and archived_at is not null;
  if not found then raise exception 'archived_report_not_found'; end if;
  update public.report_workflow set work_status = 'Đang xử lý', updated_at = now()
   where report_id = p_report_id;
  perform public.append_report_activity(p_report_id,
    (select report_code from public.reports where id=p_report_id),
    'restore_reason', 'Lý do phục hồi: ' || btrim(p_reason), jsonb_build_object('reason',btrim(p_reason)));
end;
$$;
revoke all on function public.restore_report(uuid,text) from public, anon;
grant execute on function public.restore_report(uuid,text) to authenticated;

create or replace function public.permanently_delete_report(p_report_id uuid, p_reason text, p_confirmation text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_report public.reports%rowtype;
begin
  if not exists (select 1 from public.admin_members m where m.user_id = auth.uid()) then
    raise exception 'not_authorized';
  end if;
  select * into v_report from public.reports where id = p_report_id for update;
  if not found or v_report.archived_at is null then raise exception 'archived_report_not_found'; end if;
  if v_report.archived_at > now() - interval '12 months' then raise exception 'retention_period_not_met'; end if;
  if v_report.archived_by is not null and v_report.archived_by = auth.uid() then
    raise exception 'independent_admin_approval_required';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) < 10 or char_length(p_reason) > 1000 then
    raise exception 'deletion_reason_required';
  end if;
  if p_confirmation is distinct from 'XOA VINH VIEN ' || v_report.report_code then
    raise exception 'confirmation_phrase_mismatch';
  end if;
  perform public.append_report_activity(v_report.id, v_report.report_code, 'permanent_deletion',
    'Hồ sơ bị xóa vĩnh viễn sau thời hạn lưu trữ',
    jsonb_build_object('reason',btrim(p_reason),'archived_at',v_report.archived_at,
                       'retention_months',12,'approved_by_different_admin',auth.uid()));
  delete from public.reports where id = p_report_id;
end;
$$;
revoke all on function public.permanently_delete_report(uuid,text,text) from public, anon;
grant execute on function public.permanently_delete_report(uuid,text,text) to authenticated;

commit;