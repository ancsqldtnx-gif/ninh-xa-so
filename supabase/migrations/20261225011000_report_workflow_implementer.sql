begin;
alter table public.report_workflow
  add column if not exists implementer text not null default '' check (char_length(implementer) <= 160);
alter table public.report_workflow_history
  add column if not exists implementer text not null default '' check (char_length(implementer) <= 160);

create or replace function public.log_report_workflow_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if TG_OP = 'INSERT' then
    insert into public.report_workflow_history(report_id, assignee, implementer, collaborators, work_status, changed_by)
    values (new.report_id, new.assignee, new.implementer, new.collaborators, new.work_status, new.updated_by);
  elsif (old.assignee, old.implementer, old.collaborators, old.work_status) is distinct from
        (new.assignee, new.implementer, new.collaborators, new.work_status) then
    insert into public.report_workflow_history(report_id, assignee, implementer, collaborators, work_status, changed_by)
    values (new.report_id, new.assignee, new.implementer, new.collaborators, new.work_status, new.updated_by);
  end if;
  return new;
end;
$$;
commit;
