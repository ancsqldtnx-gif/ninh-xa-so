-- Record the receiving authority in the immutable report activity trail.
begin;
alter table public.reports add column if not exists transfer_agency text check (transfer_agency is null or char_length(transfer_agency) <= 250);
create or replace function public.capture_report_activity()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
 if TG_OP = 'INSERT' then
  perform public.append_report_activity(new.id,new.report_code,'received','Phản ánh được tiếp nhận',jsonb_build_object('status',new.status,'category',new.category,'location_text',new.location_text)); return new;
 end if;
 if old.status is distinct from new.status then
  perform public.append_report_activity(new.id,new.report_code,'status_changed','Thay đổi trạng thái: '||old.status||' → '||new.status,jsonb_build_object('from',old.status,'to',new.status));
 end if;
 if (old.category,old.description,old.location_text,old.contact) is distinct from (new.category,new.description,new.location_text,new.contact) then
  perform public.append_report_activity(new.id,new.report_code,'report_updated','Cập nhật nội dung phản ánh',jsonb_build_object('before',jsonb_build_object('category',old.category,'description',old.description,'location_text',old.location_text,'contact',old.contact),'after',jsonb_build_object('category',new.category,'description',new.description,'location_text',new.location_text,'contact',new.contact)));
 end if;
 if old.transfer_agency is distinct from new.transfer_agency and new.transfer_agency is not null then
  perform public.append_report_activity(new.id,new.report_code,'transferred_to_authority','Chuyển hồ sơ đến cơ quan có thẩm quyền: '||new.transfer_agency,jsonb_build_object('agency',new.transfer_agency,'recorded_at',now()));
 end if;
 if old.archived_at is distinct from new.archived_at then
  if new.archived_at is null then perform public.append_report_activity(new.id,new.report_code,'restored','Phản ánh được phục hồi về Hộp thư phản ánh','{}'::jsonb);
  else perform public.append_report_activity(new.id,new.report_code,'archived','Phản ánh được đưa vào lưu trữ',jsonb_build_object('archived_at',new.archived_at,'archive_reason',new.archive_reason)); end if;
 end if;
 return new;
end; $$;
commit;