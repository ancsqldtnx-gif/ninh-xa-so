-- Preserve the archiver's identity even if that administrator account is later removed.
-- Seed an honest baseline for reports that predate automatic event capture.
begin;
alter table public.reports drop constraint if exists reports_archived_by_fkey;
insert into public.report_activity(report_id,report_code,event_type,summary,details,actor_id,actor_label,created_at)
select r.id,r.report_code,'historical_baseline',
'Hồ sơ đã tồn tại trước khi kích hoạt nhật ký; thời điểm tiếp nhận gốc được giữ theo dữ liệu hồ sơ',
jsonb_build_object('status_at_activation',r.status,'original_created_at',r.created_at),
null,'Hệ thống',r.created_at
from public.reports r
where not exists(select 1 from public.report_activity a where a.report_id=r.id);
commit;