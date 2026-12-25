-- QR Ninh Xa: dynamic public QR links with admin-only management and privacy-minimal counters.
create table if not exists public.qr_codes (
  id uuid primary key default gen_random_uuid(),
  code text not null unique default replace(gen_random_uuid()::text, '-', ''),
  label text not null check (char_length(btrim(label)) between 2 and 120),
  category text not null default 'Thông báo' check (category in ('Thông báo','Cảnh báo','Tuyên truyền','Sự kiện','Dịch vụ công','Địa điểm','Tra cứu phản ánh','Khác')),
  target_type text not null check (target_type in ('announcement','url')),
  announcement_id uuid references public.public_announcements(id) on delete set null,
  target_url text,
  status text not null default 'draft' check (status in ('draft','active','paused','revoked')),
  scan_count bigint not null default 0 check (scan_count >= 0),
  last_scanned_at timestamptz,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  updated_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint qr_codes_target_check check (
    (target_type = 'announcement' and target_url is null and (announcement_id is not null or status = 'revoked'))
    or
    (target_type = 'url' and announcement_id is null and target_url like 'https://%')
  )
);

create index if not exists qr_codes_status_created_idx on public.qr_codes(status, created_at desc);
create index if not exists qr_codes_announcement_idx on public.qr_codes(announcement_id) where announcement_id is not null;

create table if not exists public.qr_audit_logs (
  id bigint generated always as identity primary key,
  qr_code_id uuid not null references public.qr_codes(id) on delete restrict,
  action text not null check (action in ('created','updated','activated','paused','revoked')),
  actor_id uuid references auth.users(id) on delete set null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists qr_audit_logs_qr_created_idx on public.qr_audit_logs(qr_code_id, created_at desc);

alter table public.qr_codes enable row level security;
alter table public.qr_audit_logs enable row level security;
revoke all on public.qr_codes from anon, authenticated;
revoke all on public.qr_audit_logs from anon, authenticated;
grant select on public.qr_codes to authenticated;
grant insert (label, category, target_type, announcement_id, target_url) on public.qr_codes to authenticated;
grant update (label, category, target_type, announcement_id, target_url, status) on public.qr_codes to authenticated;
grant select on public.qr_audit_logs to authenticated;

drop policy if exists "qr admin read" on public.qr_codes;
create policy "qr admin read" on public.qr_codes for select to authenticated
using (exists (select 1 from public.admin_members m where m.user_id = auth.uid()));
drop policy if exists "qr admin insert" on public.qr_codes;
create policy "qr admin insert" on public.qr_codes for insert to authenticated
with check (exists (select 1 from public.admin_members m where m.user_id = auth.uid()) and created_by = auth.uid() and updated_by = auth.uid());
drop policy if exists "qr admin update" on public.qr_codes;
create policy "qr admin update" on public.qr_codes for update to authenticated
using (exists (select 1 from public.admin_members m where m.user_id = auth.uid()))
with check (exists (select 1 from public.admin_members m where m.user_id = auth.uid()) and updated_by = auth.uid());
drop policy if exists "qr audit admin read" on public.qr_audit_logs;
create policy "qr audit admin read" on public.qr_audit_logs for select to authenticated
using (exists (select 1 from public.admin_members m where m.user_id = auth.uid()));

create or replace function public.set_qr_code_updated_at()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $qr_updated_at$
begin
  -- Public QR resolution only increments the aggregate counter; it is not an admin edit.
  if tg_op = 'UPDATE' then
    if new.label is not distinct from old.label and
       new.category is not distinct from old.category and
       new.target_type is not distinct from old.target_type and
       new.announcement_id is not distinct from old.announcement_id and
       new.target_url is not distinct from old.target_url and
       new.status is not distinct from old.status and
       (new.scan_count is distinct from old.scan_count or new.last_scanned_at is distinct from old.last_scanned_at) then
      return new;
    end if;
  end if;
  new.updated_at := now();
  new.updated_by := auth.uid();
  if tg_op = 'UPDATE' then
    if new.target_type is distinct from old.target_type
       or new.announcement_id is distinct from old.announcement_id
       or new.target_url is distinct from old.target_url then
      new.status := 'draft';
    end if;
    -- If the linked announcement itself is deleted, permanently revoke this QR.
    if old.target_type = 'announcement' and new.target_type = 'announcement'
       and old.announcement_id is not null and new.announcement_id is null then
      new.status := 'revoked';
    end if;
  end if;
  return new;
end;
$qr_updated_at$;

create or replace function public.audit_qr_code_change()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare v_action text;
begin
  -- Do not create audit entries for anonymous aggregate scan-counter increments.
  if tg_op = 'UPDATE' then
    if new.label is not distinct from old.label and
       new.category is not distinct from old.category and
       new.target_type is not distinct from old.target_type and
       new.announcement_id is not distinct from old.announcement_id and
       new.target_url is not distinct from old.target_url and
       new.status is not distinct from old.status then
      return new;
    end if;
  end if;
  if tg_op = 'INSERT' then
    v_action := 'created';
  elsif new.status is distinct from old.status then
    v_action := case new.status when 'active' then 'activated' when 'paused' then 'paused' when 'revoked' then 'revoked' else 'updated' end;
  else
    v_action := 'updated';
  end if;
  insert into public.qr_audit_logs(qr_code_id, action, actor_id, details)
  values (new.id, v_action, auth.uid(), jsonb_build_object('label', new.label, 'category', new.category, 'target_type', new.target_type));
  return new;
end;
$$;

drop trigger if exists qr_codes_updated_at on public.qr_codes;
create trigger qr_codes_updated_at before update on public.qr_codes
for each row execute function public.set_qr_code_updated_at();
drop trigger if exists qr_codes_audit on public.qr_codes;
create trigger qr_codes_audit after insert or update on public.qr_codes
for each row execute function public.audit_qr_code_change();

create or replace function public.resolve_public_qr(p_code text)
returns table (
  target_type text,
  category text,
  title text,
  content text,
  target_url text,
  published_at timestamptz
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_qr public.qr_codes%rowtype;
begin
  if p_code is null or p_code !~ '^[a-fA-F0-9]{32}$' then
    return;
  end if;
  select q.* into v_qr
  from public.qr_codes q
  where q.code = lower(p_code) and q.status = 'active'
  limit 1;
  if not found then return; end if;

  if v_qr.target_type = 'announcement' then
    return query
    select 'announcement'::text, a.category, a.title, a.content, null::text, a.published_at
    from public.public_announcements a
    where a.id = v_qr.announcement_id and a.is_published = true
    limit 1;
    if not found then return; end if;
  else
    return query select 'url'::text, v_qr.category, v_qr.label, null::text, v_qr.target_url, null::timestamptz;
  end if;

  update public.qr_codes
  set scan_count = scan_count + 1, last_scanned_at = now()
  where id = v_qr.id;
end;
$$;

revoke all on function public.resolve_public_qr(text) from public;
grant execute on function public.resolve_public_qr(text) to anon, authenticated;
