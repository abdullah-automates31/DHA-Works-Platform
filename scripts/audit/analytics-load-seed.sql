-- Analytics load-test seed (10 and 11 Dec 2026). TEST PROJECT ONLY, and it COMMITS: 400 workers, 3,000 residents and
-- 40,000 jobs over 24 months with quotes, events, reviews, dues, payments and reports. Run from the folder linked to TEST:
--   npx supabase db query --linked -f supabase/dev/seed_local_admin.sql      (the fake admin the timing scripts use)
--   npx supabase db query --linked -f <this file>                            (about 40 s)
-- then scripts/audit/analytics-function-timing.sql and scripts/audit/analytics-concurrency.cjs, and afterwards
--   node scripts/test-db-hosted.cjs --reset --no-tests                       (wipes TEST; the pgTAP files expect empty tables)
-- It refuses to run where the owner's DEV worker exists. Triggers are switched off while loading and back on at the end.
set statement_timeout = '20min';
do $perf$
declare
  v_cats smallint[];
  v_phases smallint[];
  v_admin uuid := gen_random_uuid();
  v_counts jsonb;
  v_before jsonb := '{}'::jsonb;
  v_after jsonb := '{}'::jsonb;
  v_q record;
  v_runs jsonb;
  v_rows int;
  t0 timestamptz;
  v_dummy jsonb;
  v_tbl text;
  v_seed_ms numeric;
  v_queries text[][] := array[
    ['overview_daily_31d', $q$
      select d, sum(posted) posted, sum(completed) completed from (
        select date_trunc('day', posted_at at time zone 'Asia/Karachi') d, 1 posted, 0 completed
          from public.jobs where status <> 'draft' and posted_at >= now() - interval '31 days' and posted_at < now()
        union all
        select date_trunc('day', completed_at at time zone 'Asia/Karachi'), 0, 1
          from public.jobs where completed_at >= now() - interval '31 days' and completed_at < now()) x
      group by d $q$],
    ['jobs_funnel_monthly_24m', $q$
      select date_trunc('month', j.posted_at at time zone 'Asia/Karachi') m, count(*) posted,
             count(*) filter (where exists (select 1 from public.quotes q where q.job_id = j.id)) quoted,
             count(*) filter (where j.accepted_quote_id is not null) accepted,
             count(*) filter (where j.completed_at is not null) completed,
             count(*) filter (where j.status in ('cash_collected', 'reviewed')) paid,
             count(*) filter (where j.status = 'cancelled') cancelled,
             count(*) filter (where j.status = 'expired') expired
        from public.jobs j where j.status <> 'draft' and j.posted_at >= now() - interval '24 months' and j.posted_at < now()
       group by 1 $q$],
    ['jobs_time_to_first_quote_6m', $q$
      select percentile_cont(array[0.5, 0.9]) within group (order by extract(epoch from fq - posted_at)) p
        from (select j.posted_at, (select min(q.created_at) from public.quotes q where q.job_id = j.id) fq
                from public.jobs j where j.status <> 'draft' and j.posted_at >= now() - interval '6 months') s
       where fq is not null $q$],
    ['jobs_by_category_90d', $q$
      select j.category_id, count(*) posted, count(*) filter (where j.completed_at is not null) completed,
             count(*) filter (where j.status = 'cancelled') cancelled, count(*) filter (where j.status = 'expired') expired
        from public.jobs j where j.status <> 'draft' and j.posted_at >= now() - interval '90 days' group by 1 $q$],
    ['workers_coverage_grid', $q$
      select c.id category_id, s.phase,
             (select count(distinct wc.worker_id) from public.worker_categories wc
                join public.worker_areas wa on wa.worker_id = wc.worker_id
                join public.profiles p on p.id = wc.worker_id
               where wc.category_id = c.id and wa.phase = s.phase and p.role = 'worker'
                 and p.verification_status = 'approved' and p.account_status = 'active') workers,
             (select count(*) from public.jobs j where j.category_id = c.id and j.phase = s.phase and j.status <> 'draft'
                 and j.posted_at >= now() - interval '30 days') jobs_30d
        from public.categories c cross join public.service_areas s $q$],
    ['workers_coverage_grid_v2', $q$
      with cov as (
        select wc.category_id, wa.phase, count(distinct wc.worker_id) workers
          from public.worker_categories wc
          join public.worker_areas wa on wa.worker_id = wc.worker_id
          join public.profiles p on p.id = wc.worker_id
         where p.role = 'worker' and p.verification_status = 'approved' and p.account_status = 'active'
         group by 1, 2),
      dem as (
        select category_id, phase, count(*) jobs_30d from public.jobs
         where status <> 'draft' and posted_at >= now() - interval '30 days' group by 1, 2)
      select c.id category_id, s.phase, coalesce(cov.workers, 0) workers, coalesce(dem.jobs_30d, 0) jobs_30d
        from public.categories c cross join public.service_areas s
        left join cov on cov.category_id = c.id and cov.phase = s.phase
        left join dem on dem.category_id = c.id and dem.phase = s.phase $q$],
    ['workers_top_by_jobs_90d', $q$
      with done as (select accepted_worker_id w, count(*) n from public.jobs
                     where completed_at >= now() - interval '90 days' group by 1)
      select p.id, p.full_name, d.n from done d join public.profiles p on p.id = d.w and p.account_status = 'active'
       where d.n >= 10 order by d.n desc, p.id limit 10 $q$],
    ['workers_top_by_rating_bayes', $q$
      with rv as (select worker_id w, count(*) n, avg((behaviour + completeness + quality) / 3.0) a
                    from public.reviews where hidden_at is null group by 1),
           g as (select avg((behaviour + completeness + quality) / 3.0) m from public.reviews where hidden_at is null)
      select p.id, p.full_name, rv.n, round(rv.a, 2) avg, round((rv.n * rv.a + 10 * g.m) / (rv.n + 10), 3) score
        from rv join public.profiles p on p.id = rv.w and p.account_status = 'active' cross join g
       where rv.n >= 5 order by score desc, rv.n desc, p.id limit 10 $q$],
    ['money_fees_monthly_24m', $q$
      select m, sum(accrued) accrued, sum(waived) waived, sum(collected) collected from (
        select date_trunc('month', accrued_at at time zone 'Asia/Karachi') m, amount accrued, 0 waived, 0 collected
          from public.worker_dues where accrued_at >= now() - interval '24 months'
        union all select date_trunc('month', waived_at at time zone 'Asia/Karachi'), 0, amount, 0
          from public.worker_dues where waived_at >= now() - interval '24 months'
        union all select date_trunc('month', decided_at at time zone 'Asia/Karachi'), 0, 0, amount
          from public.dues_payments where status = 'confirmed' and decided_at >= now() - interval '24 months') x
      group by m $q$],
    ['money_outstanding_now', $q$ select private.dashboard_fees() f $q$],
    ['money_accepted_job_value_24m', $q$
      select date_trunc('month', q.decided_at at time zone 'Asia/Karachi') m, sum(q.total) value, count(*) n
        from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
       where q.decided_at >= now() - interval '24 months' group by 1 $q$],
    ['quality_ratings_monthly_12m', $q$
      select date_trunc('month', created_at at time zone 'Asia/Karachi') m, count(*) n,
             round(avg((behaviour + completeness + quality) / 3.0), 2) avg,
             count(*) filter (where (behaviour + completeness + quality) >= 14) top, count(*) filter (where (behaviour + completeness + quality) <= 6) low
        from public.reviews where hidden_at is null and created_at >= now() - interval '12 months' group by 1 $q$],
    ['quality_reports_monthly_12m', $q$
      select date_trunc('month', created_at at time zone 'Asia/Karachi') m, count(*) n, count(*) filter (where kind = 'unsafe') unsafe,
             percentile_cont(0.5) within group (order by extract(epoch from resolved_at - created_at)) filter (where resolved_at is not null) median_resolve
        from public.reports where created_at >= now() - interval '12 months' group by 1 $q$]
  ];
begin
  -- Second guard (the first is the linked folder): the owner's DEV worker must not exist here.
  if exists (select 1 from public.profiles where full_name = 'SYED ABDULLAH ALI') then
    raise exception 'refusing: this looks like DEV';
  end if;
  t0 := clock_timestamp();
  select array_agg(id order by id) into v_cats from public.categories;
  select array_agg(phase order by phase) into v_phases from public.service_areas;

  foreach v_tbl in array array['profiles', 'jobs', 'quotes', 'reviews', 'worker_dues', 'dues_payments', 'reports', 'job_events',
                               'addresses', 'worker_categories', 'worker_areas', 'verification_decisions'] loop
    begin
      execute format('alter table public.%I disable trigger user', v_tbl);
    exception when others then
      raise notice 'triggers stay on for %', v_tbl;
    end;
  end loop;

  -- people
  create temp table pw as
    select gen_random_uuid() id, n, now() - (random() * 730) * interval '1 day' created_at,
           (case when n % 10 = 0 then 'pending' when n % 37 = 0 then 'rejected' else 'approved' end)::public.verification_status vs,
           (case when n % 25 = 0 then 'suspended' else 'active' end)::public.account_status acc
      from generate_series(1, 400) n;
  create temp table pr as
    select gen_random_uuid() id, gen_random_uuid() addr_id, n, now() - (random() * 730) * interval '1 day' created_at,
           v_phases[1 + (n % cardinality(v_phases))] phase
      from generate_series(1, 3000) n;
  insert into auth.users (id, aud, role)
    select v_admin, 'authenticated', 'authenticated'
    union all select id, 'authenticated', 'authenticated' from pw
    union all select id, 'authenticated', 'authenticated' from pr;
  insert into public.profiles (id, role, full_name, verification_status, account_status, suspended_at, created_at)
    select v_admin, 'admin'::public.user_role, 'Perf Admin', 'approved'::public.verification_status, 'active'::public.account_status, null::timestamptz, now()
    union all select id, 'worker'::public.user_role, 'Perf Worker ' || n, vs, acc, case when acc = 'suspended' then now() end, created_at from pw
    union all select id, 'resident'::public.user_role, 'Perf Resident ' || n, 'approved'::public.verification_status, 'active'::public.account_status, null::timestamptz, created_at from pr;
  insert into public.worker_categories (worker_id, category_id)
    select id, v_cats[1 + (n % cardinality(v_cats))] from pw
    union select id, v_cats[1 + ((n * 3 + 1) % cardinality(v_cats))] from pw where n % 2 = 0;
  insert into public.worker_areas (worker_id, phase)
    select id, v_phases[1 + (n % cardinality(v_phases))] from pw
    union select id, v_phases[1 + ((n * 5 + 2) % cardinality(v_phases))] from pw where n % 3 = 0;
  insert into public.verification_decisions (profile_id, decision, reason, checklist, decided_by, decided_at)
    select id, case when vs = 'rejected' then 'reject' else 'approve' end::public.verification_decision, 'perf', '{}'::jsonb, v_admin,
           created_at + (random() * 5) * interval '1 day'
      from pw where vs in ('approved', 'rejected');
  insert into public.addresses (id, resident_id, phase, lane, plot_no)
    select addr_id, id, phase, 'Lane 1', 'P-' || n from pr;

  -- 40,000 jobs over 24 months
  create temp table pj as
    select gen_random_uuid() id, gen_random_uuid() qid, gen_random_uuid() qid2, g.n, r.id resident_id, r.addr_id, r.phase,
           v_cats[1 + (g.n % cardinality(v_cats))] category_id, w.id worker_id, w2.id worker2_id,
           now() - (random() * 730) * interval '1 day' posted_at, random() rs,
           (1000 + floor(random() * 9000))::int labour, floor(random() * 3000)::int materials
      from generate_series(1, 40000) g(n)
      join pr r on r.n = 1 + (g.n % 3000)
      join pw w on w.n = 1 + ((g.n * 7) % 400)
      join pw w2 on w2.n = 1 + ((g.n * 13 + 5) % 400);
  create temp table pj2 as
    select pj.*,
           (case when rs < 0.15 then 'expired' when rs < 0.23 then 'cancelled' when rs < 0.26 then 'open'
                 when rs < 0.31 then 'scheduled' when rs < 0.33 then 'in_progress' when rs < 0.38 then 'completed'
                 when rs < 0.68 then 'cash_collected' else 'reviewed' end)::public.job_status status,
           (rs >= 0.19 and rs < 0.23) or rs >= 0.26 accepted,
           (rs < 0.075) or (rs >= 0.15) quoted,
           posted_at + (random() * 20) * interval '1 hour' q_at,
           posted_at + (24 + random() * 48) * interval '1 hour' sched
      from pj;
  alter table pj2 add column started_at timestamptz, add column completed_at timestamptz;
  update pj2 set started_at = sched + (random() * 3) * interval '1 hour' where status in ('in_progress', 'completed', 'cash_collected', 'reviewed');
  update pj2 set completed_at = started_at + (1 + random() * 5) * interval '1 hour' where status in ('completed', 'cash_collected', 'reviewed');

  insert into public.jobs (id, resident_id, category_id, address_id, phase, lane, title, description, status, posted_at,
                           accepted_worker_id, scheduled_start, scheduled_end, started_at, completed_at, created_at, cancel_reason)
    select id, resident_id, category_id, addr_id, phase, 'Lane 1', 'Perf job ' || n, '', status, posted_at,
           case when accepted then worker_id end, case when accepted then sched end, case when accepted then sched + interval '1 hour' end,
           started_at, completed_at, posted_at, case when status = 'cancelled' then 'perf' end
      from pj2;
  insert into public.quotes (id, job_id, worker_id, labour, materials, other_amount, visit_start, visit_end, status, created_at, decided_at, dha_fee)
    select qid, id, worker_id, labour, materials, 0, sched, sched + interval '1 hour',
           (case when accepted then 'accepted' when status = 'expired' then 'expired' else 'rejected' end)::public.quote_status,
           q_at, case when status <> 'expired' then q_at + interval '2 hours' end, labour / 10
      from pj2 where quoted
    union all
    select qid2, id, worker2_id, labour + 500, materials, 0, sched, sched + interval '1 hour',
           (case when status = 'expired' then 'expired' else 'not_selected' end)::public.quote_status,
           q_at + interval '30 minutes', case when status <> 'expired' then q_at + interval '2 hours' end, (labour + 500) / 10
      from pj2 where quoted and worker2_id <> worker_id and n % 5 < 2;
  update public.jobs j set accepted_quote_id = p.qid from pj2 p where p.id = j.id and p.accepted;

  insert into public.job_events (job_id, event_type, created_at)
    select id, 'posted', posted_at from pj2
    union all select id, 'quote_accepted', q_at + interval '2 hours' from pj2 where accepted
    union all select id, 'started', started_at from pj2 where started_at is not null
    union all select id, 'completed', completed_at from pj2 where completed_at is not null
    union all select id, 'cash_collected', completed_at + interval '2 hours' from pj2 where status in ('cash_collected', 'reviewed')
    union all select id, 'cancelled', posted_at + interval '30 hours' from pj2 where status = 'cancelled'
    union all select id, 'expired', posted_at + interval '24 hours' from pj2 where status = 'expired';

  insert into public.reviews (job_id, resident_id, worker_id, behaviour, completeness, quality, hire_again, created_at, hidden_at, hidden_by, hidden_reason)
    select id, resident_id, worker_id, 3 + floor(random() * 3)::int, 2 + floor(random() * 4)::int, 3 + floor(random() * 3)::int, random() > 0.1,
           completed_at + interval '1 day',
           case when n % 50 = 0 then completed_at + interval '2 days' end, case when n % 50 = 0 then v_admin end, case when n % 50 = 0 then 'perf' end
      from pj2 where status = 'reviewed';

  insert into public.worker_dues (worker_id, job_id, quote_id, amount, accrued_at, due_at, waived_at, waived_by, waive_reason)
    select worker_id, id, qid, greatest(1, labour / 10), completed_at + interval '2 hours', completed_at + interval '7 days',
           case when n % 33 = 0 then completed_at + interval '3 days' end, case when n % 33 = 0 then v_admin end, case when n % 33 = 0 then 'perf' end
      from pj2 where status in ('cash_collected', 'reviewed');

  insert into public.dues_payments (worker_id, amount, method, status, created_by, created_at, decided_by, decided_at)
    select w.id, 100 + floor(random() * 1900)::int, 'office_cash',
           case when g % 20 = 0 then 'rejected' when g % 10 = 0 then 'pending' else 'confirmed' end,
           v_admin, ts, case when g % 10 <> 0 then v_admin end, case when g % 10 <> 0 then ts + interval '1 day' end
      from (select g, now() - (random() * 720) * interval '1 day' ts from generate_series(1, 9000) g) x
      join pw w on w.n = 1 + (x.g % 400);

  insert into public.reports (code, job_id, reporter_id, against_id, reporter_role, kind, reason_text, status, action, created_at, resolved_at, system_generated)
    select 'PERF-' || n, id, resident_id, worker_id, 'resident',
           (array['unsafe', 'cash_price', 'no_show', 'poor_work', 'rude_damage', 'other'])[1 + n % 6]::public.report_kind, 'perf',
           (case when n % 5 = 0 then 'new' else 'resolved' end)::public.report_status,
           case when n % 5 <> 0 then (case when n % 7 = 0 then 'warning' else 'no_action' end)::public.report_action end,
           completed_at + interval '1 day', case when n % 5 <> 0 then completed_at + (1 + random() * 10) * interval '1 day' end, false
      from pj2 where status in ('cash_collected', 'reviewed') and n % 15 = 0;

  foreach v_tbl in array array['profiles', 'jobs', 'quotes', 'reviews', 'worker_dues', 'dues_payments', 'reports', 'job_events',
                               'addresses', 'worker_categories', 'worker_areas', 'verification_decisions'] loop
    execute format('analyze public.%I', v_tbl);
  end loop;
  v_seed_ms := round(extract(epoch from clock_timestamp() - t0) * 1000);

  select jsonb_build_object(
    'jobs', (select count(*) from public.jobs), 'quotes', (select count(*) from public.quotes),
    'job_events', (select count(*) from public.job_events), 'reviews', (select count(*) from public.reviews),
    'worker_dues', (select count(*) from public.worker_dues), 'dues_payments', (select count(*) from public.dues_payments),
    'reports', (select count(*) from public.reports), 'profiles', (select count(*) from public.profiles),
    'seed_ms', v_seed_ms) into v_counts;

  foreach v_tbl in array array['profiles', 'jobs', 'quotes', 'reviews', 'worker_dues', 'dues_payments', 'reports', 'job_events',
                               'addresses', 'worker_categories', 'worker_areas', 'verification_decisions'] loop
    begin execute format('alter table public.%I enable trigger user', v_tbl); exception when others then null; end;
  end loop;
  raise notice 'SEEDED %', v_counts;
end;
$perf$;

select count(*) jobs from public.jobs;
