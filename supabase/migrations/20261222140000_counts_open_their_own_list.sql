-- Migration 0135: three admin portal counts open exactly the list they count.
--
-- Why (owner, 22 Dec 2026, read-only check on DEV):
--   1. "See all jobs" on a person's page searched the Jobs list by NAME, so it also listed the jobs of people with the same or a similar name
--      (a resident with no jobs got 62). admin_jobs_list(p_person => id) lists the jobs of that one person: posted by them, or given to them.
--   2. The dashboard card "Jobs posted" opened ALL jobs for every period except today (66 counted, 142 listed).
--      admin_jobs_list(p_posted => period) takes the dashboard's own period names and lists the jobs that card counts.
--   3. The Dues tab "Payments waiting" counted payments above a list of workers. admin_dues_counts() also returns pending_workers.
--
-- One definition of a period: the block that worked out the start and end (Asia/Karachi) moved, unchanged, from admin_dashboard into
-- private.dashboard_window(), and both functions call it. The card and the list cannot drift apart.
--
-- Read-only, staff only (is_admin()). admin_jobs_list gets two new parameters at the end, so its old signature is dropped first (two versions with
-- defaults would be ambiguous); the portal calls it by parameter name, so the portal that is live today keeps working.

-- 1. The period -------------------------------------------------------------------------------------------------------------
create function private.dashboard_window(p_range text, out starts_at timestamptz, out ends_at timestamptz)
language plpgsql stable set search_path = ''
as $$
declare
  v_today timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi';
  v_local timestamp := now() at time zone 'Asia/Karachi';
  v_f date;
  v_t date;
begin
  ends_at := 'infinity';
  -- A period is the half-open window [starts_at, ends_at). Today and the rolling periods stay open at the end (ends_at = infinity), exactly as
  -- before 0103. The new periods are Karachi calendar periods (Asia/Karachi has no daylight saving, so a day is always 24 hours).
  if p_range ~ '^custom:[0-9]{4}-[0-9]{2}-[0-9]{2}:[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    begin
      v_f := split_part(p_range, ':', 2)::date;
      v_t := split_part(p_range, ':', 3)::date;
    exception when others then
      raise exception 'unknown period' using errcode = '22023';
    end;
    if v_f > v_t then
      raise exception 'the start date is after the end date' using errcode = '22023';
    end if;
    if v_f < date '2020-01-01' or v_t > date '2100-01-01' or v_t - v_f > 365 then
      raise exception 'choose at most one year, from 2020' using errcode = '22023';
    end if;
    starts_at := v_f::timestamp at time zone 'Asia/Karachi';
    ends_at := (v_t + 1)::timestamp at time zone 'Asia/Karachi';
  else
    starts_at := case coalesce(p_range, 'today')
                when 'today' then v_today
                when '7d' then now() - interval '7 days'
                when '30d' then now() - interval '30 days'
                when '90d' then now() - interval '90 days'
                when 'yesterday' then (date_trunc('day', v_local) - interval '1 day') at time zone 'Asia/Karachi'
                when 'this_month' then date_trunc('month', v_local) at time zone 'Asia/Karachi'
                when 'prev_month' then (date_trunc('month', v_local) - interval '1 month') at time zone 'Asia/Karachi'
              end;
    if p_range = 'yesterday' then
      ends_at := v_today;
    elsif p_range = 'prev_month' then
      ends_at := date_trunc('month', v_local) at time zone 'Asia/Karachi';
    end if;
  end if;
  if starts_at is null then
    raise exception 'unknown period' using errcode = '22023';
  end if;
end;
$$;
revoke all on function private.dashboard_window(text) from public, anon, authenticated;

-- 2. The dashboard: only the block above moved out; every figure is as before ---------------------------------------------------
create or replace function public.admin_dashboard(p_range text default 'today')
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_today timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi';
  v_tomorrow timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi') + interval '1 day') at time zone 'Asia/Karachi';
  v_from timestamptz;
  v_to timestamptz;
  v_out jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  -- the one definition of a period (0135), shared with the Jobs list
  select w.starts_at, w.ends_at into v_from, v_to from private.dashboard_window(p_range) w;

  select jsonb_build_object(
    'range', coalesce(p_range, 'today'),
    'from', v_from,
    'to', case when v_to = 'infinity' then null else v_to end,
    'workers_pending', (select jsonb_build_object('count', count(*), 'oldest_since', min(coalesce(verification_updated_at, created_at)))
                          from public.profiles where role = 'worker' and verification_status = 'pending'),
    'residents_pending', (select jsonb_build_object('count', count(*), 'oldest_since', min(coalesce(verification_updated_at, created_at)))
                            from public.profiles where role = 'resident' and verification_status = 'pending'),
    'reports_open', (select jsonb_build_object('count', count(*),
                                               'unsafe', count(*) filter (where kind = 'unsafe'),
                                               'high', count(*) filter (where kind = 'poor_work'))
                       from public.reports where status <> 'resolved'),
    'jobs_today', (select jsonb_build_object(
                     'count', count(*) filter (where posted_at >= v_today and status <> 'draft'),
                     'in_progress', count(*) filter (where status = 'in_progress'))
                     from public.jobs),
    'stages', (select jsonb_build_object(
                 'open', count(*) filter (where status in ('open', 'interested', 'quoted')),
                 'scheduled', count(*) filter (where status in ('accepted', 'scheduled')),
                 'in_progress', count(*) filter (where status = 'in_progress'),
                 'completed', count(*) filter (where status = 'completed'),
                 'cash_collected', count(*) filter (where status in ('cash_collected', 'reviewed')),
                 'disputed', count(*) filter (where status = 'disputed'),
                 'cancelled', count(*) filter (where status = 'cancelled'),
                 'expired', count(*) filter (where status = 'expired'))
                 from public.jobs),
    'period', jsonb_build_object(
      'jobs_posted', (select count(*) from public.jobs where status <> 'draft' and posted_at >= v_from and posted_at < v_to),
      'jobs_completed', (select count(*) from public.jobs where completed_at >= v_from and completed_at < v_to),
      'workers_registered', (select count(*) from public.profiles where role = 'worker' and created_at >= v_from and created_at < v_to),
      'residents_registered', (select count(*) from public.profiles where role = 'resident' and created_at >= v_from and created_at < v_to),
      'reports_filed', (select count(*) from public.reports where created_at >= v_from and created_at < v_to),
      'reports_resolved', (select count(*) from public.reports where resolved_at >= v_from and resolved_at < v_to)),
    -- Karachi calendar day, never the chosen period
    'today_ops', jsonb_build_object(
      'scheduled_today', (select count(*) from public.jobs where status = 'scheduled' and scheduled_start >= v_today and scheduled_start < v_tomorrow),
      'in_progress', (select count(*) from public.jobs where status = 'in_progress'),
      'completed_today', (select count(*) from public.jobs where completed_at >= v_today and completed_at < v_tomorrow),
      'overdue', (select count(*) from private.overdue_visits()),
      'upcoming_total', (select count(*) from public.jobs where status = 'scheduled' and scheduled_start >= now()),
      'upcoming', (select coalesce(jsonb_agg(jsonb_build_object(
                                'id', u.id, 'code', u.code, 'title', u.title, 'category', c.name,
                                'worker_name', wp.full_name, 'resident_name', rp.full_name,
                                'start', u.scheduled_start, 'status', u.status)
                              order by u.scheduled_start, u.id), '[]'::jsonb)
                     from (select j.id, j.code, j.title, j.category_id, j.resident_id, j.accepted_worker_id, j.scheduled_start, j.status
                             from public.jobs j
                            where j.status = 'scheduled' and j.scheduled_start >= now()
                            order by j.scheduled_start, j.id
                            limit 8) u
                     join public.categories c on c.id = u.category_id
                     left join public.profiles rp on rp.id = u.resident_id
                     left join public.profiles wp on wp.id = u.accepted_worker_id)),
    -- DHA's own fee only; the cash a worker collects from a resident is never read here
    'fees', private.dashboard_fees(),
    'attention', (select coalesce(jsonb_agg(to_jsonb(a) - 'rank' order by a.rank, a.since, a.id), '[]'::jsonb)
                    from (
                      select * from (
                        -- reports: unsafe = urgent, poor work = high, the rest = normal
                        select r.id::text as id,
                               case when r.kind = 'unsafe' then 'unsafe' else 'report' end as kind,
                               case r.kind when 'unsafe' then 0 when 'poor_work' then 1 else 2 end as rank,
                               case r.kind when 'unsafe' then 'urgent' when 'poor_work' then 'high' else 'normal' end as priority,
                               r.code as ref,
                               r.code || ' · ' || replace(r.kind::text, '_', ' ') as title,
                               j.code || ' · ' || j.title || ' · Phase ' || j.phase as detail,
                               coalesce(rp.full_name, 'Someone') || ' about ' || coalesce(ap.full_name, 'someone') as person,
                               case r.status when 'new' then 'New' else 'In review' end as status,
                               r.created_at as since
                          from public.reports r
                          join public.jobs j on j.id = r.job_id
                          left join public.profiles rp on rp.id = r.reporter_id
                          left join public.profiles ap on ap.id = r.against_id
                         where r.status <> 'resolved'
                        union all
                        -- a suspended worker who still holds a booked or running job
                        select j.id::text, 'suspended_active', 1, 'high', j.code,
                               coalesce(w.full_name, 'A worker') || ' is suspended but still has ' || j.code,
                               j.title || ' · Phase ' || j.phase,
                               coalesce(w.full_name, 'Worker') || ' · for ' || coalesce(rp.full_name, 'a resident'),
                               case j.status when 'in_progress' then 'In progress' else 'Scheduled' end,
                               coalesce(w.suspended_at, j.updated_at)
                          from public.jobs j
                          join public.profiles w on w.id = j.accepted_worker_id
                          left join public.profiles rp on rp.id = j.resident_id
                         where w.account_status = 'suspended' and j.status in ('accepted', 'scheduled', 'in_progress')
                        union all
                        select j.id::text, 'stuck', 2, 'normal', j.code,
                               j.code || ' looks stuck',
                               j.title || ' · ' || coalesce(j.stuck_reason, 'no update'),
                               coalesce(rp.full_name, 'Resident') || coalesce(' · ' || w.full_name, ''),
                               case j.status when 'in_progress' then 'In progress' when 'completed' then 'Completed' else 'Scheduled' end,
                               j.stuck_since
                          from public.jobs j
                          left join public.profiles rp on rp.id = j.resident_id
                          left join public.profiles w on w.id = j.accepted_worker_id
                         where j.stuck_since is not null and j.status in ('scheduled', 'in_progress', 'completed')
                           and not exists (select 1 from private.overdue_visits() o where o.job_id = j.id) -- listed once, as overdue
                        union all
                        -- a scheduled visit more than 2 hours past its agreed time (see private.overdue_visits)
                        select j.id::text, 'overdue', 2, 'normal', j.code,
                               j.code || ' is overdue',
                               j.title || ' · Phase ' || j.phase,
                               coalesce(w.full_name, 'Worker') || ' · for ' || coalesce(rp.full_name, 'a resident'),
                               'Scheduled',
                               o.overdue_since
                          from private.overdue_visits() o
                          join public.jobs j on j.id = o.job_id
                          left join public.profiles rp on rp.id = j.resident_id
                          left join public.profiles w on w.id = j.accepted_worker_id
                         where not exists (select 1 from public.cancellation_requests c where c.job_id = o.job_id and c.status = 'pending')
                           and not exists (select 1 from public.reports r where r.job_id = o.job_id and r.status <> 'resolved') -- already listed as that
                        union all
                        select c.id::text, 'cancellation', 2, 'normal', j.code,
                               'Cancellation requested for ' || j.code,
                               j.title || ' · ' || replace(c.reason_code::text, '_', ' '),
                               coalesce(q.full_name, 'Someone') || ' (' || c.requester_role::text || ')',
                               'Waiting for staff',
                               c.created_at
                          from public.cancellation_requests c
                          join public.jobs j on j.id = c.job_id
                          left join public.profiles q on q.id = c.requester_id
                         where c.status = 'pending'
                        union all
                        select p.id::text, p.role::text, 3, 'low', coalesce(p.full_name, 'An applicant'),
                               coalesce(p.full_name, 'An applicant') || ' is waiting for review',
                               initcap(p.role::text) || ' application',
                               initcap(p.role::text),
                               'Waiting',
                               coalesce(p.verification_updated_at, p.created_at)
                          from public.profiles p
                         where p.role in ('worker', 'resident') and p.verification_status = 'pending'
                      ) u
                      order by u.rank, u.since, u.id
                      limit 15
                    ) a),
    'attention_total', (select (select count(*) from public.reports where status <> 'resolved')
                             + (select count(*) from public.jobs j join public.profiles w on w.id = j.accepted_worker_id
                                 where w.account_status = 'suspended' and j.status in ('accepted', 'scheduled', 'in_progress'))
                             + (select count(*) from public.jobs j where j.stuck_since is not null and j.status in ('scheduled', 'in_progress', 'completed')
                                 and not exists (select 1 from private.overdue_visits() o where o.job_id = j.id))
                             + (select count(*) from private.overdue_visits() o
                                 where not exists (select 1 from public.cancellation_requests c where c.job_id = o.job_id and c.status = 'pending')
                           and not exists (select 1 from public.reports r where r.job_id = o.job_id and r.status <> 'resolved'))
                             + (select count(*) from public.cancellation_requests where status = 'pending')
                             + (select count(*) from public.profiles where role in ('worker', 'resident') and verification_status = 'pending')),
    'activity', (select coalesce(jsonb_agg(to_jsonb(e) order by e.at desc, e.ref), '[]'::jsonb)
                   from (
                     select * from (
                       select 'registered' as kind, p.role::text as link, p.id::text as link_id,
                              'New ' || p.role::text || ' registered' as text,
                              coalesce(p.full_name, 'No name yet') as ref, p.created_at as at
                         from public.profiles p
                        where p.role in ('worker', 'resident') and p.created_at >= v_from and p.created_at < v_to
                       union all
                       select 'verified', p.role::text, p.id::text,
                              initcap(p.role::text) || ' ' || case v.decision when 'approve' then 'approved'
                                                                              when 'ask_for_changes' then 'asked for changes'
                                                                              when 'visit_hq' then 'asked to visit HQ'
                                                                              else 'rejected' end,
                              coalesce(p.full_name, 'Applicant'), v.decided_at
                         from public.verification_decisions v
                         join public.profiles p on p.id = v.profile_id
                        where v.decided_at >= v_from and v.decided_at < v_to
                       union all
                       select case when e.event_type in ('cancellation_requested', 'cancelled', 'cancelled_by_staff', 'cancellation_declined') then 'cancellation' else 'job' end,
                              'job', j.id::text,
                              case e.event_type when 'posted' then 'Job posted'
                                                when 'cancellation_requested' then 'Cancellation requested, waiting for staff'
                                                when 'stuck' then 'Job flagged as stuck'
                                                when 'quote_accepted' then 'Quote accepted, job booked'
                                                when 'completed' then 'Job marked complete'
                                                when 'cancelled' then 'Job cancelled by the resident'
                                                when 'cancelled_by_staff' then 'Job cancelled by staff'
                                                else 'Cancellation request declined' end,
                              j.code || ' · ' || j.title, e.created_at
                         from public.job_events e
                         join public.jobs j on j.id = e.job_id
                        where e.created_at >= v_from and e.created_at < v_to
                          and e.event_type in ('posted', 'quote_accepted', 'completed', 'cancellation_requested', 'stuck', 'cancelled', 'cancelled_by_staff', 'cancellation_declined')
                       union all
                       select 'report', 'report', r.id::text,
                              'Report filed: ' || replace(r.kind::text, '_', ' '),
                              r.code || ' · ' || j.code, r.created_at
                         from public.reports r join public.jobs j on j.id = r.job_id
                        where r.created_at >= v_from and r.created_at < v_to
                       union all
                       select 'report', 'report', r.id::text,
                              'Report resolved' || case r.action when 'warning' then ' with a warning'
                                                                 when 'suspend' then ' and the account suspended'
                                                                 else '' end,
                              r.code || ' · ' || j.code, r.resolved_at
                         from public.reports r join public.jobs j on j.id = r.job_id
                        where r.resolved_at >= v_from and r.resolved_at < v_to
                       union all
                       select 'account', 'user', p.id::text,
                              initcap(p.role::text) || case a.action when 'account_suspended' then ' suspended' else ' reactivated' end,
                              coalesce(p.full_name, 'Account'), a.created_at
                         from public.audit_log a
                         join public.profiles p on p.id::text = a.record_id
                        where a.action in ('account_suspended', 'account_reactivated') and a.table_name = 'profiles'
                          and a.created_at >= v_from and a.created_at < v_to
                     ) x
                     order by x.at desc, x.ref
                     limit 20
                   ) e)
  ) into v_out;

  return v_out;
end;
$$;
revoke all on function public.admin_dashboard(text) from public, anon;
grant execute on function public.admin_dashboard(text) to authenticated;

-- 3. The Jobs list: p_person and p_posted ---------------------------------------------------------------------------------------
-- person: {id, name, role} for a known worker or resident; null without p_person, or when there is no such person (the list is then empty).
drop function public.admin_jobs_list(public.job_status, smallint, smallint, boolean, text, integer, integer, text);
create function public.admin_jobs_list(
  p_status public.job_status default null,
  p_phase smallint default null,
  p_category smallint default null,
  p_today boolean default false,
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0,
  p_stage text default null,
  p_person uuid default null,
  p_posted text default null
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_today timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi';
  v_stage public.job_status[];
  v_tomorrow timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi') + interval '1 day') at time zone 'Asia/Karachi';
  v_overdue boolean := coalesce(p_stage = 'overdue', false);
  v_sched_today boolean := coalesce(p_stage = 'scheduled_today', false);
  v_like text;
  v_from timestamptz;
  v_to timestamptz;
  v_person jsonb;
  v_total integer;
  v_rows jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  v_stage := case p_stage
               when 'open' then array['open', 'interested', 'quoted']::public.job_status[]
               when 'scheduled' then array['accepted', 'scheduled']::public.job_status[]
               when 'cash_collected' then array['cash_collected', 'reviewed']::public.job_status[]
             end;
  if p_stage is not null and v_stage is null and not v_overdue and not v_sched_today then
    raise exception 'unknown stage' using errcode = '22023';
  end if;
  if p_posted is not null then
    select w.starts_at, w.ends_at into v_from, v_to from private.dashboard_window(p_posted) w;
  end if;
  if p_person is not null then
    select jsonb_build_object('id', p.id, 'name', p.full_name, 'role', p.role) into v_person
      from public.profiles p where p.id = p_person and p.role in ('worker', 'resident');
  end if;
  v_like := private.like_pattern(p_search);

  with m as (
    select j.id, j.code, j.title, j.status, j.phase, j.updated_at, c.name as category,
           rp.full_name as resident_name, wp.full_name as worker_name,
           coalesce((select q.total from public.quotes q where q.id = j.accepted_quote_id),
                    (select q.total from public.quotes q where q.job_id = j.id and q.status = 'sent' order by q.created_at desc limit 1)) as quote_total,
           (select count(*) from public.reports r where r.job_id = j.id and r.status <> 'resolved') as open_reports,
           exists (select 1 from public.cancellation_requests x where x.job_id = j.id and x.status = 'pending') as cancel_pending,
           j.under_review_reason
      from public.jobs j
      join public.categories c on c.id = j.category_id
      join public.profiles rp on rp.id = j.resident_id
      left join public.profiles wp on wp.id = j.accepted_worker_id
     where j.status <> 'draft'
       and (p_status is null or j.status = p_status)
       and (v_stage is null or j.status = any (v_stage))
       and (not v_overdue or j.id in (select o.job_id from private.overdue_visits() o))
       and (not v_sched_today or (j.status = 'scheduled' and j.scheduled_start >= v_today and j.scheduled_start < v_tomorrow))
       and (p_person is null or j.resident_id = p_person or j.accepted_worker_id = p_person)
       and (p_posted is null or (j.posted_at >= v_from and j.posted_at < v_to))
       and (p_phase is null or j.phase = p_phase)
       and (p_category is null or j.category_id = p_category)
       and (not coalesce(p_today, false) or coalesce(j.posted_at, j.created_at) >= v_today)
       and (v_like is null or j.id in (
                    select s.id from public.jobs s where s.code ilike v_like
                    union select s.id from public.jobs s where s.title ilike v_like
                    union select s.id from public.jobs s join public.profiles p on p.id = s.resident_id where p.full_name ilike v_like
                    union select s.id from public.jobs s join public.profiles p on p.id = s.accepted_worker_id where p.full_name ilike v_like))
  ), pg as (
    select * from m order by updated_at desc, id limit v_limit offset v_offset
  )
  select (select count(*) from m),
         coalesce(jsonb_agg(jsonb_build_object(
           'id', pg.id, 'code', pg.code, 'title', pg.title, 'status', pg.status, 'phase', pg.phase, 'category', pg.category,
           'updated_at', pg.updated_at, 'resident_name', pg.resident_name, 'worker_name', pg.worker_name,
           'quote_total', pg.quote_total, 'open_reports', pg.open_reports, 'cancel_pending', pg.cancel_pending,
           'under_review_reason', pg.under_review_reason)
           order by pg.updated_at desc, pg.id), '[]'::jsonb)
    into v_total, v_rows
    from pg;

  return jsonb_build_object('total', v_total, 'rows', v_rows, 'person', v_person);
end;
$$;
revoke all on function public.admin_jobs_list(public.job_status, smallint, smallint, boolean, text, integer, integer, text, uuid, text) from public, anon;
grant execute on function public.admin_jobs_list(public.job_status, smallint, smallint, boolean, text, integer, integer, text, uuid, text) to authenticated;

-- 4. Dues counts: pending_workers -----------------------------------------------------------------------------------------------
create or replace function public.admin_dues_counts()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'pending', (select count(*) from public.dues_payments dp where dp.status = 'pending'),
    'pending_workers', (select count(distinct dp.worker_id) from public.dues_payments dp where dp.status = 'pending'),
    'overdue_workers', (select count(*) from private.dues_workers(null) w where w.overdue > 0));
end;
$$;
revoke all on function public.admin_dues_counts() from public, anon;
grant execute on function public.admin_dues_counts() to authenticated;
