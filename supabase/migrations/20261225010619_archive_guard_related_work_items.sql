-- Add an archive guard after related work items have been introduced.
begin;
-- A completed report must not be archived while any linked work item is still open.
create or replace function public.archive_report(p_report_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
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
$$;
revoke all on function public.archive_report(uuid,text) from public, anon;
grant execute on function public.archive_report(uuid,text) to authenticated;


commit;
