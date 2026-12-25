-- Related and independently-created work items for Ninh Xa So.
-- Work-item status is independent from citizen report status; audit is append-only.
begin;

create table if not exists public.work_items (
  id uuid primary key default gen_random_uuid(),
  work_code text not null unique check (char_length(work_code) between 8 and 80),
  report_id uuid references public.reports(id) on delete set null,
  title text not null check (char_length(btrim(title)) between 3 and 180),
  category text not null check (char_length(btrim(category)) between 1 and 80),
  location_text text not null check (char_length(btrim(location_text)) between 3 and 500),
  description text not null check (char_length(btrim(description)) between 15 and 3000),
  priority text not null default 'Bình thường'
    check (priority in ('Thấp','Bình thường','Cao','Khẩn cấp')),
  assignee text not null default '' check (char_length(assignee) <= 160),
  due_date date,
  status text not null default 'Chưa xử lý'
    check (status in ('Chưa xử lý','Đang xử lý','Chờ phối hợp','Đã hoàn thành','Đã hủy')),
  attachments jsonb not null default '[]'::jsonb
    check (jsonb_typeof(attachments) = 'array' and jsonb_array_length(attachments) <= 5),
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists work_items_report_created_idx
  on public.work_items (report_id, created_at desc);
create index if not exists work_items_standalone_created_idx
  on public.work_items (created_at desc) where report_id is null;
create index if not exists work_items_status_due_idx
  on public.work_items (status, due_date);

create table if not exists public.work_item_activity (
  id bigint generated always as identity primary key,
  work_item_id uuid not null references public.work_items(id) on delete restrict,
  report_id uuid references public.reports(id) on delete set null,
  work_code text not null,
  event_type text not null check (char_length(event_type) between 1 and 60),
  summary text not null check (char_length(summary) between 1 and 500),
  details jsonb not null default '{}'::jsonb,
  actor_id uuid,
  actor_label text,
  created_at timestamptz not null default now()
);
create index if not exists work_item_activity_item_created_idx
  on public.work_item_activity (work_item_id, created_at desc);

alter table public.work_items enable row level security;
alter table public.work_item_activity enable row level security;
revoke all on public.work_items, public.work_item_activity from public, anon, authenticated;
grant select, insert, update on public.work_items to authenticated;
grant select on public.work_item_activity to authenticated;

drop policy if exists "admins manage work items" on public.work_items;
create policy "admins manage work items" on public.work_items
for all to authenticated
using (exists (select 1 from public.admin_members m where m.user_id = (select auth.uid())))
with check (
  exists (select 1 from public.admin_members m where m.user_id = (select auth.uid()))
);
drop policy if exists "admins read work item activity" on public.work_item_activity;
create policy "admins read work item activity" on public.work_item_activity
for select to authenticated
using (exists (select 1 from public.admin_members m where m.user_id = (select auth.uid())));

create or replace function public.stamp_work_item_actor()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if TG_OP = 'INSERT' then
    new.created_by := auth.uid();
  end if;
  new.updated_by := auth.uid();
  new.updated_at := now();
  return new;
end;
$$;
revoke all on function public.stamp_work_item_actor() from public, anon, authenticated;

create or replace function public.capture_work_item_activity()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_actor_label text;
  v_report_code text;
  v_details jsonb;
  v_event text;
  v_summary text;
begin
  select coalesce(nullif(u.raw_user_meta_data->>'full_name',''),
                  nullif(u.raw_user_meta_data->>'name',''), u.email)
    into v_actor_label
  from auth.users u where u.id = auth.uid();

  if TG_OP = 'INSERT' then
    v_event := 'created';
    v_summary := 'Tạo công việc ' || new.work_code;
    v_details := jsonb_build_object('after', jsonb_build_object(
      'title',new.title,'category',new.category,'location_text',new.location_text,
      'description',new.description,'priority',new.priority,'assignee',new.assignee,
      'due_date',new.due_date,'status',new.status,'report_id',new.report_id));
  else
    v_event := 'updated';
    v_summary := 'Cập nhật công việc ' || new.work_code;
    v_details := jsonb_build_object(
      'before', jsonb_build_object('title',old.title,'category',old.category,'location_text',old.location_text,
        'description',old.description,'priority',old.priority,'assignee',old.assignee,'due_date',old.due_date,
        'status',old.status,'report_id',old.report_id,'attachments',old.attachments),
      'after', jsonb_build_object('title',new.title,'category',new.category,'location_text',new.location_text,
        'description',new.description,'priority',new.priority,'assignee',new.assignee,'due_date',new.due_date,
        'status',new.status,'report_id',new.report_id,'attachments',new.attachments));
  end if;

  insert into public.work_item_activity(work_item_id,report_id,work_code,event_type,summary,details,actor_id,actor_label)
  values (new.id,new.report_id,new.work_code,v_event,v_summary,v_details,auth.uid(),v_actor_label);

  if new.report_id is not null then
    select report_code into v_report_code from public.reports where id = new.report_id;
    if v_report_code is not null then
      perform public.append_report_activity(
        new.report_id, v_report_code,
        case when TG_OP = 'INSERT' then 'related_work_created' else 'related_work_updated' end,
        v_summary,
        jsonb_build_object('work_item_id',new.id,'work_code',new.work_code,'event',v_event,
                           'status',new.status,'assignee',new.assignee)
      );
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.capture_work_item_activity() from public, anon, authenticated;

drop trigger if exists work_items_stamp_actor on public.work_items;
create trigger work_items_stamp_actor before insert or update on public.work_items
for each row execute function public.stamp_work_item_actor();
drop trigger if exists work_items_capture_activity on public.work_items;
create trigger work_items_capture_activity after insert or update on public.work_items
for each row execute function public.capture_work_item_activity();

-- A private bucket for task-specific evidence. Only administrators may upload or read it.
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('work-item-files','work-item-files',false,10485760,
        array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict (id) do update set public=false,file_size_limit=excluded.file_size_limit,
  allowed_mime_types=excluded.allowed_mime_types;

create or replace function ninh_xa_internal.work_item_file_upload_allowed(p_work_code text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_count bigint;
begin
  if not ninh_xa_internal.current_user_is_admin() then return false; end if;
  perform 1 from public.work_items where work_code = p_work_code for update;
  if not found then return false; end if;
  select count(*) into v_count from storage.objects
    where bucket_id='work-item-files' and split_part(name,'/',1)=p_work_code;
  return v_count < 5;
end;
$$;
revoke all on function ninh_xa_internal.work_item_file_upload_allowed(text) from public, anon;
grant execute on function ninh_xa_internal.work_item_file_upload_allowed(text) to anon, authenticated;

drop policy if exists "admins upload work item files" on storage.objects;
create policy "admins upload work item files" on storage.objects for insert to authenticated
with check (
  bucket_id='work-item-files'
  and array_length(storage.foldername(name),1)=1
  and ninh_xa_internal.work_item_file_upload_allowed(split_part(name,'/',1))
);
drop policy if exists "admins read work item files" on storage.objects;
create policy "admins read work item files" on storage.objects for select to authenticated
using (bucket_id='work-item-files' and ninh_xa_internal.current_user_is_admin());

drop policy if exists "restrict work item file reads" on storage.objects;
create policy "restrict work item file reads" on storage.objects as restrictive for select
to anon,authenticated using (bucket_id <> 'work-item-files' or ninh_xa_internal.current_user_is_admin());
drop policy if exists "restrict work item file uploads" on storage.objects;
create policy "restrict work item file uploads" on storage.objects as restrictive for insert
to anon,authenticated with check (
  bucket_id <> 'work-item-files'
  or (array_length(storage.foldername(name),1)=1
      and ninh_xa_internal.work_item_file_upload_allowed(split_part(name,'/',1)))
);
drop policy if exists "restrict work item file updates" on storage.objects;
create policy "restrict work item file updates" on storage.objects as restrictive for update
to anon,authenticated using (bucket_id <> 'work-item-files' or ninh_xa_internal.current_user_is_admin())
with check (bucket_id <> 'work-item-files' or ninh_xa_internal.current_user_is_admin());
drop policy if exists "restrict work item file deletes" on storage.objects;
create policy "restrict work item file deletes" on storage.objects as restrictive for delete
to anon,authenticated using (bucket_id <> 'work-item-files' or ninh_xa_internal.current_user_is_admin());


-- A completed report must not be archived while any linked work item is still open.
create or replace function public.archive_report(p_report_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $
begin
  if not exists (select 1 from public.admin_members m where m.user_id = auth.uid()) then
    raise exception 'not_authorized';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) < 3 or char_length(p_reason) > 1000 then
    raise exception 'archive_reason_required';
  end if;
  if exists (
    select 1 from public.work_items
    where report_id = p_report_id
      and status not in ('Đã hoàn thành','Đã hủy')
  ) then
    raise exception 'related_work_items_not_closed';
  end if;
  update public.reports
     set archived_at = now(), archived_by = auth.uid(), archive_reason = btrim(p_reason), updated_at = now()
   where id = p_report_id and archived_at is null and status = 'resolved';
  if not found then raise exception 'report_must_be_completed_and_active'; end if;
end;
$;
revoke all on function public.archive_report(uuid,text) from public, anon;
grant execute on function public.archive_report(uuid,text) to authenticated;

commit;
