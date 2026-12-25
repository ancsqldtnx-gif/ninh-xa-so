-- Applied to the shared database as workflow_public_status_and_assignees.
create or replace function public.list_workflow_assignees()
returns table(user_id uuid, label text)
language sql stable security definer set search_path = '' as $$
 select m.user_id, coalesce(nullif(u.raw_user_meta_data->>'full_name',''),nullif(u.raw_user_meta_data->>'name',''),u.email)::text
 from public.admin_members m join auth.users u on u.id=m.user_id
 where exists (select 1 from public.admin_members a where a.user_id=(select auth.uid()))
 order by 2;
$$;
revoke all on function public.list_workflow_assignees() from public, anon;
grant execute on function public.list_workflow_assignees() to authenticated;
create or replace function public.sync_workflow_public_status()
returns trigger language plpgsql security definer set search_path = '' as $$
declare mapped text;
begin
 if TG_OP='UPDATE' then
   if new.work_status is not distinct from old.work_status then return new; end if;
 end if;
 mapped := case new.work_status
   when 'Chưa xử lý' then 'received'
   when 'Đang xử lý' then 'processing'
   when 'Chờ phối hợp' then 'processing'
   when 'Đã hoàn thành' then 'resolved'
   else null end;
 if mapped is not null then
   update public.reports set status=mapped, updated_at=now() where id=new.report_id and status is distinct from mapped;
 end if;
 return new;
end; $$;
revoke all on function public.sync_workflow_public_status() from public, anon, authenticated;
drop trigger if exists report_workflow_public_sync on public.report_workflow;
create trigger report_workflow_public_sync after insert or update of work_status on public.report_workflow
for each row execute function public.sync_workflow_public_status();
