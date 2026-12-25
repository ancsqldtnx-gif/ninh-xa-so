-- Apply in Supabase SQL Editor before using assignment controls.
-- No changes to public report lookup or existing report statuses.
begin;
create table if not exists public.report_workflow (
  report_id uuid primary key references public.reports(id) on delete cascade,
  assignee text not null default '' check (char_length(assignee) <= 160),
  collaborators text not null default '' check (char_length(collaborators) <= 500),
  work_status text not null default '' check (char_length(work_status) <= 160),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
create table if not exists public.report_workflow_history (
  id bigint generated always as identity primary key,
  report_id uuid not null references public.reports(id) on delete cascade,
  assignee text not null,
  collaborators text not null,
  work_status text not null,
  changed_by uuid,
  changed_at timestamptz not null default now()
);
alter table public.report_workflow enable row level security;
alter table public.report_workflow_history enable row level security;
revoke all on public.report_workflow, public.report_workflow_history from anon, authenticated;
grant select, insert, update on public.report_workflow to authenticated;
grant select on public.report_workflow_history to authenticated;
drop policy if exists "admins manage report workflow" on public.report_workflow;
create policy "admins manage report workflow" on public.report_workflow
for all to authenticated
using (exists (select 1 from public.admin_members m where m.user_id = (select auth.uid())))
with check (exists (select 1 from public.admin_members m where m.user_id = (select auth.uid())));
drop policy if exists "admins read workflow history" on public.report_workflow_history;
create policy "admins read workflow history" on public.report_workflow_history
for select to authenticated
using (exists (select 1 from public.admin_members m where m.user_id = (select auth.uid())));
create or replace function public.record_report_workflow_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.updated_by := auth.uid();
  new.updated_at := now();
  return new;
end;
$$;
create or replace function public.log_report_workflow_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if TG_OP = 'INSERT' then
    insert into public.report_workflow_history(report_id, assignee, collaborators, work_status, changed_by)
    values (new.report_id, new.assignee, new.collaborators, new.work_status, new.updated_by);
  elsif (old.assignee, old.collaborators, old.work_status) is distinct from
        (new.assignee, new.collaborators, new.work_status) then
    insert into public.report_workflow_history(report_id, assignee, collaborators, work_status, changed_by)
    values (new.report_id, new.assignee, new.collaborators, new.work_status, new.updated_by);
  end if;
  return new;
end;
$$;
revoke all on function public.record_report_workflow_change() from public;
revoke all on function public.log_report_workflow_change() from public;
drop trigger if exists report_workflow_stamp on public.report_workflow;
create trigger report_workflow_stamp before insert or update on public.report_workflow
for each row execute function public.record_report_workflow_change();
drop trigger if exists report_workflow_log on public.report_workflow;
create trigger report_workflow_log after insert or update on public.report_workflow
for each row execute function public.log_report_workflow_change();
commit;
