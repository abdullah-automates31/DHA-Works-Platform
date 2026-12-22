-- Migration 0141: one small table per Karachi day behind Analytics > Overview (design: docs/ANALYTICS.md section 10b). Same answers, same shape, same access.
--
-- Only the slow part moves: the jobs and money figures of Overview (about 75% of its time). Always live, because daily values cannot be added up
-- or they change with the clock: people (one person on two days counts once), quality (late visits depend on now()), cancelled / expired counts
-- (distinct jobs), fees_now. The other sections, the monthly report and the exports do not use the table.
--
-- Exact at any moment, not only after midnight:
--   * days after complete_through, always including today, are calculated live
--   * a change that touches an older day (late completion, hidden review, waived due, ...) writes that day into analytics_dirty in the same
--     transaction (triggers below), and a dirty day is calculated live until the next refresh. analytics_dirty is append-only on purpose: no
--     unique key, so two people working at the same moment never wait for each other.
--   * the same function, private.analytics_day_metrics, fills the table and calculates the live days.
-- A new or changed jobs / money metric must change private.analytics_jobs or analytics_money AND analytics_day_metrics; pgTAP analytics_rollup compares them.
--
-- Cron dw-analytics-daily, 00:20 Karachi: the new day and the dirty days; on Sunday everything (heals rows loaded with triggers switched off).
-- Way back without a migration: app_settings.analytics_rollup_enabled = false (the old calculation runs), or empty analytics_daily_state (all live).

insert into public.app_settings (key, value, description) values
  ('analytics_rollup_enabled', 'true'::jsonb, 'Analytics overview reads closed days from the daily table. false = calculate everything live (slower, same numbers).')
on conflict (key) do nothing;

create table private.analytics_daily (
  day     date not null,
  metric  text not null,
  amount  numeric not null default 0,
  samples numeric[],          -- speed metrics only: the seconds of each job, because a median cannot be made from daily medians
  primary key (day, metric)
);
create table private.analytics_daily_state (
  only_row         boolean primary key default true check (only_row),
  complete_through date not null,
  refreshed_at     timestamptz not null default now()
);
create table private.analytics_dirty (day date not null);
create index analytics_dirty_day_idx on private.analytics_dirty (day);
alter table private.analytics_daily enable row level security;
alter table private.analytics_daily_state enable row level security;
alter table private.analytics_dirty enable row level security;
revoke all on private.analytics_daily, private.analytics_daily_state, private.analytics_dirty from public, anon, authenticated, service_role;

create function private.karachi_day(p timestamptz) returns date
language sql immutable set search_path = '' as $$ select (p at time zone 'Asia/Karachi')::date $$;
create function private.karachi_start(p date) returns timestamptz
language sql immutable set search_path = '' as $$ select p::timestamp at time zone 'Asia/Karachi' $$;

-- Every rolled-up figure per Karachi day for [f, t). Days without a figure have no row. Must not depend on now().
create function private.analytics_day_metrics(f timestamptz, t timestamptz)
returns table (day date, metric text, amount numeric, samples numeric[])
language sql stable security definer set search_path = ''
as $$
  with c as materialized (
    select private.karachi_day(p.posted_at) as day, p.*,
           case when p.completed_at is not null then 'completed'
                when p.status = 'cancelled' then 'cancelled'
                when p.status = 'expired' and p.no_visit then 'closed_no_visit'
                when p.status = 'expired' then 'expired_unbooked'
                when p.status = 'disputed' then 'disputed'
                else 'active' end as outcome
      from (select j.id, j.status, j.posted_at, j.started_at, j.completed_at, j.accepted_quote_id, bq.decided_at,
                   exists (select 1 from public.job_events e where e.job_id = j.id and e.event_type = 'closed_no_visit') as no_visit,
                   (select min(q.created_at) from public.quotes q where q.job_id = j.id) as first_quote,
                   exists (select 1 from public.cash_records cr where cr.job_id = j.id and cr.worker_recorded_at is not null) as paid,
                   exists (select 1 from public.reviews r where r.job_id = j.id and r.hidden_at is null) as reviewed
              from public.jobs j left join public.quotes bq on bq.id = j.accepted_quote_id
             where j.status <> 'draft' and j.posted_at >= f and j.posted_at < t) p
  ),
  cohort as (
    select c.day, count(*) as posted,
           count(*) filter (where outcome = 'completed') as o_completed,
           count(*) filter (where outcome = 'cancelled') as o_cancelled,
           count(*) filter (where outcome = 'closed_no_visit') as o_no_visit,
           count(*) filter (where outcome = 'expired_unbooked') as o_expired,
           count(*) filter (where outcome = 'disputed') as o_disputed,
           count(*) filter (where outcome = 'active') as o_active,
           count(*) filter (where first_quote is not null) as f_quoted,
           count(*) filter (where accepted_quote_id is not null) as f_booked,
           count(*) filter (where started_at is not null) as f_started,
           count(*) filter (where c.paid) as f_paid,
           count(*) filter (where c.reviewed) as f_reviewed,
           array_agg(extract(epoch from first_quote - posted_at)::numeric) filter (where first_quote is not null) as s_first_quote,
           array_agg(extract(epoch from decided_at - posted_at)::numeric) filter (where decided_at is not null) as s_booking,
           array_agg(extract(epoch from completed_at - started_at)::numeric) filter (where completed_at is not null and started_at is not null) as s_visit
      from c group by c.day
  ),
  booked as (
    select private.karachi_day(q.decided_at) as day, count(*) as n, sum(q.total) as v, sum(q.total) filter (where j.status = 'cancelled') as v_cancelled
      from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
     where q.decided_at >= f and q.decided_at < t group by 1
  ),
  done as (
    select private.karachi_day(j.completed_at) as day, count(*) as n, sum(q.total) as v
      from public.jobs j left join public.quotes q on q.id = j.accepted_quote_id
     where j.completed_at >= f and j.completed_at < t group by 1
  )
  select x.day, m.metric, coalesce(m.amount, 0), m.samples
    from cohort x cross join lateral (values
      ('posted', x.posted::numeric, null::numeric[]), ('cohort:completed', x.o_completed, null), ('cohort:cancelled', x.o_cancelled, null),
      ('cohort:closed_no_visit', x.o_no_visit, null), ('cohort:expired_unbooked', x.o_expired, null), ('cohort:disputed', x.o_disputed, null),
      ('cohort:active', x.o_active, null), ('funnel:quoted', x.f_quoted, null), ('funnel:booked', x.f_booked, null),
      ('funnel:started', x.f_started, null), ('funnel:paid', x.f_paid, null), ('funnel:reviewed', x.f_reviewed, null),
      ('speed:first_quote', cardinality(x.s_first_quote), x.s_first_quote), ('speed:booking', cardinality(x.s_booking), x.s_booking),
      ('speed:visit_to_completion', cardinality(x.s_visit), x.s_visit)) m(metric, amount, samples)
   where m.amount <> 0
  union all
  select b.day, m.metric, m.amount, null
    from booked b cross join lateral (values ('booked', b.n::numeric), ('accepted_value', b.v), ('accepted_value_cancelled', b.v_cancelled)) m(metric, amount)
   where m.amount <> 0
  union all
  select d.day, m.metric, m.amount, null
    from done d cross join lateral (values ('completed', d.n::numeric), ('completed_value', d.v)) m(metric, amount) where m.amount <> 0
  union all
  select private.karachi_day(cr.worker_recorded_at), 'paid', count(*), null
    from public.cash_records cr where cr.worker_recorded_at >= f and cr.worker_recorded_at < t group by 1
  union all
  select a.day, m.metric, m.amount, null
    from (select private.karachi_day(wd.accrued_at) as day, sum(wd.amount) as v, count(*) as n from public.worker_dues wd
           where wd.accrued_at >= f and wd.accrued_at < t group by 1) a
   cross join lateral (values ('fees_accrued', a.v::numeric), ('fees_accrued_count', a.n)) m(metric, amount)
  union all
  select a.day, m.metric, m.amount, null
    from (select private.karachi_day(wd.waived_at) as day, sum(wd.amount) as v, count(*) as n from public.worker_dues wd
           where wd.waived_at >= f and wd.waived_at < t group by 1) a
   cross join lateral (values ('fees_waived', a.v::numeric), ('fees_waived_count', a.n)) m(metric, amount)
  union all
  select a.day, m.metric, m.amount, null
    from (select private.karachi_day(dp.decided_at) as day, dp.method, sum(dp.amount) as v, count(*) as n from public.dues_payments dp
           where dp.status = 'confirmed' and dp.decided_at >= f and dp.decided_at < t group by 1, 2) a
   cross join lateral (values ('collected:' || a.method, a.v::numeric), ('collected_count:' || a.method, a.n)) m(metric, amount)
  union all
  select a.day, m.metric, m.amount, null
    from (select private.karachi_day(dp.decided_at) as day, sum(dp.amount) as v, count(*) as n from public.dues_payments dp
           where dp.status = 'rejected' and dp.decided_at >= f and dp.decided_at < t group by 1) a
   cross join lateral (values ('payments_rejected_sum', a.v::numeric), ('payments_rejected', a.n)) m(metric, amount);
$$;

-- The given days as at most eight ranges [a, b). Every range costs one calculation, so days close together (up to a week apart) share one,
-- and with many scattered days only the seven widest gaps are left out. A range can therefore hold days that were not given.
create function private.day_ranges(p_days date[])
returns table (a date, b date)
language sql immutable set search_path = ''
as $$
  with u as (select x.d, coalesce(x.d - lag(x.d) over (order by x.d), 0) as gap from (select distinct unnest(p_days) as d) x),
       s as (select u.d, (u.gap > 7 and row_number() over (order by u.gap desc, u.d) <= 7)::integer as cut from u),
       g as (select s.d, sum(s.cut) over (order by s.d) as island from s)
  select min(g.d), max(g.d) + 1 from g group by g.island;
$$;

-- Stored rows for closed, unchanged days; the live calculation for the ranges that hold a changed day, and for every day not stored yet.
create function private.analytics_days(f date, t date)
returns table (day date, metric text, amount numeric, samples numeric[])
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_through date := coalesce((select least(s.complete_through, private.karachi_day(now()) - 1) from private.analytics_daily_state s), '-infinity'::date);
  v_dirty date[] := coalesce((select array_agg(distinct d.day) from private.analytics_dirty d where d.day >= f and d.day < t and d.day <= v_through), '{}');
  r record;
begin
  return query select d.day, d.metric, d.amount, d.samples from private.analytics_daily d
                where d.day >= f and d.day < t and d.day <= v_through and not exists (select 1 from private.day_ranges(v_dirty) x where d.day >= x.a and d.day < x.b);
  for r in select x.a, x.b from private.day_ranges(v_dirty) x
           union all select greatest(f, v_through + 1), t where greatest(f, v_through + 1) < t loop
    return query select m.day, m.metric, m.amount, m.samples from private.analytics_day_metrics(private.karachi_start(r.a), private.karachi_start(r.b)) m;
  end loop;
end;
$$;

create function private.refresh_analytics_daily(p_full boolean default false)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_through date := private.karachi_day(now()) - 1;
  v_old date;
  v_days date[];
  v_rows integer := 0;
  v_n integer;
  r record;
begin
  perform pg_advisory_xact_lock(hashtext('analytics_daily'));
  select s.complete_through into v_old from private.analytics_daily_state s;
  -- First take the marks, then calculate (a later statement sees at least everything the marks announced). A change that commits in
  -- between leaves its own mark behind and is picked up live and by the next run.
  with gone as (delete from private.analytics_dirty where true returning day)
    select coalesce(array_agg(distinct g.day), '{}') into v_days from gone g where g.day <= v_through;
  if p_full or v_old is null then
    delete from private.analytics_daily where true;
    insert into private.analytics_daily (day, metric, amount, samples)
      select m.day, m.metric, m.amount, m.samples from private.analytics_day_metrics('-infinity', private.karachi_start(v_through + 1)) m;
    get diagnostics v_rows = row_count;
  else
    v_days := v_days || coalesce((select array_agg(g::date) from generate_series((v_old + 1)::timestamp, v_through::timestamp, interval '1 day') g), '{}');
    for r in select x.a, x.b from private.day_ranges(v_days) x loop
      delete from private.analytics_daily d where d.day >= r.a and d.day < r.b;
      insert into private.analytics_daily (day, metric, amount, samples)
        select m.day, m.metric, m.amount, m.samples from private.analytics_day_metrics(private.karachi_start(r.a), private.karachi_start(r.b)) m;
      get diagnostics v_n = row_count;
      v_rows := v_rows + v_n;
    end loop;
  end if;
  insert into private.analytics_daily_state (complete_through) values (v_through)
    on conflict (only_row) do update set complete_through = excluded.complete_through, refreshed_at = now();
  return jsonb_build_object('full', p_full or v_old is null, 'complete_through', v_through, 'changed_days', cardinality(v_days), 'rows', v_rows);
end;
$$;

-- Marks ------------------------------------------------------------------------------------------------------------------------------
create function private.analytics_mark(variadic p_at timestamptz[])
returns void
language sql security definer set search_path = ''
as $$
  insert into private.analytics_dirty (day) select distinct private.karachi_day(x) from unnest(p_at) x where x is not null;
$$;

create function private.analytics_mark_changes()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_table_name = 'jobs' then
    if tg_op = 'UPDATE' and (old.status, old.posted_at, old.started_at, old.completed_at, old.accepted_quote_id)
         is not distinct from (new.status, new.posted_at, new.started_at, new.completed_at, new.accepted_quote_id) then
      return null;
    end if;
    if tg_op <> 'INSERT' then
      perform private.analytics_mark(old.posted_at, old.completed_at, (select q.decided_at from public.quotes q where q.id = old.accepted_quote_id));
    end if;
    if tg_op <> 'DELETE' then
      perform private.analytics_mark(new.posted_at, new.completed_at, (select q.decided_at from public.quotes q where q.id = new.accepted_quote_id));
    end if;
  elsif tg_table_name = 'quotes' then
    if tg_op = 'UPDATE' and (old.job_id, old.created_at, old.decided_at, old.total) is not distinct from (new.job_id, new.created_at, new.decided_at, new.total) then
      return null;
    end if;
    if tg_op <> 'INSERT' then
      perform private.analytics_mark(old.decided_at, j.posted_at, j.completed_at) from (select old.job_id as id) o left join public.jobs j on j.id = o.id;
    end if;
    if tg_op <> 'DELETE' then
      perform private.analytics_mark(new.decided_at, j.posted_at, j.completed_at) from (select new.job_id as id) o left join public.jobs j on j.id = o.id;
    end if;
  elsif tg_table_name = 'job_events' then
    if tg_op <> 'INSERT' and old.event_type = 'closed_no_visit' then
      perform private.analytics_mark(j.posted_at) from public.jobs j where j.id = old.job_id;
    end if;
    if tg_op <> 'DELETE' and new.event_type = 'closed_no_visit' then
      perform private.analytics_mark(j.posted_at) from public.jobs j where j.id = new.job_id;
    end if;
  elsif tg_table_name = 'cash_records' then
    if tg_op = 'UPDATE' and (old.job_id, old.worker_recorded_at) is not distinct from (new.job_id, new.worker_recorded_at) then
      return null;
    end if;
    if tg_op <> 'INSERT' then
      perform private.analytics_mark(old.worker_recorded_at, (select j.posted_at from public.jobs j where j.id = old.job_id));
    end if;
    if tg_op <> 'DELETE' then
      perform private.analytics_mark(new.worker_recorded_at, (select j.posted_at from public.jobs j where j.id = new.job_id));
    end if;
  elsif tg_table_name = 'reviews' then
    if tg_op = 'UPDATE' and (old.job_id, old.hidden_at) is not distinct from (new.job_id, new.hidden_at) then
      return null;
    end if;
    if tg_op <> 'INSERT' then
      perform private.analytics_mark(j.posted_at) from public.jobs j where j.id = old.job_id;
    end if;
    if tg_op <> 'DELETE' then
      perform private.analytics_mark(j.posted_at) from public.jobs j where j.id = new.job_id;
    end if;
  elsif tg_table_name = 'worker_dues' then
    if tg_op <> 'INSERT' then
      perform private.analytics_mark(old.accrued_at, old.waived_at);
    end if;
    if tg_op <> 'DELETE' then
      perform private.analytics_mark(new.accrued_at, new.waived_at);
    end if;
  elsif tg_table_name = 'dues_payments' then
    if tg_op <> 'INSERT' then
      perform private.analytics_mark(old.decided_at);
    end if;
    if tg_op <> 'DELETE' then
      perform private.analytics_mark(new.decided_at);
    end if;
  end if;
  return null;
end;
$$;

create trigger jobs_analytics_mark after insert or update or delete on public.jobs for each row execute function private.analytics_mark_changes();
create trigger quotes_analytics_mark after insert or update or delete on public.quotes for each row execute function private.analytics_mark_changes();
create trigger job_events_analytics_mark after insert or update or delete on public.job_events for each row execute function private.analytics_mark_changes();
create trigger cash_records_analytics_mark after insert or update or delete on public.cash_records for each row execute function private.analytics_mark_changes();
create trigger reviews_analytics_mark after insert or update or delete on public.reviews for each row execute function private.analytics_mark_changes();
create trigger worker_dues_analytics_mark after insert or update or delete on public.worker_dues for each row execute function private.analytics_mark_changes();
create trigger dues_payments_analytics_mark after insert or update or delete on public.dues_payments for each row execute function private.analytics_mark_changes();

-- jobs (without the category and phase lists, which Overview never showed), money and the chart for one period; g = null leaves the chart out.
create function private.analytics_overview_rollup(f timestamptz, t timestamptz, g text default null)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with r as materialized (select * from private.analytics_days(private.karachi_day(f), private.karachi_day(t))),
  s as materialized (select r.metric, sum(r.amount) as v from r group by r.metric),
  o as materialized (select coalesce(jsonb_object_agg(s.metric, s.v), '{}'::jsonb) as m from s),
  ev as materialized (
    select e.event_type, count(distinct e.job_id) as n from public.job_events e
     where e.event_type in ('cancelled', 'cancelled_by_staff', 'expired', 'closed_no_visit') and e.created_at >= f and e.created_at < t
     group by e.event_type)
  select jsonb_build_object(
    'jobs', jsonb_build_object(
      'posted', coalesce((o.m ->> 'posted')::bigint, 0), 'booked', coalesce((o.m ->> 'booked')::bigint, 0),
      'completed', coalesce((o.m ->> 'completed')::bigint, 0), 'paid', coalesce((o.m ->> 'paid')::bigint, 0),
      'cancelled_resident', coalesce((select n from ev where event_type = 'cancelled'), 0),
      'cancelled_staff', coalesce((select n from ev where event_type = 'cancelled_by_staff'), 0),
      'expired_unbooked', coalesce((select n from ev where event_type = 'expired'), 0),
      'closed_no_visit', coalesce((select n from ev where event_type = 'closed_no_visit'), 0),
      'cohort', (select jsonb_object_agg(k, coalesce((o.m ->> ('cohort:' || k))::bigint, 0))
                   from unnest(array['completed', 'cancelled', 'closed_no_visit', 'expired_unbooked', 'disputed', 'active']) k),
      'funnel', jsonb_build_object('posted', coalesce((o.m ->> 'posted')::bigint, 0), 'completed', coalesce((o.m ->> 'cohort:completed')::bigint, 0))
                || (select jsonb_object_agg(k, coalesce((o.m ->> ('funnel:' || k))::bigint, 0)) from unnest(array['quoted', 'booked', 'started', 'paid', 'reviewed']) k),
      'speed', (select jsonb_object_agg(k, private.analytics_stats(array(select x from r, unnest(r.samples) x where r.metric = 'speed:' || k)))
                  from unnest(array['first_quote', 'booking', 'visit_to_completion']) k)),
    'money', (select jsonb_object_agg(k, coalesce((o.m ->> k)::bigint, 0))
                from unnest(array['accepted_value', 'accepted_value_cancelled', 'booked', 'completed_value', 'fees_accrued', 'fees_accrued_count',
                                  'fees_waived', 'fees_waived_count', 'payments_rejected', 'payments_rejected_sum']) k)
      || jsonb_build_object(
        'fees_collected', (select coalesce(sum(s.v), 0)::bigint from s where s.metric like 'collected:%'),
        'fees_collected_count', (select coalesce(sum(s.v), 0)::bigint from s where s.metric like 'collected\_count:%'),
        'collected_by_method', (select coalesce(jsonb_object_agg(split_part(s.metric, ':', 2), s.v::bigint), '{}'::jsonb) from s where s.metric like 'collected:%')),
    'series', case when g is not null then (
      select coalesce(jsonb_agg(jsonb_build_object('b', to_char(b.b, 'YYYY-MM-DD'), 'posted', coalesce(p.posted, 0)::bigint,
                                                   'completed', coalesce(p.completed, 0)::bigint, 'cancelled', coalesce(x.n, 0)) order by b.b), '[]'::jsonb)
        from private.analytics_buckets(f, t, g) b
        left join (select date_trunc(g, r.day::timestamp) as k, sum(r.amount) filter (where r.metric = 'posted') as posted,
                          sum(r.amount) filter (where r.metric = 'completed') as completed
                     from r where r.metric in ('posted', 'completed') group by 1) p on p.k = b.b
        left join (select date_trunc(g, e.created_at at time zone 'Asia/Karachi') as k, count(distinct e.job_id) as n from public.job_events e
                    where e.event_type in ('cancelled', 'cancelled_by_staff') and e.created_at >= f and e.created_at < t group by 1) x on x.k = b.b) end)
    from o;
$$;

revoke all on function private.karachi_day(timestamptz), private.karachi_start(date), private.analytics_day_metrics(timestamptz, timestamptz),
  private.day_ranges(date[]), private.analytics_days(date, date), private.refresh_analytics_daily(boolean), private.analytics_mark(timestamptz[]),
  private.analytics_mark_changes(), private.analytics_overview_rollup(timestamptz, timestamptz, text)
  from public, anon, authenticated, service_role;

-- admin_analytics: the 0111 text; only the 'overview' branch gains the switch. ------------------------------------------------------------
create or replace function public.admin_analytics(p_section text, p_range text default '30d')
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  w record;
  v_cur jsonb;
  v_prev jsonb;
  v_series jsonb := '[]'::jsonb;
  v_extra jsonb := '{}'::jsonb;
  v_now jsonb;      -- the rolled-up jobs, money and chart of this period, and of the one before
  v_before jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  select * into w from private.analytics_window(p_range, now());

  case p_section
    when 'overview' then
      if coalesce((select a.value = 'true'::jsonb from public.app_settings a where a.key = 'analytics_rollup_enabled'), false) then
        v_now := private.analytics_overview_rollup(w.w_from, w.w_to, w.grain);
        v_before := private.analytics_overview_rollup(w.p_from, w.p_to);
        v_cur := jsonb_build_object('jobs', v_now -> 'jobs', 'money', v_now -> 'money',
                                    'quality', private.analytics_quality(w.w_from, w.w_to), 'people', private.analytics_people(w.w_from, w.w_to));
        v_prev := jsonb_build_object('jobs', v_before -> 'jobs', 'money', v_before -> 'money',
                                     'quality', private.analytics_quality(w.p_from, w.p_to), 'people', private.analytics_people(w.p_from, w.p_to));
        v_series := v_now -> 'series';
      else
        v_cur := jsonb_build_object('jobs', private.analytics_jobs(w.w_from, w.w_to) - 'by_category' - 'by_phase',
                                    'money', private.analytics_money(w.w_from, w.w_to),
                                    'quality', private.analytics_quality(w.w_from, w.w_to),
                                    'people', private.analytics_people(w.w_from, w.w_to));
        v_prev := jsonb_build_object('jobs', private.analytics_jobs(w.p_from, w.p_to) - 'by_category' - 'by_phase',
                                     'money', private.analytics_money(w.p_from, w.p_to),
                                     'quality', private.analytics_quality(w.p_from, w.p_to),
                                     'people', private.analytics_people(w.p_from, w.p_to));
        v_series := private.analytics_jobs_series(w.w_from, w.w_to, w.grain);
      end if;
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

-- Fill it now, then every night at 00:20 Karachi; on Sunday everything again.
select private.refresh_analytics_daily(true);
select cron.schedule('dw-analytics-daily', '20 19 * * *', $cron$select private.refresh_analytics_daily(extract(isodow from now() at time zone 'Asia/Karachi') = 7);$cron$);
