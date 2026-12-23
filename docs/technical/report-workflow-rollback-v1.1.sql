-- NINH XA SO workflow V1.1 emergency application rollback (non-destructive).
-- Purpose: disable new workflow RPC entry points while the app is reverted to the
-- last compatible Preview release. This deliberately PRESERVES workflow tables,
-- events, assignments, and deadlines; do not DROP additive data during an incident.
-- Run only after confirming the target database and taking a fresh backup.

begin;

revoke all on function public.workflow_classify_legacy_report(uuid,text,text) from public, anon, authenticated;
revoke all on function public.workflow_assign_report(uuid,uuid,text) from public, anon, authenticated;
revoke all on function public.workflow_submit_outcome(uuid,text,text) from public, anon, authenticated;
revoke all on function public.workflow_review_outcome(uuid,uuid,text,text) from public, anon, authenticated;
revoke all on function public.workflow_approve_closure(uuid,uuid,text) from public, anon, authenticated;
revoke all on function public.workflow_reopen_report(uuid,text) from public, anon, authenticated;
revoke all on function public.workflow_create_transfer(uuid,uuid,text,text,timestamptz) from public, anon, authenticated;
revoke all on function public.workflow_update_transfer(uuid,text,text) from public, anon, authenticated;
revoke all on function public.workflow_apply_deadline(uuid,uuid,timestamptz,text) from public, anon, authenticated;
revoke all on function public.workflow_admin_set_user_role(uuid,text,boolean,text) from public, anon, authenticated;
revoke all on function public.workflow_create_task(uuid,uuid,text,text,text,timestamptz) from public, anon, authenticated;
revoke all on function public.workflow_update_task(uuid,text,text) from public, anon, authenticated;
revoke all on function public.workflow_admin_create_deadline_policy(text,text,integer) from public, anon, authenticated;
revoke all on function public.workflow_admin_deactivate_deadline_policy(uuid,text) from public, anon, authenticated;
revoke all on function public.workflow_create_public_update(uuid,text) from public, anon, authenticated;
revoke all on function public.workflow_publish_public_update(uuid) from public, anon, authenticated;
revoke all on function public.workflow_unpublish_public_update(uuid,text) from public, anon, authenticated;
revoke all on function public.lookup_report_public_updates(text,text) from public, anon, authenticated;
revoke all on function public.workflow_create_related_report(uuid,text,text,text,text) from public, anon, authenticated;

-- Revoke direct access to internal workflow implementations as well.
revoke all on function ninh_xa_internal.workflow_classify_legacy_report(uuid,text,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_assign_report(uuid,uuid,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_submit_outcome(uuid,text,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_review_outcome(uuid,uuid,text,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_approve_closure(uuid,uuid,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_reopen_report(uuid,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_create_transfer(uuid,uuid,text,text,timestamptz) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_update_transfer(uuid,text,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_apply_deadline(uuid,uuid,timestamptz,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_admin_set_user_role(uuid,text,boolean,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_create_task(uuid,uuid,text,text,text,timestamptz) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_update_task(uuid,text,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_admin_create_deadline_policy(text,text,integer) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_admin_deactivate_deadline_policy(uuid,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_create_public_update(uuid,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_publish_public_update(uuid) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_unpublish_public_update(uuid,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.workflow_create_related_report(uuid,text,text,text,text) from public, anon, authenticated;
revoke all on function ninh_xa_internal.lookup_report_public_updates(text,text) from public, anon, authenticated;

commit;

-- Verification: all new workflow RPCs should now be non-executable by browser roles.
-- Keep this as a separate read-only check after the transaction:
-- select p.proname, has_function_privilege('anon',p.oid,'EXECUTE') as anon_exec,
--        has_function_privilege('authenticated',p.oid,'EXECUTE') as auth_exec
-- from pg_proc p join pg_namespace n on n.oid=p.pronamespace
-- where n.nspname='public' and (p.proname like 'workflow_%' or p.proname='lookup_report_public_updates');
