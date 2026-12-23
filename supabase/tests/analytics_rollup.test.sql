-- Migration 0141: Overview from the daily table gives exactly the numbers of the live calculation, at every moment: after a refresh, after old days
-- changed, after missed nights, at Karachi midnight. private.analytics_jobs / analytics_money / analytics_jobs_series (0111) are the reference.
begin;
select no_plan();

create schema tests;
grant usage on schema tests to authenticated, anon;
create function tests.act(p_uid uuid, p_session uuid default null) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated', 'session_id', coalesce(p_session, p_uid))::text, true);
  execute 'set local role authenticated';
end $$;
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
grant execute on function tests.act(uuid, uuid), tests.back() to authenticated, anon;

-- 1. Closed to everyone ----------------------------------------------------------------------------------------------------------------
select ok(not has_table_privilege(r, t, p), r || ' has no ' || p || ' on ' || t)
  from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['private.analytics_daily', 'private.analytics_daily_state', 'private.analytics_dirty']) t,
       unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p;
select ok(not has_function_privilege(r, f, 'execute'), r || ' cannot run ' || f)
  from unnest(array['anon', 'authenticated', 'service_role']) r,
       unnest(array['private.refresh_analytics_daily(boolean)', 'private.analytics_days(date, date)', 'private.analytics_day_metrics(timestamptz, timestamptz)',
                    'private.analytics_overview_rollup(timestamptz, timestamptz, text)', 'private.analytics_mark(timestamptz[])']) f;
select ok(exists (select 1 from cron.job where jobname = 'dw-analytics-daily' and schedule = '20 19 * * *'), 'the nightly run is scheduled for 00:20 Karachi');
select is((select value from public.app_settings where key = 'analytics_rollup_enabled'), 'true'::jsonb, 'the table is used by default');

-- 2. Two years of mixed work, days with nothing, and jobs on the edge of Karachi midnight ------------------------------------------------
insert into auth.users (id, aud, role, email)
select ('00000000-0000-0000-0000-0000000141' || x)::uuid, 'authenticated', 'authenticated', x || '@rollup.test' from unnest(array['a1', 'c1', 'b1']) x;
insert into public.profiles (id, role, full_name, verification_status, account_status) values
  ('00000000-0000-0000-0000-0000000141a1', 'admin', 'Rollup Staff', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000141c1', 'resident', 'Rollup Resident', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000141b1', 'worker', 'Rollup Worker', 'approved', 'active');
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000141b1');
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-0000000141a2', '00000000-0000-0000-0000-0000000141a1'), ('00000000-0000-0000-0000-0000000141a3', '00000000-0000-0000-0000-0000000141a1');
insert into public.admin_verified_sessions (session_id, user_id, verified_at) values ('00000000-0000-0000-0000-0000000141a2', '00000000-0000-0000-0000-0000000141a1', now());

create function tests.today() returns timestamptz language sql stable as $$ select private.karachi_start(private.karachi_day(now())) $$;
-- one job with everything that can hang on it; i chooses its story
create function tests.story(i integer, p_posted timestamptz) returns uuid language plpgsql as $$
declare
  v uuid; q uuid; k integer := i % 12;
  v_done timestamptz := p_posted + make_interval(hours => 20 + (i * 7) % 90);
begin
  insert into public.jobs (resident_id, category_id, phase, lane, title, description, status, posted_at, created_at)
  values ('00000000-0000-0000-0000-0000000141c1', (select min(id) from public.categories), 6, 'Lane 4', 'Rollup ' || i, 'x', 'open', p_posted, p_posted) returning id into v;
  if k = 0 then return v; end if;                                                                 -- still open
  if k = 1 then update public.jobs set status = 'draft' where id = v; return v; end if;            -- a draft never counts
  if k = 2 then
    update public.jobs set status = 'expired' where id = v;
    insert into public.job_events (job_id, event_type, created_at) values (v, 'expired', p_posted + interval '1 day');
    return v;
  end if;
  insert into public.quotes (job_id, worker_id, labour, materials, other_amount, visit_start, visit_end, status, created_at, decided_at)
  values (v, '00000000-0000-0000-0000-0000000141b1', 1000 + i, i % 300, 0, p_posted + interval '1 day', p_posted + interval '1 day 1 hour', 'accepted',
          p_posted + make_interval(mins => 5 + i % 200), p_posted + make_interval(mins => 230 + i % 900)) returning id into q;
  update public.jobs set accepted_quote_id = q, accepted_worker_id = '00000000-0000-0000-0000-0000000141b1', status = 'scheduled', scheduled_start = p_posted + interval '1 day' where id = v;
  if k = 3 then
    update public.jobs set status = 'cancelled' where id = v;
    insert into public.job_events (job_id, event_type, created_at) values (v, case when i % 2 = 0 then 'cancelled' else 'cancelled_by_staff' end, p_posted + interval '2 days');
  elsif k = 4 then
    update public.jobs set status = 'expired' where id = v;
    insert into public.job_events (job_id, event_type, created_at) values (v, 'closed_no_visit', p_posted + interval '4 days');
  elsif k = 5 then
    update public.jobs set status = 'disputed' where id = v;
  elsif k > 6 then
    update public.jobs set status = 'completed', started_at = v_done - interval '95 minutes', completed_at = v_done where id = v;
    if k > 7 then
      insert into public.cash_records (job_id, agreed_amount, worker_amount, worker_recorded_at) values (v, 1000, 1000, v_done + interval '1 hour');
      insert into public.worker_dues (worker_id, job_id, amount, accrued_at, due_at) values ('00000000-0000-0000-0000-0000000141b1', v, 50 + i % 70, v_done + interval '1 hour', v_done + interval '5 days');
      insert into public.dues_payments (worker_id, amount, method, reference, status, created_by, created_at, decided_by, decided_at)
      values ('00000000-0000-0000-0000-0000000141b1', 40 + i % 9, (array['jazzcash', 'easypaisa', 'bank'])[1 + i % 3], 'RLP' || lpad(i::text, 6, '0'),
              case when i % 5 = 0 then 'rejected' else 'confirmed' end, '00000000-0000-0000-0000-0000000141b1', v_done, '00000000-0000-0000-0000-0000000141a1', v_done + interval '2 days');
    end if;
    if k > 8 then
      insert into public.reviews (job_id, resident_id, worker_id, behaviour, completeness, quality, hire_again, created_at)
      values (v, '00000000-0000-0000-0000-0000000141c1', '00000000-0000-0000-0000-0000000141b1', 1 + i % 5, 1 + i % 4, 5, true, v_done + interval '3 hours');
    end if;
  end if;
  return v;
end $$;
create temp table st (i integer primary key, id uuid);
-- every 41 hours over two years, but nothing 200 to 230 days ago
insert into st select i, tests.story(i, tests.today() - make_interval(hours => 41 * i)) from generate_series(1, 420) i where 41 * i not between 200 * 24 and 230 * 24;
-- the edges: the first moment of today, the last of yesterday, and both sides of the start of this month and of last month
insert into st select 1000 + n * 12 + 5, tests.story(1000 + n * 12 + 5, x) from (values
  (1, tests.today()), (2, tests.today() - interval '1 second'),
  (3, date_trunc('month', tests.today() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi'),
  (4, date_trunc('month', tests.today() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi' - interval '1 second'),
  (5, (date_trunc('month', tests.today() at time zone 'Asia/Karachi') - interval '1 month') at time zone 'Asia/Karachi'),
  (6, (date_trunc('month', tests.today() at time zone 'Asia/Karachi') - interval '1 month') at time zone 'Asia/Karachi' - interval '1 second')) e(n, x);

create function tests.live(f timestamptz, t timestamptz, g text) returns jsonb language sql stable as $$
  select jsonb_build_object('jobs', private.analytics_jobs(f, t) - 'by_category' - 'by_phase', 'money', private.analytics_money(f, t),
                            'series', private.analytics_jobs_series(f, t, g));
$$;
create temp table periods (r text primary key);
insert into periods select unnest(array['today', 'yesterday', '7d', '30d', '90d', '6m', '12m', '24m', 'this_month', 'prev_month', 'all']);
insert into periods select format('custom:%s:%s', private.karachi_day(now()) - a, private.karachi_day(now()) - b)
  from (values (225, 205), (400, 370), (731, 1), (3, 3), (60, 0)) v(a, b);
-- the periods that differ from the live calculation, current or previous window
create function tests.differences() returns text language sql stable as $$
  select coalesce(string_agg(p.r || case when a.x is distinct from a.y then ' now' else '' end || case when b.x is distinct from b.y then ' before' else '' end, ', '), 'none')
    from pg_temp.periods p cross join lateral private.analytics_window(p.r, now()) w
    cross join lateral (select private.analytics_overview_rollup(w.w_from, w.w_to, w.grain) as x, tests.live(w.w_from, w.w_to, w.grain) as y) a
    cross join lateral (select private.analytics_overview_rollup(w.p_from, w.p_to, w.grain) as x, tests.live(w.p_from, w.p_to, w.grain) as y) b
   where a.x is distinct from a.y or b.x is distinct from b.y;
$$;

select is(tests.differences(), 'none', 'before any refresh (every new day marked or not stored) all 16 periods equal the live calculation');
select private.refresh_analytics_daily(true);
select is((select complete_through from private.analytics_daily_state), private.karachi_day(now()) - 1, 'the table is complete up to yesterday, never today');
select is((select count(*) from private.analytics_dirty), 0::bigint, 'no mark is left');
select is((select max(day) from private.analytics_daily), private.karachi_day(now()) - 1, 'the last stored day is yesterday');
select is(tests.differences(), 'none', 'after a full refresh all 16 periods, with the period before each, equal the live calculation');
select ok((select (tests.live(w.w_from, w.w_to, 'month') -> 'jobs' ->> 'posted')::integer > 300 from private.analytics_window('24m', now()) w), '(and there is real work in them)');
select is((select (private.analytics_overview_rollup(w.w_from, w.w_to) -> 'jobs' ->> 'posted')::integer from pg_temp.periods p, private.analytics_window(p.r, now()) w where p.r like format('custom:%s:%%', private.karachi_day(now()) - 225)),
          0, 'a stretch of days with nothing answers 0');

-- The table is really what is read, and only for closed days
savepoint tamper;
update private.analytics_daily set amount = amount + 1000 where metric = 'posted' and day = private.karachi_day(now()) - 1;
select isnt(tests.differences(), 'none', 'a wrong stored number would be noticed by this comparison (the stored day is used)');
select is((select private.analytics_overview_rollup(w.w_from, w.w_to, w.grain) = tests.live(w.w_from, w.w_to, w.grain) from private.analytics_window('today', now()) w), true, 'today never comes from the table');
rollback to savepoint tamper;

-- 3. Old days change after the refresh: right at once, before any new refresh -------------------------------------------------------------
create function tests.job(p_i integer) returns uuid language sql stable as $$ select id from pg_temp.st where i = p_i $$;
select is((select count(*) from st where i in (300, 303, 304, 305, 306, 307, 309, 310, 311, 312, 313, 314)), 12::bigint, '(the jobs changed below exist)');
update public.jobs set status = 'completed', started_at = now() - interval '2 hours', completed_at = now() where id = tests.job(306);      -- a very late completion, posted long ago
select is(tests.differences(), 'none', 'a job posted long ago and completed today');
update public.jobs set completed_at = completed_at - interval '3 days' where id = tests.job(307);
update public.reviews set hidden_at = now(), hidden_by = '00000000-0000-0000-0000-0000000141a1', hidden_reason = 'test' where job_id = tests.job(309);
select is(tests.differences(), 'none', 'a hidden review and a corrected completion time');
update public.worker_dues set waived_at = now() - interval '40 days', waived_by = '00000000-0000-0000-0000-0000000141a1', waive_reason = 'test', waived_amount = amount where job_id = tests.job(310);
update public.dues_payments set status = 'rejected' where reference = 'RLP000311';
select is(tests.differences(), 'none', 'a waived due and a payment turned into a rejected one');
update public.jobs set status = 'cancelled' where id = tests.job(305);
update public.jobs set status = 'open', accepted_quote_id = null, accepted_worker_id = null where id = tests.job(303);
update public.quotes set decided_at = decided_at + interval '5 days', labour = labour + 777 where job_id = tests.job(304);
insert into public.job_events (job_id, event_type, created_at) values (tests.job(314), 'closed_no_visit', now());
insert into public.quotes (job_id, worker_id, labour, visit_start, visit_end, created_at) values (tests.job(300), '00000000-0000-0000-0000-0000000141b1', 5, now(), now() + interval '1 hour', now());
update public.jobs set status = 'open' where id = tests.job(313);
delete from public.dues_payments where reference = 'RLP000312';
delete from public.worker_dues where job_id = tests.job(312);
delete from public.cash_records where job_id = tests.job(311);
select is(tests.differences(), 'none', 'cancelled, replaced worker, changed quote, closed without a visit, first quote, a draft posted, deleted rows');
select ok((select count(distinct day) between 10 and 60 from private.analytics_dirty), 'only the touched days are marked');

-- the marks change nothing they should not: a reminder flag on a job is not an analytics change
create temp table marks as select count(*) as n from private.analytics_dirty;
update public.jobs set title = title || ' x' where id = tests.job(320);
select is((select count(*) from private.analytics_dirty), (select n from marks), 'a change without effect on the numbers leaves no mark');

select private.refresh_analytics_daily(false);
select is((select count(*) from private.analytics_dirty), 0::bigint, 'the nightly run clears the marks');
select is(tests.differences(), 'none', 'after the nightly run');
create temp table nightly as select day, metric, amount, (select array_agg(x order by x) from unnest(samples) x) as s from private.analytics_daily;
select private.refresh_analytics_daily(true);
select is((select count(*) from ((select * from nightly except select day, metric, amount, (select array_agg(x order by x) from unnest(samples) x) from private.analytics_daily)
                                  union all (select day, metric, amount, (select array_agg(x order by x) from unnest(samples) x) from private.analytics_daily except select * from nightly)) d), 0::bigint,
          'the nightly run and a full rebuild store the same rows');

-- 4. Missed nights, and an empty table --------------------------------------------------------------------------------------------------
delete from private.analytics_daily where day > private.karachi_day(now()) - 12;
update private.analytics_daily_state set complete_through = private.karachi_day(now()) - 12;
select is(tests.differences(), 'none', 'eleven missed nights: those days are calculated live');
select is(private.refresh_analytics_daily(false) ->> 'full', 'false', 'the next run catches up without a rebuild');
select is(tests.differences(), 'none', 'and is right');
delete from private.analytics_daily_state where true;
select is(tests.differences(), 'none', 'no state: everything is live');
select is(private.refresh_analytics_daily(false) ->> 'full', 'true', 'and the next run rebuilds');

-- Many scattered changed days: at most eight ranges, every changed day inside one, and still the right answer
select is((select count(*) from private.day_ranges(array(select '2026-01-01'::date + 20 * g from generate_series(1, 30) g))), 8::bigint, 'thirty scattered days are eight ranges');
select is((select count(*) from generate_series(1, 30) g where not exists (select 1 from private.day_ranges(array(select '2026-01-01'::date + 20 * h from generate_series(1, 30) h)) x where '2026-01-01'::date + 20 * g >= x.a and '2026-01-01'::date + 20 * g < x.b)), 0::bigint, 'and none is left out');
select is((select array_agg((a, b)::text) from private.day_ranges(array['2026-03-01', '2026-03-02', '2026-03-09', '2026-03-09']::date[])), array['(2026-03-01,2026-03-10)'], 'days a week apart share a range');
select is((select count(*) from private.day_ranges('{}')), 0::bigint, 'no day, no range');
insert into private.analytics_dirty select private.karachi_day(now()) - 19 * g from generate_series(1, 30) g;
select is(tests.differences(), 'none', 'thirty scattered changed days: right');
select private.refresh_analytics_daily(false);
select is(tests.differences(), 'none', 'and right after the nightly run');

-- 5. Karachi midnight --------------------------------------------------------------------------------------------------------------------
select is(private.karachi_day('2026-12-22 18:59:59.999999+00'), '2026-12-22'::date, '23:59:59 in Karachi is still that day');
select is(private.karachi_day('2026-12-22 19:00:00+00'), '2026-12-23'::date, '19:00 UTC is the next day');
select is((select array_agg(day order by day) from private.analytics_day_metrics(tests.today() - interval '1 second', tests.today() + interval '1 second') where metric = 'posted'),
          array[private.karachi_day(now()) - 1, private.karachi_day(now())], 'one second apart, two days');

-- 6. Through the real function: same answer with the table and without it, for a verified admin only ----------------------------------------
create temp table answers (r text, on_off text, j jsonb);
grant all on answers, periods to authenticated;
select tests.act('00000000-0000-0000-0000-0000000141a1', '00000000-0000-0000-0000-0000000141a2');
insert into answers select r, 'on', public.admin_analytics('overview', r) from periods;
select tests.back();
update public.app_settings set value = 'false' where key = 'analytics_rollup_enabled';
select tests.act('00000000-0000-0000-0000-0000000141a1', '00000000-0000-0000-0000-0000000141a2');
insert into answers select r, 'off', public.admin_analytics('overview', r) from periods;
select tests.back();
select is((select count(*) from answers a join answers b using (r) where a.on_off = 'on' and b.on_off = 'off' and a.j = b.j), 16::bigint, 'the whole Overview answer is identical for all 16 periods');
update public.app_settings set value = 'true' where key = 'analytics_rollup_enabled';

select tests.act('00000000-0000-0000-0000-0000000141a1', '00000000-0000-0000-0000-0000000141a3');
select throws_ok($$ select public.admin_analytics('overview', '12m') $$, '42501', null, 'an admin without the emailed code is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000141c1');
select throws_ok($$ select public.admin_analytics('overview', '12m') $$, '42501', null, 'a resident is refused');
select throws_ok($$ select * from private.analytics_daily $$, '42501', null, 'and cannot read the table');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000141b1');
select throws_ok($$ select public.admin_analytics('overview', '12m') $$, '42501', null, 'a worker is refused');
select tests.back();
set local role anon;
select throws_ok($$ select public.admin_analytics('overview', '12m') $$, '42501', null, 'anon is refused');
reset role;

select * from finish();
rollback;
