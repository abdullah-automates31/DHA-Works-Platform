-- 0099: closure information and complaints about the worker (worker-app audit items 2, 3, 4 and 5, 5 Dec 2026).
--
-- A. worker_jobs (the view the worker app reads) gains closure columns, appended after my_quote_revision:
--      closure_kind    'cancelled' | 'expired' | 'closed_no_visit' (null for a job that is not closed)
--      closed_at       when it closed (the closing event; the job's last update when an old row has no event)
--      closure_reason  what DHA staff wrote when they cancelled the job, ONLY for the worker the job was assigned to
--      closed_by_staff true when staff cancelled it (the staff member is never named)
--      closure_detail  hours the open job was live before it expired, or the days set for closing a job nobody visited
--    A job that was cancelled after this worker was assigned is now readable by that worker (it used to disappear from the list
--    because cancelled jobs were filtered out for everybody), so the worker can open it and see why it closed. Only the closure
--    information and the plain job facts are returned: the customer's name, phone, plot, floor and lane, the description and the voice
--    note stay hidden once a job is cancelled, exactly as the old rule intended (tests schedule_and_hidden_jobs and worker_audit_items). A job cancelled before
--    anyone was assigned stays hidden, as before. Workers cannot write any of this (the view is read-only; the tables have no write grant).
-- B. public.my_reports_about_me(): complaints filed against the calling worker, with the privacy rules of the existing my_reports:
--      shown: code, category, the job's code and title, status, outcome, dates, and the text staff wrote for the worker when they warned
--      or suspended (reports.action_reason); NEVER shown: who reported, what they wrote, photos, notes, calls, who is assigned.
--      A complaint that staff have not opened yet (status 'new') is not shown: a worker is not told about a safety report before DHA has
--      looked at it. Needs the owner's approval before it ships (see the audit report).
-- C. A trigger tells the worker when a complaint about them moves to 'under review' and when it closes with no action. A warning already
--    sends report_warning and a suspension account_suspended, so those two outcomes send nothing extra. Once per step (checked on the
--    complaint code). The types start with report_, so the worker's "report updates" switch controls them.

-- A ---------------------------------------------------------------------------------------------------------------------------
create or replace view public.worker_jobs with (security_invoker = false) as
select j.id, j.code,
  case when rj.hidden then 'open'::public.job_status else j.status end as status,
  j.title,
  case when rj.hidden or j.status = 'cancelled' then null else j.description end as description,
  j.category_id, c.name as category_name,
  j.phase,
  case when rj.hidden or j.status = 'cancelled' then null else j.lane end as lane,
  j.urgency,
  case when rj.hidden or j.status = 'cancelled' then null else j.voice_note_path end as voice_note_path,
  j.posted_at,
  case when rj.hidden then null else j.scheduled_start end as scheduled_start,
  case when rj.hidden then null else j.scheduled_end end as scheduled_end,
  case when rj.hidden then null else j.started_at end as started_at,
  case when rj.hidden then null else j.completed_at end as completed_at,
  case when rj.hidden then null else j.stuck_since end as stuck_since,
  case when rj.hidden then null else j.under_review_reason end as under_review_reason,
  (j.accepted_worker_id = (select auth.uid())) as is_mine,
  mq.id as my_quote_id, mq.status as my_quote_status, mq.total as my_quote_total,
  case when j.accepted_worker_id = (select auth.uid()) and j.status <> 'cancelled' then rp.full_name end as resident_name,
  case when j.accepted_worker_id = (select auth.uid()) and j.status <> 'cancelled' then jp.resident_phone end as resident_phone,
  case when j.accepted_worker_id = (select auth.uid()) and j.status <> 'cancelled' then jp.plot_no end as plot_no,
  case when j.accepted_worker_id = (select auth.uid()) and j.status <> 'cancelled' then jp.floor end as floor,
  (not rj.hidden and exists (select 1 from public.cancellation_requests r where r.job_id = j.id and r.status = 'pending')) as cancellation_pending,
  case when rj.hidden then null else j.preferred_date end as preferred_date,
  case when rj.hidden then null else j.window_from end as window_from,
  case when rj.hidden then null else j.window_to end as window_to,
  (j.accepted_worker_id = (select auth.uid())
    and exists (select 1 from public.cash_records cr where cr.job_id = j.id and cr.worker_amount is not null)) as cash_recorded,
  mq.revision as my_quote_revision,
  -- 0099: why and when the job closed
  case when rj.hidden then null
       when j.status = 'cancelled' then 'cancelled'
       when j.status = 'expired' then case when ce.event_type = 'closed_no_visit' then 'closed_no_visit' else 'expired' end
  end as closure_kind,
  case when rj.hidden or j.status not in ('cancelled', 'expired') then null else coalesce(ce.created_at, j.updated_at) end as closed_at,
  case when j.status = 'cancelled' and not rj.hidden and j.accepted_worker_id = (select auth.uid()) then j.cancel_reason end as closure_reason,
  coalesce(ce.event_type = 'cancelled_by_staff', false) as closed_by_staff,
  case when ce.event_type = 'closed_no_visit' then nullif(ce.payload ->> 'days', '')::integer
       when j.status = 'expired' and not rj.hidden then round(extract(epoch from (coalesce(ce.created_at, j.updated_at) - j.posted_at)) / 3600)::integer
  end as closure_detail
from public.jobs j
join public.categories c on c.id = j.category_id
left join lateral (
  select q.id, q.status, q.total, q.revision from public.quotes q
  where q.job_id = j.id and q.worker_id = (select auth.uid()) order by q.created_at desc limit 1
) mq on true
cross join lateral (select public.worker_is_rejected_on(j.id) as hidden) rj
left join public.job_private jp on jp.job_id = j.id and j.accepted_worker_id = (select auth.uid())
left join public.profiles rp on rp.id = j.resident_id and j.accepted_worker_id = (select auth.uid())
left join lateral (
  select e.event_type, e.created_at, e.payload
    from public.job_events e
   where e.job_id = j.id and j.status in ('cancelled', 'expired') and not rj.hidden
     and e.event_type in ('cancelled_by_staff', 'cancelled', 'expired', 'closed_no_visit')
   order by e.created_at desc, e.id desc
   limit 1
) ce on true
where (j.status <> 'cancelled' or rj.hidden or j.accepted_worker_id = (select auth.uid()))
  and j.id in (
    select x.id from public.jobs x where x.accepted_worker_id = (select auth.uid())
    union
    select q2.job_id from public.quotes q2 where q2.worker_id = (select auth.uid())
    union
    select i2.job_id from public.job_interests i2 where i2.worker_id = (select auth.uid())
  )
  and (j.accepted_worker_id = (select auth.uid())
       or mq.id is not null
       or exists (select 1 from public.job_interests i where i.job_id = j.id and i.worker_id = (select auth.uid())));

-- B ---------------------------------------------------------------------------------------------------------------------------
create function public.my_reports_about_me(p_limit integer default 20, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid and p.role = 'worker') then
    raise exception 'not available' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'total', (select count(*) from public.reports r where r.against_id = v_uid and r.status in ('in_review', 'resolved')),
    'rows', coalesce((
      select jsonb_agg(x.row order by x.created_at desc, x.id)
      from (
        select r.id, r.created_at, jsonb_build_object(
          'id', r.id,
          'code', r.code,
          'kind', r.kind,
          'status', case r.status when 'in_review' then 'under_review' else 'resolved' end,
          'outcome', case when r.status = 'resolved' then case r.action when 'warning' then 'warning' when 'suspend' then 'suspended' else 'no_action' end end,
          -- only what staff wrote for the worker; the note of a "no action" decision is staff-internal and is never returned
          'staff_message', case when r.status = 'resolved' and r.action in ('warning', 'suspend') then r.action_reason end,
          'job_code', j.code,
          'job_title', j.title,
          'system_generated', r.system_generated,
          'created_at', r.created_at,
          'updated_at', r.updated_at,
          'resolved_at', r.resolved_at) as row
        from public.reports r
        join public.jobs j on j.id = r.job_id
        where r.against_id = v_uid and r.status in ('in_review', 'resolved')
        order by r.created_at desc, r.id
        limit v_limit offset v_offset
      ) x), '[]'::jsonb));
end;
$$;
revoke all on function public.my_reports_about_me(integer, integer) from public, anon;
grant execute on function public.my_reports_about_me(integer, integer) to authenticated;

-- C ---------------------------------------------------------------------------------------------------------------------------
create function private.report_about_notices() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_type text;
begin
  if not exists (select 1 from public.profiles p where p.id = new.against_id and p.role = 'worker') then
    return null;
  end if;
  if new.status = 'in_review' then
    v_type := 'report_about_review';
  elsif new.status = 'resolved' and new.action = 'no_action' then
    v_type := 'report_about_closed';
  else
    return null;
  end if;
  if not exists (select 1 from public.notifications n
                  where n.user_id = new.against_id and n.type = v_type and n.payload ->> 'code' = new.code) then
    perform private.notify(new.against_id, v_type, null, jsonb_build_object('code', new.code));
  end if;
  return null;
end;
$$;
create trigger reports_about_notices after update of status on public.reports
  for each row when (old.status is distinct from new.status) execute function private.report_about_notices();
