-- 0120: the sidebar badges in one call (owner, 16 Dec 2026).
-- Before: every portal page made seven calls for the sidebar (the admin's name, worker and resident verification counts,
-- report counts, request counts, dues counts and job counts), and the Dues badge also ran the per-worker dues ledger for
-- every worker (private.dues_workers) to count overdue workers.
-- Now one staff-only function returns every badge, each counted exactly like the page it links to:
--   workers / residents  = applications waiting for review (verification_status 'pending'; the Pending tab)
--   cancellations        = pending cancellation requests (the Waiting list)
--   reports              = reports not resolved (the Open tab); unsafe_open = the open "I feel unsafe" ones (the badge turns
--                          red only when this is above 0; before it was red for any open report)
--   requests             = open worker requests (the Open tab)
--   dues                 = payments waiting for staff to check (the brief: "payments to check"; overdue workers are no longer
--                          added in; they stay on the Dues page)
-- Read-only, no data is changed. Same refusal as every admin function: not available unless public.is_admin().

create or replace function public.admin_nav_counts()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'name', (select p.full_name from public.profiles p where p.id = (select auth.uid())),
    'workers', (select count(*) from public.profiles where role = 'worker' and verification_status = 'pending'),
    'residents', (select count(*) from public.profiles where role = 'resident' and verification_status = 'pending'),
    'cancellations', (select count(*) from public.cancellation_requests where status = 'pending'),
    'reports', (select count(*) from public.reports where status <> 'resolved'),
    'unsafe_open', (select count(*) from public.reports where status <> 'resolved' and kind = 'unsafe'),
    'requests', (select count(*) from public.worker_requests where status = 'open'),
    'dues', (select count(*) from public.dues_payments where status = 'pending')
  );
end;
$$;

revoke all on function public.admin_nav_counts() from public, anon;
grant execute on function public.admin_nav_counts() to authenticated;
