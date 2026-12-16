-- 0119: one overdue rule everywhere (owner, 16 Dec 2026).
-- Bug: DW-2870 was 2 days past its visit time but the dashboard said "Overdue visits: 0". The shared rule
-- private.overdue_visits() left out a job the stuck sweep had already flagged ("scheduled, not started"), and also jobs with a
-- pending cancellation request or an open report, so the tile, the filtered list and the job page disagreed.
-- Now the rule is the plain time rule the job page already uses: status scheduled (so not started), agreed start more than
-- 2 hours ago, any date. The dashboard tile, Today's operations, Needs attention and admin_jobs_list(p_stage => 'overdue')
-- all read it, so the tile count equals the list count.
-- Needs attention shows a job that is overdue AND flagged stuck once, as overdue (the stuck item and the total skip it).
-- Needs attention lists each job once: an overdue job with a pending cancellation request or an open report stays under that
-- item (as before), but the tile, Today's operations and the filtered Jobs list count it.
-- Same signatures and grants. Additive: no data is changed.

create or replace function private.overdue_visits()
returns table (job_id uuid, overdue_since timestamptz)
language sql stable security definer set search_path = ''
as $$
  select j.id, j.scheduled_start + interval '2 hours'
    from public.jobs j
   where j.status = 'scheduled'
     and j.started_at is null
     and j.scheduled_start is not null
     and j.scheduled_start + interval '2 hours' < now();
$$;

-- admin_dashboard: identical to 20261209110000 except the stuck item and the overdue item in Needs attention and attention_total
-- (marked "listed once, as overdue" and "already listed as that").
create or replace function public.admin_dashboard(p_range text default 'today')
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_today timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi';
  v_tomorrow timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi') + interval '1 day') at time zone 'Asia/Karachi';
  v_from timestamptz;
  v_to timestamptz := 'infinity';
  v_local timestamp := now() at time zone 'Asia/Karachi';
  v_f date;
  v_t date;
  v_out jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  -- A period is the half-open window [v_from, v_to). Today and the rolling periods stay open at the end (v_to = infinity), exactly as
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
    v_from := v_f::timestamp at time zone 'Asia/Karachi';
    v_to := (v_t + 1)::timestamp at time zone 'Asia/Karachi';
  else
    v_from := case coalesce(p_range, 'today')
                when 'today' then v_today
                when '7d' then now() - interval '7 days'
                when '30d' then now() - interval '30 days'
                when '90d' then now() - interval '90 days'
                when 'yesterday' then (date_trunc('day', v_local) - interval '1 day') at time zone 'Asia/Karachi'
                when 'this_month' then date_trunc('month', v_local) at time zone 'Asia/Karachi'
                when 'prev_month' then (date_trunc('month', v_local) - interval '1 month') at time zone 'Asia/Karachi'
              end;
    if p_range = 'yesterday' then
      v_to := v_today;
    elsif p_range = 'prev_month' then
      v_to := date_trunc('month', v_local) at time zone 'Asia/Karachi';
    end if;
  end if;
  if v_from is null then
    raise exception 'unknown period' using errcode = '22023';
  end if;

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
