-- One-time, manual first-admin bootstrap for workflow V1.1.
-- This file is intentionally separate from the migration and is NEVER run by CI against
-- the shared Supabase project or by normal deployment.
--
-- Run only after the project owner has verified the exact Auth UUID and explicitly
-- approved granting system_admin + operator + reviewer to that one existing admin account.
-- The script refuses to run unless admin_members contains exactly one row and it matches
-- the supplied UUID. It also refuses to run if any active system_admin already exists.
--
-- Example (use a verified Auth UUID; never paste a service-role key here):
-- psql "$DATABASE_URL" -v bootstrap_user_id="<AUTH-UUID>" \
--   -v bootstrap_reason="Initial administrator approved by project owner" \
--   -f supabase/operations/bootstrap_workflow_admin_v1_1.sql

\set ON_ERROR_STOP on
\if :{?bootstrap_user_id}
\else
  \echo 'ERROR: pass -v bootstrap_user_id=<verified Auth UUID>'
  \quit 3
\endif
\if :{?bootstrap_reason}
\else
  \echo 'ERROR: pass -v bootstrap_reason=<approval/audit reason>'
  \quit 3
\endif

begin;
select set_config('ninh_xa.bootstrap_user_id', :'bootstrap_user_id', true);
select set_config('ninh_xa.bootstrap_reason', :'bootstrap_reason', true);

do $bootstrap$
declare
  v_user_id uuid := nullif(current_setting('ninh_xa.bootstrap_user_id', true), '')::uuid;
  v_reason text := nullif(current_setting('ninh_xa.bootstrap_reason', true), '');
  v_admin_count bigint;
  v_role text;
begin
  if v_user_id is null then
    raise exception 'A verified Auth UUID is required';
  end if;
  if v_reason is null or char_length(btrim(v_reason)) not between 3 and 900 then
    raise exception 'A bootstrap approval reason of 3-900 characters is required';
  end if;
  if not exists (select 1 from auth.users u where u.id = v_user_id) then
    raise exception 'The supplied UUID does not exist in auth.users';
  end if;

  select count(*) into v_admin_count from public.admin_members;
  if v_admin_count <> 1
     or not exists (select 1 from public.admin_members m where m.user_id = v_user_id) then
    raise exception 'Bootstrap refused: admin_members must contain exactly the verified account';
  end if;

  if exists (
    select 1 from public.user_roles
    where role_key = 'system_admin' and is_active
  ) then
    raise exception 'Bootstrap refused: an active system_admin already exists';
  end if;

  if exists (
    select 1 from public.user_roles
    where user_id = v_user_id
      and role_key in ('system_admin','operator','reviewer')
  ) then
    raise exception 'Bootstrap refused: this account already has one or more target roles; review manually';
  end if;

  foreach v_role in array array['system_admin','operator','reviewer'] loop
    insert into public.user_roles(user_id, role_key, is_active, assigned_by)
    values (v_user_id, v_role, true, v_user_id);

    insert into public.workflow_admin_events(
      actor_id, subject_user_id, event_type, role_key, reason
    ) values (
      v_user_id, v_user_id, 'role_activated', v_role,
      btrim(v_reason) || ' [one-time bootstrap: ' || v_role || ']'
    );
  end loop;
end
$bootstrap$;

commit;
