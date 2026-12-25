-- Allow authorized administrators to record the receiving authority when transferring a report.
-- The existing restrictive RLS policy still limits updates to approved administrators.
grant update (transfer_agency) on public.reports to authenticated;
