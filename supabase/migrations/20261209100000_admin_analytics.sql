-- Migration 0111: Analytics and business reports for the admin portal (owner, 8 and 9 Dec 2026). The specification is
-- docs/ANALYTICS.md; every number here follows its definitions (sections 1 to 9). Read-only for everything except the
-- export audit row.
--
-- public.admin_analytics(p_section, p_range)   overview | jobs | money | quality | workers | residents | staff
-- public.admin_analytics_monthly(p_month)      the printable monthly report, 'YYYY-MM', with the month before it
-- public.admin_analytics_export(p_kind, p_range)  jobs | workers | residents | dues | payments | audit, at most 10,000 rows,
--                                                 10 exports per admin per hour, one audit row each, no phone, CNIC, email,
--                                                 address, plot, lane, OTP, token or file path
--
-- Rules kept here (docs/ANALYTICS.md section 1): verified staff only (is_admin(), 42501 otherwise); Karachi calendar
-- periods, half open [from, to); every bucket returned, zeros included; each number is dated by the date of the thing it
-- counts, never by updated_at or the current status; fees accrued, waived, collected and outstanding are never added
-- together; cancelled, expired without a booking, closed without a visit and late visits stay separate; medians and the
-- 90th percentile need at least 5 values. Job completion is read from jobs.completed_at, not job_events (the seed
-- scripts on DEV insert jobs without events; section 2). No table, index, rule or workflow change.

-- The window -------------------------------------------------------------------------------------------------------------
-- p_now is a parameter so the tests can pin "today"; the public functions pass now().
create function private.analytics_window(p_range text, p_now timestamptz)
returns table (w_from timestamptz, w_to timestamptz, p_from timestamptz, p_to timestamptz, grain text, day_from date, day_to date)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_today date := (p_now at time zone 'Asia/Karachi')::date;
  v_month date := date_trunc('month', (p_now at time zone 'Asia/Karachi'))::date;
  v_r text := coalesce(p_range, '30d');
  f date;
  t date;          -- exclusive
  pf date;
  pt date;
begin
  if v_r ~ '^custom:[0-9]{4}-[0-9]{2}-[0-9]{2}:[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    begin
      f := split_part(v_r, ':', 2)::date;
      t := split_part(v_r, ':', 3)::date + 1;
    exception when others then
      raise exception 'unknown period' using errcode = '22023';
    end;
    if f < date '2020-01-01' or t <= f or t - f > 731 then
      raise exception 'unknown period' using errcode = '22023';
    end if;
  elsif v_r = 'all' then
    f := date '2020-01-01';
    t := v_today + 1;
  else
    case v_r
      when 'today' then f := v_today; t := v_today + 1;
      when 'yesterday' then f := v_today - 1; t := v_today;
      when '7d' then f := v_today - 6; t := v_today + 1;
      when '30d' then f := v_today - 29; t := v_today + 1;
      when '90d' then f := v_today - 89; t := v_today + 1;
      when '6m' then f := date_trunc('week', v_today)::date - 25 * 7; t := v_today + 1;
      when '12m' then f := (v_month - interval '11 months')::date; t := v_today + 1;
      when '24m' then f := (v_month - interval '23 months')::date; t := v_today + 1;
      when 'this_month' then
        f := v_month; t := v_today + 1;
        -- the same days of the previous month (1 to 9 Dec against 1 to 9 Nov), never past its end
        pf := (v_month - interval '1 month')::date;
        pt := least(pf + (t - f), v_month);
      when 'prev_month' then
        f := (v_month - interval '1 month')::date; t := v_month;
        pf := (v_month - interval '2 months')::date; pt := f;
      else
        raise exception 'unknown period' using errcode = '22023';
    end case;
  end if;
  if pf is null then
    pt := f;
    pf := f - (t - f);
  end if;
  return query select f::timestamp at time zone 'Asia/Karachi', t::timestamp at time zone 'Asia/Karachi',
                      pf::timestamp at time zone 'Asia/Karachi', pt::timestamp at time zone 'Asia/Karachi',
                      case when t - f <= 31 then 'day' when t - f <= 190 then 'week' else 'month' end,
                      f, t - 1;
end;
$$;

-- Bucket starts (Karachi local) covering [f, t). Weeks start on Monday.
create function private.analytics_buckets(f timestamptz, t timestamptz, g text)
returns table (b timestamp)
language sql stable security definer set search_path = ''
as $$
  select generate_series(date_trunc(g, f at time zone 'Asia/Karachi'),
                         (t at time zone 'Asia/Karachi') - interval '1 microsecond',
                         ('1 ' || g)::interval);
$$;

-- n, median, 90th percentile and average of seconds; null figures below 5 values.
create function private.analytics_stats(p numeric[])
returns jsonb
language sql immutable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'n', count(x),
    'median', case when count(x) >= 5 then round((percentile_cont(0.5) within group (order by x))::numeric) end,
    'p90', case when count(x) >= 5 then round((percentile_cont(0.9) within group (order by x))::numeric) end,
    'avg', case when count(x) >= 5 then round(avg(x)) end)
  from unnest(p) x
  where x is not null;
$$;

-- Jobs (docs/ANALYTICS.md section 4) --------------------------------------------------------------------------------------
create function private.analytics_jobs(f timestamptz, t timestamptz)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with posted as (
    select j.id, j.status, j.category_id, j.phase, j.posted_at, j.started_at, j.completed_at, j.accepted_quote_id,
           exists (select 1 from public.job_events e where e.job_id = j.id and e.event_type = 'closed_no_visit') as no_visit,
           (select min(q.created_at) from public.quotes q where q.job_id = j.id) as first_quote
      from public.jobs j
     where j.status <> 'draft' and j.posted_at >= f and j.posted_at < t
  ),
  c as (
    select p.*,
           case when p.completed_at is not null then 'completed'
                when p.status = 'cancelled' then 'cancelled'
                when p.status = 'expired' and p.no_visit then 'closed_no_visit'
                when p.status = 'expired' then 'expired_unbooked'
                when p.status = 'disputed' then 'disputed'
                else 'active' end as outcome
      from posted p
  ),
  ev as (
    select e.event_type, count(distinct e.job_id) as n
      from public.job_events e
     where e.event_type in ('cancelled', 'cancelled_by_staff', 'expired', 'closed_no_visit')
       and e.created_at >= f and e.created_at < t
     group by e.event_type
  )
  select jsonb_build_object(
    'posted', (select count(*) from posted),
    'booked', (select count(*) from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
                where q.decided_at >= f and q.decided_at < t),
    'completed', (select count(*) from public.jobs j where j.completed_at >= f and j.completed_at < t),
    'paid', (select count(*) from public.cash_records cr where cr.worker_recorded_at >= f and cr.worker_recorded_at < t),
    'cancelled_resident', coalesce((select n from ev where event_type = 'cancelled'), 0),
    'cancelled_staff', coalesce((select n from ev where event_type = 'cancelled_by_staff'), 0),
    'expired_unbooked', coalesce((select n from ev where event_type = 'expired'), 0),
    'closed_no_visit', coalesce((select n from ev where event_type = 'closed_no_visit'), 0),
    'cohort', (select jsonb_build_object(
                 'completed', count(*) filter (where outcome = 'completed'),
                 'cancelled', count(*) filter (where outcome = 'cancelled'),
                 'closed_no_visit', count(*) filter (where outcome = 'closed_no_visit'),
                 'expired_unbooked', count(*) filter (where outcome = 'expired_unbooked'),
                 'disputed', count(*) filter (where outcome = 'disputed'),
                 'active', count(*) filter (where outcome = 'active'))
                 from c),
    'funnel', (select jsonb_build_object(
                 'posted', count(*),
                 'quoted', count(*) filter (where c.first_quote is not null),
                 'booked', count(*) filter (where c.accepted_quote_id is not null),
                 'started', count(*) filter (where c.started_at is not null),
                 'completed', count(*) filter (where c.completed_at is not null),
                 'paid', count(*) filter (where exists (select 1 from public.cash_records cr where cr.job_id = c.id and cr.worker_recorded_at is not null)),
                 'reviewed', count(*) filter (where exists (select 1 from public.reviews r where r.job_id = c.id and r.hidden_at is null)))
                 from c),
    'speed', jsonb_build_object(
      'first_quote', private.analytics_stats(array(select extract(epoch from c.first_quote - c.posted_at)::numeric from c where c.first_quote is not null)),
      'booking', private.analytics_stats(array(select extract(epoch from q.decided_at - c.posted_at)::numeric
                                                  from c join public.quotes q on q.id = c.accepted_quote_id where q.decided_at is not null)),
      'visit_to_completion', private.analytics_stats(array(select extract(epoch from c.completed_at - c.started_at)::numeric
                                                              from c where c.completed_at is not null and c.started_at is not null))),
    'by_category', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'posted', x.posted, 'completed', x.completed,
                                                                  'cancelled', x.cancelled, 'expired', x.expired)
                                              order by x.posted desc, x.name), '[]'::jsonb)
                      from (select cat.id, cat.name, count(c.id) as posted,
                                   count(c.id) filter (where c.outcome = 'completed') as completed,
                                   count(c.id) filter (where c.outcome = 'cancelled') as cancelled,
                                   count(c.id) filter (where c.outcome in ('expired_unbooked', 'closed_no_visit')) as expired
                              from public.categories cat left join c on c.category_id = cat.id
                             group by cat.id, cat.name) x),
    'by_phase', (select coalesce(jsonb_agg(jsonb_build_object('phase', x.phase, 'posted', x.posted, 'completed', x.completed,
                                                               'cancelled', x.cancelled, 'expired', x.expired)
                                           order by x.phase), '[]'::jsonb)
                   from (select s.phase, count(c.id) as posted,
                                count(c.id) filter (where c.outcome = 'completed') as completed,
                                count(c.id) filter (where c.outcome = 'cancelled') as cancelled,
                                count(c.id) filter (where c.outcome in ('expired_unbooked', 'closed_no_visit')) as expired
                           from public.service_areas s left join c on c.phase = s.phase
                          group by s.phase) x));
$$;

create function private.analytics_jobs_series(f timestamptz, t timestamptz, g text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('b', to_char(b.b, 'YYYY-MM-DD'), 'posted', coalesce(p.n, 0),
                                               'completed', coalesce(c.n, 0), 'cancelled', coalesce(x.n, 0))
                            order by b.b), '[]'::jsonb)
    from private.analytics_buckets(f, t, g) b
    left join (select date_trunc(g, j.posted_at at time zone 'Asia/Karachi') as k, count(*) as n from public.jobs j
                where j.status <> 'draft' and j.posted_at >= f and j.posted_at < t group by 1) p on p.k = b.b
    left join (select date_trunc(g, j.completed_at at time zone 'Asia/Karachi') as k, count(*) as n from public.jobs j
                where j.completed_at >= f and j.completed_at < t group by 1) c on c.k = b.b
    left join (select date_trunc(g, e.created_at at time zone 'Asia/Karachi') as k, count(distinct e.job_id) as n from public.job_events e
                where e.event_type in ('cancelled', 'cancelled_by_staff') and e.created_at >= f and e.created_at < t group by 1) x on x.k = b.b;
$$;

-- Money (section 5): the estimate and the DHA fee never share a total ---------------------------------------------------
create function private.analytics_money(f timestamptz, t timestamptz)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with acc as (
    select j.status, q.total from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
     where q.decided_at >= f and q.decided_at < t
  ),
  pay as (
    select dp.method, dp.status, dp.amount from public.dues_payments dp where dp.decided_at >= f and dp.decided_at < t
  )
  select jsonb_build_object(
    'accepted_value', (select coalesce(sum(total), 0) from acc),
    'accepted_value_cancelled', (select coalesce(sum(total), 0) from acc where status = 'cancelled'),
    'booked', (select count(*) from acc),
    'completed_value', (select coalesce(sum(q.total), 0) from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
                         where j.completed_at >= f and j.completed_at < t),
    'fees_accrued', (select coalesce(sum(wd.amount), 0) from public.worker_dues wd where wd.accrued_at >= f and wd.accrued_at < t),
    'fees_accrued_count', (select count(*) from public.worker_dues wd where wd.accrued_at >= f and wd.accrued_at < t),
    'fees_waived', (select coalesce(sum(wd.amount), 0) from public.worker_dues wd where wd.waived_at >= f and wd.waived_at < t),
    'fees_waived_count', (select count(*) from public.worker_dues wd where wd.waived_at >= f and wd.waived_at < t),
    'fees_collected', (select coalesce(sum(amount), 0) from pay where status = 'confirmed'),
    'fees_collected_count', (select count(*) from pay where status = 'confirmed'),
    'collected_by_method', (select coalesce(jsonb_object_agg(m.method, m.total), '{}'::jsonb)
                              from (select method, sum(amount) as total from pay where status = 'confirmed' group by method) m),
    'payments_rejected', (select count(*) from pay where status = 'rejected'),
    'payments_rejected_sum', (select coalesce(sum(amount), 0) from pay where status = 'rejected'));
$$;

create function private.analytics_money_series(f timestamptz, t timestamptz, g text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('b', to_char(b.b, 'YYYY-MM-DD'), 'accrued', coalesce(a.n, 0),
                                               'collected', coalesce(c.n, 0), 'waived', coalesce(w.n, 0), 'accepted_value', coalesce(v.n, 0))
                            order by b.b), '[]'::jsonb)
    from private.analytics_buckets(f, t, g) b
    left join (select date_trunc(g, wd.accrued_at at time zone 'Asia/Karachi') as k, sum(wd.amount) as n from public.worker_dues wd
                where wd.accrued_at >= f and wd.accrued_at < t group by 1) a on a.k = b.b
    left join (select date_trunc(g, dp.decided_at at time zone 'Asia/Karachi') as k, sum(dp.amount) as n from public.dues_payments dp
                where dp.status = 'confirmed' and dp.decided_at >= f and dp.decided_at < t group by 1) c on c.k = b.b
    left join (select date_trunc(g, wd.waived_at at time zone 'Asia/Karachi') as k, sum(wd.amount) as n from public.worker_dues wd
                where wd.waived_at >= f and wd.waived_at < t group by 1) w on w.k = b.b
    left join (select date_trunc(g, q.decided_at at time zone 'Asia/Karachi') as k, sum(q.total) as n
                 from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
                where q.decided_at >= f and q.decided_at < t group by 1) v on v.k = b.b;
$$;

-- Quality (section 6) -------------------------------------------------------------------------------------------------------
create function private.analytics_quality(f timestamptz, t timestamptz)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with rv as (
    select (r.behaviour + r.completeness + r.quality) / 3.0 as score, r.hire_again
      from public.reviews r where r.hidden_at is null and r.created_at >= f and r.created_at < t
  ),
  late as (
    select j.started_at, j.scheduled_start
      from public.jobs j
     where j.scheduled_start >= f and j.scheduled_start < t
       and j.scheduled_start + interval '2 hours' < now()
       and j.accepted_quote_id is not null
       and not (j.status = 'cancelled' and exists (select 1 from public.job_events e where e.job_id = j.id
                                                     and e.event_type in ('cancelled', 'cancelled_by_staff')
                                                     and e.created_at < j.scheduled_start + interval '2 hours'))
  )
  select jsonb_build_object(
    'reviews', (select count(*) from rv),
    'rating_avg', (select round(avg(score), 2) from rv),
    'hire_again', (select count(*) filter (where hire_again) from rv),
    'spread', (select jsonb_build_object('1', count(*) filter (where round(score) = 1), '2', count(*) filter (where round(score) = 2),
                                         '3', count(*) filter (where round(score) = 3), '4', count(*) filter (where round(score) = 4),
                                         '5', count(*) filter (where round(score) = 5)) from rv),
    'reports_filed', (select count(*) from public.reports r where r.created_at >= f and r.created_at < t),
    'reports_by_kind', (select coalesce(jsonb_object_agg(k.kind, k.n), '{}'::jsonb)
                          from (select r.kind::text as kind, count(*) as n from public.reports r
                                 where r.created_at >= f and r.created_at < t group by 1) k),
    'unsafe', (select count(*) from public.reports r where r.kind = 'unsafe' and r.created_at >= f and r.created_at < t),
    'no_show_reports', (select count(*) from public.reports r where r.kind = 'no_show' and r.created_at >= f and r.created_at < t),
    'reports_resolved', (select count(*) from public.reports r where r.resolved_at >= f and r.resolved_at < t),
    'resolved_by_action', (select coalesce(jsonb_object_agg(k.action, k.n), '{}'::jsonb)
                             from (select coalesce(r.action::text, 'none') as action, count(*) as n from public.reports r
                                    where r.resolved_at >= f and r.resolved_at < t group by 1) k),
    'resolve_time', private.analytics_stats(array(select extract(epoch from r.resolved_at - r.created_at)::numeric
                                                    from public.reports r where r.resolved_at >= f and r.resolved_at < t)),
    'late_started', (select count(*) from late where started_at is not null and started_at > scheduled_start + interval '2 hours'),
    'never_started', (select count(*) from late where started_at is null));
$$;

create function private.analytics_quality_series(f timestamptz, t timestamptz, g text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('b', to_char(b.b, 'YYYY-MM-DD'), 'reviews', coalesce(r.n, 0), 'rating_avg', r.a,
                                               'reports', coalesce(p.n, 0))
                            order by b.b), '[]'::jsonb)
    from private.analytics_buckets(f, t, g) b
    left join (select date_trunc(g, x.created_at at time zone 'Asia/Karachi') as k, count(*) as n,
                      round(avg((x.behaviour + x.completeness + x.quality) / 3.0), 2) as a
                 from public.reviews x where x.hidden_at is null and x.created_at >= f and x.created_at < t group by 1) r on r.k = b.b
    left join (select date_trunc(g, x.created_at at time zone 'Asia/Karachi') as k, count(*) as n
                 from public.reports x where x.created_at >= f and x.created_at < t group by 1) p on p.k = b.b;
$$;

-- Workers and residents (section 7) ---------------------------------------------------------------------------------------
create function private.analytics_people(f timestamptz, t timestamptz)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with first_approve as (
    select v.profile_id, min(v.decided_at) as at from public.verification_decisions v where v.decision = 'approve' group by 1
  ),
  first_submit as (
    select a.record_id, min(a.created_at) as at from public.audit_log a where a.action = 'submit_for_review' group by 1
  ),
  dec as (
    select p.role, v.decision from public.verification_decisions v join public.profiles p on p.id = v.profile_id
     where v.decided_at >= f and v.decided_at < t
  ),
  posters as (
    select distinct j.resident_id from public.jobs j where j.status <> 'draft' and j.posted_at >= f and j.posted_at < t
  )
  select jsonb_build_object(
    'workers_registered', (select count(*) from public.profiles p where p.role = 'worker' and p.created_at >= f and p.created_at < t),
    'residents_registered', (select count(*) from public.profiles p where p.role = 'resident' and p.created_at >= f and p.created_at < t),
    'workers_submitted', (select count(*) from first_submit s join public.profiles p on p.id::text = s.record_id
                           where p.role = 'worker' and s.at >= f and s.at < t),
    'residents_submitted', (select count(*) from first_submit s join public.profiles p on p.id::text = s.record_id
                             where p.role = 'resident' and s.at >= f and s.at < t),
    'workers_approved', (select count(*) from first_approve a join public.profiles p on p.id = a.profile_id
                          where p.role = 'worker' and a.at >= f and a.at < t),
    'residents_approved', (select count(*) from first_approve a join public.profiles p on p.id = a.profile_id
                            where p.role = 'resident' and a.at >= f and a.at < t),
    'worker_decisions', (select jsonb_build_object('approve', count(*) filter (where decision = 'approve'),
                                                   'reject', count(*) filter (where decision = 'reject'),
                                                   'ask_for_changes', count(*) filter (where decision = 'ask_for_changes'),
                                                   'visit_hq', count(*) filter (where decision = 'visit_hq'))
                           from dec where role = 'worker'),
    'resident_decisions', (select jsonb_build_object('approve', count(*) filter (where decision = 'approve'),
                                                     'reject', count(*) filter (where decision = 'reject'),
                                                     'ask_for_changes', count(*) filter (where decision = 'ask_for_changes'),
                                                     'visit_hq', count(*) filter (where decision = 'visit_hq'))
                             from dec where role = 'resident'),
    'workers_active', (select count(distinct q.worker_id) from public.quotes q where q.created_at >= f and q.created_at < t),
    'workers_completing', (select count(distinct j.accepted_worker_id) from public.jobs j where j.completed_at >= f and j.completed_at < t),
    'suspensions', (select count(*) from public.audit_log a where a.action = 'account_suspended' and a.table_name = 'profiles'
                     and a.created_at >= f and a.created_at < t),
    'posting_residents', (select count(*) from posters),
    'returning_residents', (select count(*) from posters x where exists (select 1 from public.jobs j where j.resident_id = x.resident_id
                                                                          and j.status <> 'draft' and j.posted_at < f)),
    'jobs_posted', (select count(*) from public.jobs j where j.status <> 'draft' and j.posted_at >= f and j.posted_at < t));
$$;

create function private.analytics_people_series(f timestamptz, t timestamptz, g text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with first_approve as (
    select v.profile_id, min(v.decided_at) as at from public.verification_decisions v where v.decision = 'approve' group by 1
  )
  select coalesce(jsonb_agg(jsonb_build_object('b', to_char(b.b, 'YYYY-MM-DD'), 'workers_registered', coalesce(w.n, 0),
                                               'residents_registered', coalesce(r.n, 0), 'workers_approved', coalesce(wa.n, 0),
                                               'residents_approved', coalesce(ra.n, 0))
                            order by b.b), '[]'::jsonb)
    from private.analytics_buckets(f, t, g) b
    left join (select date_trunc(g, p.created_at at time zone 'Asia/Karachi') as k, count(*) as n from public.profiles p
                where p.role = 'worker' and p.created_at >= f and p.created_at < t group by 1) w on w.k = b.b
    left join (select date_trunc(g, p.created_at at time zone 'Asia/Karachi') as k, count(*) as n from public.profiles p
                where p.role = 'resident' and p.created_at >= f and p.created_at < t group by 1) r on r.k = b.b
    left join (select date_trunc(g, a.at at time zone 'Asia/Karachi') as k, count(*) as n from first_approve a
                 join public.profiles p on p.id = a.profile_id where p.role = 'worker' and a.at >= f and a.at < t group by 1) wa on wa.k = b.b
    left join (select date_trunc(g, a.at at time zone 'Asia/Karachi') as k, count(*) as n from first_approve a
                 join public.profiles p on p.id = a.profile_id where p.role = 'resident' and a.at >= f and a.at < t group by 1) ra on ra.k = b.b;
$$;

-- Top workers (section 7.2): suspended workers are left out of the lists, never out of the totals.
create function private.analytics_top_workers(f timestamptz, t timestamptz)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with life as (
    select j.accepted_worker_id as w, count(*) as n from public.jobs j where j.completed_at is not null group by 1
  ),
  per as (
    select j.accepted_worker_id as w, count(*) as n from public.jobs j where j.completed_at >= f and j.completed_at < t group by 1
  ),
  rt as (
    select r.worker_id as w, count(*) as n, avg((r.behaviour + r.completeness + r.quality) / 3.0) as a
      from public.reviews r where r.hidden_at is null group by 1
  )
  select jsonb_build_object(
    'by_jobs', (select coalesce(jsonb_agg(to_jsonb(x) order by x.jobs desc, x.rating desc nulls last, x.id), '[]'::jsonb)
                  from (select p.id, p.code, p.full_name as name, per.n as jobs, life.n as jobs_all, round(rt.a, 2) as rating,
                               coalesce(rt.n, 0) as reviews
                          from per
                          join life on life.w = per.w and life.n >= 10
                          join public.profiles p on p.id = per.w and p.role = 'worker' and p.account_status = 'active'
                          left join rt on rt.w = per.w
                         order by per.n desc, rt.a desc nulls last, p.id
                         limit 10) x),
    'by_rating', (select coalesce(jsonb_agg(to_jsonb(x) order by x.score desc, x.reviews desc, x.id), '[]'::jsonb)
                    from (select p.id, p.code, p.full_name as name, round(rt.a, 2) as rating, rt.n as reviews,
                                 round((rt.n * rt.a + 10 * 3.5) / (rt.n + 10), 3) as score, coalesce(life.n, 0) as jobs_all
                            from rt
                            join public.profiles p on p.id = rt.w and p.role = 'worker' and p.account_status = 'active'
                            left join life on life.w = rt.w
                           where rt.n >= 5
                           order by (rt.n * rt.a + 10 * 3.5) / (rt.n + 10) desc, rt.n desc, p.id
                           limit 10) x));
$$;

-- Coverage now: approved, active workers per category and phase, beside the last 30 days of demand. Grouped first, then
-- joined (the per-cell subquery form took about 700 ms on 40,000 jobs; this one about 20 ms).
create function private.analytics_coverage()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with cov as (
    select wc.category_id, wa.phase, count(distinct wc.worker_id) as workers
      from public.worker_categories wc
      join public.worker_areas wa on wa.worker_id = wc.worker_id
      join public.profiles p on p.id = wc.worker_id
     where p.role = 'worker' and p.verification_status = 'approved' and p.account_status = 'active'
     group by 1, 2
  ),
  dem as (
    select j.category_id, j.phase, count(*) as jobs,
           count(*) filter (where j.status = 'expired' and j.accepted_quote_id is null) as unbooked
      from public.jobs j
     where j.status <> 'draft' and j.posted_at >= now() - interval '30 days'
     group by 1, 2
  )
  select coalesce(jsonb_agg(jsonb_build_object('category_id', c.id, 'category', c.name, 'phase', s.phase,
                                               'workers', coalesce(cov.workers, 0), 'jobs_30d', coalesce(dem.jobs, 0),
                                               'unbooked_30d', coalesce(dem.unbooked, 0))
                            order by c.name, s.phase), '[]'::jsonb)
    from public.categories c
    cross join public.service_areas s
    left join cov on cov.category_id = c.id and cov.phase = s.phase
    left join dem on dem.category_id = c.id and dem.phase = s.phase;
$$;

-- Staff workload (section 8): internal, sorted by name, never ranked.
create function private.analytics_staff(f timestamptz, t timestamptz)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with acts as (
    select v.decided_by as a, 'verification_' || v.decision::text as k, 'verification' as fam,
           extract(epoch from v.decided_at - (select max(s.created_at) from public.audit_log s
                                               where s.action = 'submit_for_review' and s.record_id = v.profile_id::text
                                                 and s.created_at <= v.decided_at))::numeric as secs
      from public.verification_decisions v where v.decided_at >= f and v.decided_at < t
    union all
    select c.decided_by, 'cancellation_' || c.status::text, 'cancellation', extract(epoch from c.decided_at - c.created_at)::numeric
      from public.cancellation_requests c where c.status in ('approved', 'declined') and c.decided_at >= f and c.decided_at < t
    union all
    select a.actor_id, 'report_resolved', 'report', extract(epoch from r.resolved_at - r.created_at)::numeric
      from public.audit_log a join public.reports r on r.id::text = a.record_id
     where a.action = 'report_resolved' and a.created_at >= f and a.created_at < t
    union all
    select dp.decided_by, 'payment_' || dp.status, 'payment', extract(epoch from dp.decided_at - dp.created_at)::numeric
      from public.dues_payments dp
     where dp.status in ('confirmed', 'rejected') and dp.method <> 'office_cash' and dp.decided_at >= f and dp.decided_at < t
    union all
    select dp.created_by, 'office_cash', 'office_cash', null
      from public.dues_payments dp where dp.method = 'office_cash' and dp.created_at >= f and dp.created_at < t
    union all
    select wd.waived_by, 'fee_waived', 'fee_waived', null
      from public.worker_dues wd where wd.waived_at >= f and wd.waived_at < t
    union all
    select h.logged_by, 'helpline_call', 'helpline', null
      from public.helpline_calls h where h.called_at >= f and h.called_at < t
  ),
  per as (
    select a, k, count(*) as n from acts where a is not null group by a, k
  )
  select jsonb_build_object(
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', s.a, 'name', s.name, 'counts', s.counts, 'total', s.total,
                                                           'times', s.times)
                                        order by s.name, s.a), '[]'::jsonb)
                from (select x.a,
                             coalesce(case when p.role = 'admin' then p.full_name end, 'Former staff') as name,
                             (select jsonb_object_agg(per.k, per.n) from per where per.a = x.a) as counts,
                             (select sum(per.n) from per where per.a = x.a) as total,
                             jsonb_build_object(
                               'verification', private.analytics_stats(array(select secs from acts where acts.a = x.a and fam = 'verification')),
                               'cancellation', private.analytics_stats(array(select secs from acts where acts.a = x.a and fam = 'cancellation')),
                               'report', private.analytics_stats(array(select secs from acts where acts.a = x.a and fam = 'report')),
                               'payment', private.analytics_stats(array(select secs from acts where acts.a = x.a and fam = 'payment'))) as times
                        from (select distinct a from acts where a is not null) x
                        left join public.profiles p on p.id = x.a) s),
    'times', jsonb_build_object(
      'verification', private.analytics_stats(array(select secs from acts where fam = 'verification')),
      'cancellation', private.analytics_stats(array(select secs from acts where fam = 'cancellation')),
      'report', private.analytics_stats(array(select secs from acts where fam = 'report')),
      'payment', private.analytics_stats(array(select secs from acts where fam = 'payment'))),
    'total', (select count(*) from acts where a is not null));
$$;

create function private.analytics_pending()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'worker_applications', (select jsonb_build_object('count', count(*), 'oldest', min(coalesce(verification_updated_at, created_at)))
                              from public.profiles where role = 'worker' and verification_status = 'pending'),
    'resident_applications', (select jsonb_build_object('count', count(*), 'oldest', min(coalesce(verification_updated_at, created_at)))
                                from public.profiles where role = 'resident' and verification_status = 'pending'),
    'cancellations', (select jsonb_build_object('count', count(*), 'oldest', min(created_at))
                        from public.cancellation_requests where status = 'pending'),
    'reports', (select jsonb_build_object('count', count(*), 'oldest', min(created_at)) from public.reports where status <> 'resolved'),
    'payments', (select jsonb_build_object('count', count(*), 'oldest', min(created_at)) from public.dues_payments where status = 'pending'));
$$;

-- Public: one section for a period, with the period before it --------------------------------------------------------------
create function public.admin_analytics(p_section text, p_range text default '30d')
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  w record;
  v_cur jsonb;
  v_prev jsonb;
  v_series jsonb := '[]'::jsonb;
  v_extra jsonb := '{}'::jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  select * into w from private.analytics_window(p_range, now());

  case p_section
    when 'overview' then
      v_cur := jsonb_build_object('jobs', private.analytics_jobs(w.w_from, w.w_to) - 'by_category' - 'by_phase',
                                  'money', private.analytics_money(w.w_from, w.w_to),
                                  'quality', private.analytics_quality(w.w_from, w.w_to),
                                  'people', private.analytics_people(w.w_from, w.w_to));
      v_prev := jsonb_build_object('jobs', private.analytics_jobs(w.p_from, w.p_to) - 'by_category' - 'by_phase',
                                   'money', private.analytics_money(w.p_from, w.p_to),
                                   'quality', private.analytics_quality(w.p_from, w.p_to),
                                   'people', private.analytics_people(w.p_from, w.p_to));
      v_series := private.analytics_jobs_series(w.w_from, w.w_to, w.grain);
      v_extra := jsonb_build_object('fees_now', private.dashboard_fees());
    when 'jobs' then
      v_cur := private.analytics_jobs(w.w_from, w.w_to);
      v_prev := private.analytics_jobs(w.p_from, w.p_to) - 'by_category' - 'by_phase';
      v_series := private.analytics_jobs_series(w.w_from, w.w_to, w.grain);
    when 'money' then
      v_cur := private.analytics_money(w.w_from, w.w_to);
      v_prev := private.analytics_money(w.p_from, w.p_to);
      v_series := private.analytics_money_series(w.w_from, w.w_to, w.grain);
      v_extra := jsonb_build_object('fees_now', private.dashboard_fees());
    when 'quality' then
      v_cur := private.analytics_quality(w.w_from, w.w_to);
      v_prev := private.analytics_quality(w.p_from, w.p_to);
      v_series := private.analytics_quality_series(w.w_from, w.w_to, w.grain);
      v_extra := jsonb_build_object('open_reports_now', (select count(*) from public.reports where status <> 'resolved'));
    when 'workers', 'residents' then
      v_cur := private.analytics_people(w.w_from, w.w_to);
      v_prev := private.analytics_people(w.p_from, w.p_to);
      v_series := private.analytics_people_series(w.w_from, w.w_to, w.grain);
      v_extra := jsonb_build_object(
        'now', (select jsonb_build_object(
                  'workers_approved', count(*) filter (where role = 'worker' and verification_status = 'approved'),
                  'workers_active', count(*) filter (where role = 'worker' and verification_status = 'approved' and account_status = 'active'),
                  'workers_suspended', count(*) filter (where role = 'worker' and account_status = 'suspended'),
                  'workers_pending', count(*) filter (where role = 'worker' and verification_status = 'pending'),
                  'residents_approved', count(*) filter (where role = 'resident' and verification_status = 'approved'),
                  'residents_pending', count(*) filter (where role = 'resident' and verification_status = 'pending'))
                  from public.profiles));
      if p_section = 'workers' then
        v_extra := v_extra || jsonb_build_object('top', private.analytics_top_workers(w.w_from, w.w_to),
                                                 'coverage', private.analytics_coverage());
      end if;
    when 'staff' then
      v_cur := private.analytics_staff(w.w_from, w.w_to);
      v_prev := private.analytics_staff(w.p_from, w.p_to) - 'staff';
      v_extra := jsonb_build_object('pending', private.analytics_pending());
    else
      raise exception 'unknown section' using errcode = '22023';
  end case;

  return jsonb_build_object(
    'section', p_section, 'range', coalesce(p_range, '30d'),
    'window', jsonb_build_object('from', w.w_from, 'to', w.w_to, 'prev_from', w.p_from, 'prev_to', w.p_to, 'grain', w.grain,
                                 'day_from', w.day_from, 'day_to', w.day_to),
    'current', v_cur, 'previous', v_prev, 'series', v_series, 'extra', v_extra, 'as_of', now());
end;
$$;

-- Public: the printable monthly report. Every line comes from the same helpers as the analytics pages. -------------------
create function private.analytics_month_report(f timestamptz, t timestamptz)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with j as (select private.analytics_jobs(f, t) as x),
       m as (select private.analytics_money(f, t) as x),
       q as (select private.analytics_quality(f, t) as x),
       p as (select private.analytics_people(f, t) as x)
  select jsonb_build_object(
    'jobs_posted', (j.x ->> 'posted')::int,
    'jobs_completed', (j.x ->> 'completed')::int,
    'cohort_completed', (j.x -> 'cohort' ->> 'completed')::int,
    'cohort_cancelled', (j.x -> 'cohort' ->> 'cancelled')::int,
    'cohort_active', (j.x -> 'cohort' ->> 'active')::int,
    'completion_rate', case when (j.x ->> 'posted')::int > 0
                            then round(100.0 * (j.x -> 'cohort' ->> 'completed')::int / (j.x ->> 'posted')::int, 1) end,
    'cancellation_rate', case when (j.x ->> 'posted')::int > 0
                              then round(100.0 * (j.x -> 'cohort' ->> 'cancelled')::int / (j.x ->> 'posted')::int, 1) end,
    'cancelled', (j.x ->> 'cancelled_resident')::int + (j.x ->> 'cancelled_staff')::int,
    'expired_unbooked', (j.x ->> 'expired_unbooked')::int,
    'closed_no_visit', (j.x ->> 'closed_no_visit')::int,
    'fees_accrued', (m.x ->> 'fees_accrued')::bigint,
    'fees_collected', (m.x ->> 'fees_collected')::bigint,
    'fees_waived', (m.x ->> 'fees_waived')::bigint,
    'accepted_value', (m.x ->> 'accepted_value')::bigint,
    'workers_approved', (p.x ->> 'workers_approved')::int,
    'residents_registered', (p.x ->> 'residents_registered')::int,
    'residents_approved', (p.x ->> 'residents_approved')::int,
    'rating_avg', (q.x ->> 'rating_avg')::numeric,
    'reviews', (q.x ->> 'reviews')::int,
    'reports_filed', (q.x ->> 'reports_filed')::int)
  from j, m, q, p;
$$;

create function public.admin_analytics_monthly(p_month text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_m date;
  v_now_month date := date_trunc('month', now() at time zone 'Asia/Karachi')::date;
  f timestamptz;
  t timestamptz;
  pf timestamptz;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_month is null or p_month !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then
    raise exception 'unknown month' using errcode = '22023';
  end if;
  v_m := (p_month || '-01')::date;
  if v_m < date '2020-01-01' or v_m > v_now_month then
    raise exception 'unknown month' using errcode = '22023';
  end if;
  f := v_m::timestamp at time zone 'Asia/Karachi';
  t := (v_m + interval '1 month')::timestamp at time zone 'Asia/Karachi';
  pf := (v_m - interval '1 month')::timestamp at time zone 'Asia/Karachi';
  return jsonb_build_object(
    'month', p_month, 'from', f, 'to', t, 'complete', t <= now(), 'as_of', now(),
    'current', private.analytics_month_report(f, t),
    'previous', private.analytics_month_report(pf, f),
    'fees_now', private.dashboard_fees());
end;
$$;

-- Public: CSV export rows (the portal writes the file). -------------------------------------------------------------------
create function public.admin_analytics_export(p_kind text, p_range text default '30d')
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  w record;
  v_uid uuid := auth.uid();
  v_rows jsonb;
  v_n int;
  v_cut boolean;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('jobs', 'workers', 'residents', 'dues', 'payments', 'audit') then
    raise exception 'unknown export' using errcode = '22023';
  end if;
  select * into w from private.analytics_window(p_range, now());
  if (select count(*) from public.audit_log a
       where a.actor_id = v_uid and a.action = 'analytics_exported' and a.created_at > now() - interval '1 hour') >= 10 then
    raise exception 'export limit reached' using errcode = '54000';
  end if;

  case p_kind
    when 'jobs' then
      select jsonb_agg(to_jsonb(x) order by x.posted desc, x.code) into v_rows from (
        select j.code, j.status::text as status, c.name as category, j.phase, j.posted_at as posted, q.decided_at as booked,
               j.started_at as started, j.completed_at as completed,
               (select min(e.created_at) from public.job_events e where e.job_id = j.id
                  and e.event_type in ('cancelled', 'cancelled_by_staff', 'expired', 'closed_no_visit')) as closed,
               case when j.completed_at is not null then 'completed'
                    when j.status = 'cancelled' then 'cancelled'
                    when j.status = 'expired' and exists (select 1 from public.job_events e where e.job_id = j.id and e.event_type = 'closed_no_visit') then 'closed without a visit'
                    when j.status = 'expired' then 'expired without a booking'
                    when j.status = 'disputed' then 'disputed'
                    else 'open or in progress' end as outcome,
               q.total as accepted_value, wp.code as worker_code, wp.full_name as worker_name, rp.code as resident_code
          from public.jobs j
          join public.categories c on c.id = j.category_id
          left join public.quotes q on q.id = j.accepted_quote_id
          left join public.profiles wp on wp.id = j.accepted_worker_id
          left join public.profiles rp on rp.id = j.resident_id
         where j.status <> 'draft' and j.posted_at >= w.w_from and j.posted_at < w.w_to
         order by j.posted_at desc, j.code
         limit 10001) x;
    when 'workers' then
      select jsonb_agg(to_jsonb(x) order by x.registered desc, x.code) into v_rows from (
        select p.code, p.full_name as name, p.verification_status::text as verification, p.account_status::text as account,
               (select string_agg(c.name, '; ' order by c.name) from public.worker_categories wc
                  join public.categories c on c.id = wc.category_id where wc.worker_id = p.id) as categories,
               (select string_agg(wa.phase::text, '; ' order by wa.phase) from public.worker_areas wa where wa.worker_id = p.id) as phases,
               p.created_at as registered,
               (select min(v.decided_at) from public.verification_decisions v where v.profile_id = p.id and v.decision = 'approve') as first_approved,
               (select count(*) from public.jobs j where j.accepted_worker_id = p.id and j.completed_at is not null) as completed_jobs,
               wd.rating_avg as rating, wd.rating_count as reviews
          from public.profiles p
          left join public.worker_details wd on wd.profile_id = p.id
         where p.role = 'worker' and p.created_at >= w.w_from and p.created_at < w.w_to
         order by p.created_at desc, p.code
         limit 10001) x;
    when 'residents' then
      select jsonb_agg(to_jsonb(x) order by x.registered desc, x.code) into v_rows from (
        select p.code, p.full_name as name, p.verification_status::text as verification, p.account_status::text as account,
               p.created_at as registered,
               (select min(v.decided_at) from public.verification_decisions v where v.profile_id = p.id and v.decision = 'approve') as first_approved,
               (select count(*) from public.jobs j where j.resident_id = p.id and j.status <> 'draft') as jobs_posted
          from public.profiles p
         where p.role = 'resident' and p.created_at >= w.w_from and p.created_at < w.w_to
         order by p.created_at desc, p.code
         limit 10001) x;
    when 'dues' then
      select jsonb_agg(to_jsonb(x) order by x.accrued desc, x.job_code) into v_rows from (
        select p.code as worker_code, p.full_name as worker_name, j.code as job_code, d.amount, d.accrued_at as accrued,
               d.due_at as due, d.waived_at as waived, d.waive_reason
          from public.worker_dues d
          join public.profiles p on p.id = d.worker_id
          join public.jobs j on j.id = d.job_id
         where d.accrued_at >= w.w_from and d.accrued_at < w.w_to
         order by d.accrued_at desc, j.code
         limit 10001) x;
    when 'payments' then
      select jsonb_agg(to_jsonb(x) order by x.sent desc, x.worker_code) into v_rows from (
        select p.code as worker_code, p.full_name as worker_name, dp.amount, dp.method, dp.status, dp.created_at as sent,
               dp.decided_at as decided, sp.full_name as decided_by
          from public.dues_payments dp
          join public.profiles p on p.id = dp.worker_id
          left join public.profiles sp on sp.id = dp.decided_by
         where dp.created_at >= w.w_from and dp.created_at < w.w_to
         order by dp.created_at desc, p.code
         limit 10001) x;
    when 'audit' then
      select jsonb_agg(to_jsonb(x) order by x.time desc, x.id desc) into v_rows from (
        select a.id, a.created_at as time, coalesce(p.code, p.full_name, case when a.actor_id is null then 'System' else 'Former account' end) as who,
               p.role::text as role, a.action, a.table_name, a.record_id
          from public.audit_log a
          left join public.profiles p on p.id = a.actor_id
         where a.created_at >= w.w_from and a.created_at < w.w_to
         order by a.created_at desc, a.id desc
         limit 10001) x;
  end case;

  v_rows := coalesce(v_rows, '[]'::jsonb);
  v_n := jsonb_array_length(v_rows);
  v_cut := v_n > 10000;
  if v_cut then
    v_rows := v_rows - 10000;   -- drop the 10,001st row (it only proved there were more)
    v_n := 10000;
  end if;

  insert into public.audit_log (actor_id, action, table_name, record_id, new_data)
  values (v_uid, 'analytics_exported', null, p_kind,
          jsonb_build_object('kind', p_kind, 'range', coalesce(p_range, '30d'), 'rows', v_n, 'truncated', v_cut));

  return jsonb_build_object('kind', p_kind, 'range', coalesce(p_range, '30d'), 'day_from', w.day_from, 'day_to', w.day_to,
                            'rows', v_rows, 'count', v_n, 'truncated', v_cut);
end;
$$;

-- Grants: helpers for nobody, the three public functions for signed-in callers (each checks is_admin() itself).
revoke all on function private.analytics_window(text, timestamptz) from public, anon, authenticated;
revoke all on function private.analytics_buckets(timestamptz, timestamptz, text) from public, anon, authenticated;
revoke all on function private.analytics_stats(numeric[]) from public, anon, authenticated;
revoke all on function private.analytics_jobs(timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.analytics_jobs_series(timestamptz, timestamptz, text) from public, anon, authenticated;
revoke all on function private.analytics_money(timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.analytics_money_series(timestamptz, timestamptz, text) from public, anon, authenticated;
revoke all on function private.analytics_quality(timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.analytics_quality_series(timestamptz, timestamptz, text) from public, anon, authenticated;
revoke all on function private.analytics_people(timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.analytics_people_series(timestamptz, timestamptz, text) from public, anon, authenticated;
revoke all on function private.analytics_top_workers(timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.analytics_coverage() from public, anon, authenticated;
revoke all on function private.analytics_staff(timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.analytics_pending() from public, anon, authenticated;
revoke all on function private.analytics_month_report(timestamptz, timestamptz) from public, anon, authenticated;

revoke all on function public.admin_analytics(text, text) from public, anon;
revoke all on function public.admin_analytics_monthly(text) from public, anon;
revoke all on function public.admin_analytics_export(text, text) from public, anon;
grant execute on function public.admin_analytics(text, text) to authenticated;
grant execute on function public.admin_analytics_monthly(text) to authenticated;
grant execute on function public.admin_analytics_export(text, text) to authenticated;
