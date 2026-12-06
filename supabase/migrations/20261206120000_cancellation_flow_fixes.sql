-- Migration 0108 (6 Dec 2026): cancellation flow check. (1) the five read views run with the owner's rights again, as every earlier migration declares.
--
-- Found while checking the cancellation flow end to end: on hosted DEV all five views (categories_with_counts, resident_jobs,
-- resident_quotes, worker_feed, worker_jobs) had security_invoker = on, although migrations 0010 to 0099 create them with
-- security_invoker = false (hosted TEST had false). With invoker rights the table policies apply to the caller, and the
-- assigned worker cannot read a job that was cancelled: worker_jobs showed 0 cancelled jobs for a worker who has several, so the
-- "Job cancelled" notice opened a screen that could not load the job and the closure card (why and when, migration 0099) never
-- appeared. The views are owner-run on purpose: each filters on auth.uid() itself (docs/SECURITY.md, "Owner-run views").
--
-- Nothing else changes: same columns, same filters, same grants. Running this twice is harmless.

alter view public.categories_with_counts set (security_invoker = false);
alter view public.resident_jobs set (security_invoker = false);
alter view public.resident_quotes set (security_invoker = false);
alter view public.worker_feed set (security_invoker = false);
alter view public.worker_jobs set (security_invoker = false);

-- Second part (same cancellation check): the staff list of cancellation requests sorted every status oldest first, so on the
-- "All requests" tab the newest decisions sat on the last page. Waiting requests stay first and oldest first (the one that has
-- waited longest on top); decided requests now come newest decision first. Same signature, same result shape, same grants.
create or replace function public.admin_cancellations_list(p_status text default 'pending', p_limit integer default 25, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total integer;
  v_rows jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_status is null or p_status not in ('pending', 'approved', 'declined', 'withdrawn', 'all') then
    raise exception 'status must be pending, approved, declined, withdrawn or all';
  end if;
  with m as (
    select x.id, x.status, x.requester_role, x.reason_code, x.details, x.created_at, x.decided_at, x.decision_note,
           j.id as job_id, j.code as job_code, j.title as job_title, j.status as job_status, j.phase,
           rp.full_name as requester_name,
           (x.status = 'pending') as is_pending,
           case when x.status = 'pending' then x.created_at end as waiting_since,
           coalesce(x.decided_at, x.created_at) as last_change
      from public.cancellation_requests x
      join public.jobs j on j.id = x.job_id
      join public.profiles rp on rp.id = x.requester_id
     where p_status = 'all' or x.status::text = p_status
  ), pg as (
    select * from m order by is_pending desc, waiting_since asc, last_change desc, id limit v_limit offset v_offset
  )
  select (select count(*) from m),
         coalesce(jsonb_agg(jsonb_build_object(
           'id', pg.id, 'status', pg.status, 'requester_role', pg.requester_role, 'requester_name', pg.requester_name,
           'reason_code', pg.reason_code, 'details', pg.details, 'created_at', pg.created_at, 'decided_at', pg.decided_at,
           'decision_note', pg.decision_note, 'job_id', pg.job_id, 'job_code', pg.job_code, 'job_title', pg.job_title,
           'job_status', pg.job_status, 'phase', pg.phase)
           order by pg.is_pending desc, pg.waiting_since asc, pg.last_change desc, pg.id), '[]'::jsonb)
    into v_total, v_rows
    from pg;
  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$$;
