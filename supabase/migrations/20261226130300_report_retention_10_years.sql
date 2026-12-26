-- B01: retain archived reports for at least 10 years from archived_at.
begin;

create or replace function public.permanently_delete_report(p_report_id uuid, p_reason text, p_confirmation text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_report public.reports%rowtype;
begin
  if not exists (select 1 from public.admin_members m where m.user_id = auth.uid()) then
    raise exception 'not_authorized';
  end if;
  select * into v_report from public.reports where id = p_report_id for update;
  if not found or v_report.archived_at is null then raise exception 'archived_report_not_found'; end if;
  if v_report.archived_at > now() - interval '10 years' then raise exception 'retention_period_not_met'; end if;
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
                       'retention_months',120,'approved_by_different_admin',auth.uid()));
  delete from public.reports where id = p_report_id;
end;
$$;
revoke all on function public.permanently_delete_report(uuid,text,text) from public, anon;
grant execute on function public.permanently_delete_report(uuid,text,text) to authenticated;


commit;
