-- NINH XA SO - MVP database schema
-- Run in Supabase Dashboard > SQL Editor.
-- Public visitors can INSERT reports only. They cannot read reports.
-- Only user IDs explicitly inserted into admin_members can read/update reports.

create extension if not exists pgcrypto;

create table if not exists public.admin_members (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  report_code text not null unique check (report_code ~ '^NXS-[A-F0-9]{10}$'),
  category text not null check (category in (
    'An ninh, trật tự',
    'Phòng cháy, chữa cháy',
    'Vệ sinh môi trường',
    'Trật tự đô thị',
    'Giao thông',
    'Đường, điện, thoát nước',
    'Khác'
  )),
  description text not null check (char_length(description) between 15 and 3000),
  location_text text not null check (char_length(location_text) between 3 and 500),
  contact text null check (contact is null or char_length(contact) <= 120),
  status text not null default 'received' check (status in ('received','verifying','processing','resolved','transferred')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists reports_set_updated_at on public.reports;
create trigger reports_set_updated_at
before update on public.reports
for each row execute function public.set_updated_at();

alter table public.admin_members enable row level security;
alter table public.reports enable row level security;

revoke all on public.admin_members from anon, authenticated;
revoke all on public.reports from anon, authenticated;
grant select on public.admin_members to authenticated;
grant insert on public.reports to anon, authenticated;
grant select, update on public.reports to authenticated;

drop policy if exists "admin can read own membership" on public.admin_members;
create policy "admin can read own membership"
on public.admin_members for select
to authenticated
using (user_id = (select auth.uid()));

drop policy if exists "public can submit a report" on public.reports;
create policy "public can submit a report"
on public.reports for insert
to anon, authenticated
with check (
  status = 'received'
  and char_length(description) between 15 and 3000
  and char_length(location_text) between 3 and 500
);

drop policy if exists "admins can read reports" on public.reports;
create policy "admins can read reports"
on public.reports for select
to authenticated
using (
  exists (
    select 1 from public.admin_members
    where admin_members.user_id = (select auth.uid())
  )
);

drop policy if exists "admins can update reports" on public.reports;
create policy "admins can update reports"
on public.reports for update
to authenticated
using (
  exists (
    select 1 from public.admin_members
    where admin_members.user_id = (select auth.uid())
  )
)
with check (
  exists (
    select 1 from public.admin_members
    where admin_members.user_id = (select auth.uid())
  )
);

-- No public SELECT policy. No public DELETE policy.
