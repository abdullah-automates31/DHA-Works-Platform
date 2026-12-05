-- Migration 0103: dashboard date filters (yesterday, this month, previous month, custom range) on public.admin_dashboard(p_range).
-- Karachi day and month boundaries (inclusive start, exclusive end), the four old periods unchanged, empty and refused ranges.
-- Expected counts are worked out a second way (Karachi calendar dates), never with the function's own arithmetic.
begin;
select no_plan();

create schema tests;
grant usage on schema tests to authenticated;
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
grant execute on function tests.act(uuid, uuid), tests.back() to authenticated;

-- c1 admin with a code-verified session; c2 admin with a password-only session; a1 resident; b1 worker.
insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev'),
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status, created_at) values
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '03009990001', 'approved', now() - interval '400 days'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '03009990002', 'approved', now() - interval '400 days'),
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '03001112222', 'approved', now() - interval '400 days'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved', now() - interval '400 days');
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

-- Workers registered at chosen instants. K0 = the start of today in Karachi, M0 = the start of this month in Karachi.
create temp table b as select
  (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi' as k0,
  (date_trunc('month', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi' as m0;
grant select on b to authenticated;
create function tests.mk(p_n int, p_created timestamptz) returns void language plpgsql as $$
declare
  v_id uuid := ('00000000-0000-0000-0000-0000000001' || lpad(p_n::text, 2, '0'))::uuid;
begin
  insert into auth.users (id, aud, role, email) values (v_id, 'authenticated', 'authenticated', 'n' || p_n || '@test.dev');
  insert into public.profiles (id, role, full_name, email, phone, verification_status, created_at)
  values (v_id, 'worker', 'N' || p_n, 'n' || p_n || '@test.dev', '0300555' || lpad(p_n::text, 4, '0'), 'approved', p_created);
end $$;
select tests.mk(1, (select k0 - interval '1 second' from b));                 -- last second of yesterday
select tests.mk(2, (select k0 - interval '1 day' from b));                    -- the first instant of yesterday
select tests.mk(3, (select k0 - interval '1 day' - interval '1 second' from b)); -- the day before yesterday, last second
select tests.mk(4, (select k0 from b));                                       -- the first instant of today
select tests.mk(5, (select k0 + interval '1 minute' from b));                 -- 00:01 in Karachi = the evening before in UTC
select tests.mk(6, (select m0 - interval '1 second' from b));                 -- last second of the previous month
select tests.mk(7, (select m0 from b));                                       -- the first instant of this month
select tests.mk(8, now() - interval '8 days');
select tests.mk(9, now() - interval '40 days');
select tests.mk(10, now() - interval '100 days');

-- 1. Wrong callers still get nothing -----------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_dashboard('yesterday')$$, '42501', 'not available', 'a password-only admin session is refused (yesterday)');
select throws_ok($$select public.admin_dashboard('custom:2026-12-01:2026-12-02')$$, '42501', 'not available', 'and for a custom range');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.admin_dashboard('this_month')$$, '42501', 'not available', 'a resident is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_dashboard('prev_month')$$, '42501', 'not available', 'a worker is refused');
select tests.back();

-- Expected counts, worked out as the database owner with Karachi calendar dates (a different formulation from the function's).
create temp table exp as select
  (select count(*)::int from public.profiles where role = 'worker' and (created_at at time zone 'Asia/Karachi')::date = (now() at time zone 'Asia/Karachi')::date - 1) as yday,
  (select count(*)::int from public.profiles where role = 'worker' and created_at >= (select k0 from b)) as today,
  (select count(*)::int from public.profiles where role = 'worker' and created_at >= now() - interval '7 days') as d7,
  (select count(*)::int from public.profiles where role = 'worker' and created_at >= now() - interval '30 days') as d30,
  (select count(*)::int from public.profiles where role = 'worker' and created_at >= now() - interval '90 days') as d90,
  (select count(*)::int from public.profiles where role = 'worker' and date_trunc('month', created_at at time zone 'Asia/Karachi') = date_trunc('month', now() at time zone 'Asia/Karachi')) as this_month,
  (select count(*)::int from public.profiles where role = 'worker' and date_trunc('month', created_at at time zone 'Asia/Karachi') = date_trunc('month', now() at time zone 'Asia/Karachi') - interval '1 month') as prev_month,
  (select count(*)::int from public.profiles where role = 'worker' and (created_at at time zone 'Asia/Karachi')::date between (now() at time zone 'Asia/Karachi')::date - 1 and (now() at time zone 'Asia/Karachi')::date) as yday_today;
grant select on exp to authenticated;

select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');

-- 2. Yesterday: the Karachi calendar day, start included, end excluded ---------------------------------------------------------
select is((public.admin_dashboard('yesterday') -> 'period' ->> 'workers_registered')::int,
          (select yday from exp),
          'yesterday counts the workers registered on the Karachi day before today');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('yesterday') -> 'activity') e where e ->> 'ref' = 'N1') = 1, 'the last second of yesterday is in yesterday');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('yesterday') -> 'activity') e where e ->> 'ref' = 'N2') = 1, 'the first instant of yesterday is in yesterday');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('yesterday') -> 'activity') e where e ->> 'ref' = 'N3') = 0, 'the last second of the day before is not');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('yesterday') -> 'activity') e where e ->> 'ref' in ('N4', 'N5')) = 0, 'and nothing from today leaks into yesterday');
select is((public.admin_dashboard('yesterday') ->> 'from')::timestamptz, (select k0 - interval '1 day' from b), 'the window starts at midnight Karachi yesterday (19:00 UTC the evening before)');
select is((public.admin_dashboard('yesterday') ->> 'to')::timestamptz, (select k0 from b), 'and ends at midnight Karachi today');
select is(public.admin_dashboard('yesterday') ->> 'range', 'yesterday', 'the period is echoed back');

-- 3. Today and the old periods are unchanged --------------------------------------------------------------------------------------
select is(public.admin_dashboard('today') -> 'to', 'null'::jsonb, 'today has no end (as before)');
select is((public.admin_dashboard('today') ->> 'from')::timestamptz, (select k0 from b), 'today starts at midnight Karachi');
select is((public.admin_dashboard('today') -> 'period' ->> 'workers_registered')::int,
          (select today from exp), 'today counts N4 and N5 (and anything later)');
select is((public.admin_dashboard('7d') -> 'period' ->> 'workers_registered')::int,
          (select d7 from exp), '7 days: as before');
select is((public.admin_dashboard('30d') -> 'period' ->> 'workers_registered')::int,
          (select d30 from exp), '30 days: as before');
select is((public.admin_dashboard('90d') -> 'period' ->> 'workers_registered')::int,
          (select d90 from exp), '90 days: as before');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('7d') -> 'activity') e where e ->> 'ref' = 'N8') = 0, 'N8 (8 days ago) is outside 7 days');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('30d') -> 'activity') e where e ->> 'ref' = 'N8') = 1, 'and inside 30 days');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('90d') -> 'activity') e where e ->> 'ref' = 'N10') = 0, 'N10 (100 days ago) is outside 90 days');
select is(public.admin_dashboard('7d') -> 'to', 'null'::jsonb, 'the rolling periods have no end');

-- 4. This month and previous month --------------------------------------------------------------------------------------------------
select is((public.admin_dashboard('this_month') -> 'period' ->> 'workers_registered')::int,
          (select this_month from exp),
          'this month counts the workers registered since the first of the Karachi month');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('this_month') -> 'activity') e where e ->> 'ref' = 'N7') = 1, 'the first instant of the month is in this month');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('this_month') -> 'activity') e where e ->> 'ref' = 'N6') = 0, 'the last second of the month before is not');
select is(public.admin_dashboard('this_month') -> 'to', 'null'::jsonb, 'this month has no end');
select is((public.admin_dashboard('prev_month') -> 'period' ->> 'workers_registered')::int,
          (select prev_month from exp),
          'previous month counts exactly the previous Karachi calendar month');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('prev_month') -> 'activity') e where e ->> 'ref' = 'N6') = 1, 'the last second of the previous month is in it');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('prev_month') -> 'activity') e where e ->> 'ref' = 'N7') = 0, 'the first instant of this month is not');
select is((public.admin_dashboard('prev_month') ->> 'to')::timestamptz, (select m0 from b), 'the previous month ends where this month starts');

-- 5. Custom range: whole Karachi days, both ends included ------------------------------------------------------------------------
create temp table dd as select ((now() at time zone 'Asia/Karachi')::date) as today, ((now() at time zone 'Asia/Karachi')::date - 1) as yday;
grant select on dd to authenticated;
select is((public.admin_dashboard('custom:' || (select yday from dd)::text || ':' || (select yday from dd)::text) -> 'period' ->> 'workers_registered')::int,
          (public.admin_dashboard('yesterday') -> 'period' ->> 'workers_registered')::int, 'a custom range of yesterday only equals Yesterday');
select is((public.admin_dashboard('custom:' || (select yday from dd)::text || ':' || (select today from dd)::text) -> 'period' ->> 'workers_registered')::int,
          (select yday_today from exp),
          'yesterday to today, both days included');
select ok((select count(*) from jsonb_array_elements(public.admin_dashboard('custom:' || (select today from dd)::text || ':' || (select today from dd)::text) -> 'activity') e where e ->> 'ref' = 'N5') = 1,
          'a worker registered at 00:01 Karachi (the evening before in UTC) belongs to the Karachi day, not the UTC day');
select is((public.admin_dashboard('custom:' || (select today from dd)::text || ':' || (select today from dd)::text) ->> 'from')::timestamptz, (select k0 from b), 'one-day custom range starts at midnight Karachi');
select is((public.admin_dashboard('custom:' || (select today from dd)::text || ':' || (select today from dd)::text) ->> 'to')::timestamptz, (select k0 + interval '1 day' from b), 'and ends at midnight the next day');
select ok((public.admin_dashboard('custom:2026-12-01:2026-12-05') ->> 'range') = 'custom:2026-12-01:2026-12-05', 'the custom range is echoed back');
select is((public.admin_dashboard('custom:2026-12-01:2026-12-05') ->> 'from')::timestamptz, '2026-11-30 19:00:00+00'::timestamptz, '1 Dec 00:00 Karachi is 30 Nov 19:00 UTC');
select is((public.admin_dashboard('custom:2026-12-01:2026-12-05') ->> 'to')::timestamptz, '2026-12-05 19:00:00+00'::timestamptz, 'the end day is included: the window ends 6 Dec 00:00 Karachi');
select lives_ok($$select public.admin_dashboard('custom:2026-02-28:2026-03-01')$$, 'a range across the end of February works');
select lives_ok($$select public.admin_dashboard('custom:2025-01-01:2025-12-31')$$, 'a whole year (365 days) is allowed');

-- 6. Empty ranges are empty, not errors -------------------------------------------------------------------------------------------
select is((public.admin_dashboard('custom:2020-01-01:2020-01-31') -> 'period' ->> 'workers_registered')::int, 0, 'an old empty range counts zero registrations');
select is(jsonb_array_length(public.admin_dashboard('custom:2020-01-01:2020-01-31') -> 'activity'), 0, 'and has no activity');
select is((public.admin_dashboard('custom:2020-01-01:2020-01-31') -> 'period' ->> 'jobs_posted'), '0', 'no jobs posted');
select is(jsonb_array_length(public.admin_dashboard('custom:2090-01-01:2090-01-31') -> 'activity'), 0, 'a range in the future is empty too');

-- 7. Everything that is not a period is the same whatever period is chosen ------------------------------------------------------------
create temp table cmp as select
  public.admin_dashboard('today') as t, public.admin_dashboard('yesterday') as y, public.admin_dashboard('prev_month') as pm,
  public.admin_dashboard('custom:2020-01-01:2020-01-31') as c;
select is((select y -> 'stages' from cmp), (select t -> 'stages' from cmp), 'Jobs by stage does not change with the period');
select is((select pm -> 'fees' from cmp), (select t -> 'fees' from cmp), 'DHA fees do not change with the period');
select is((select c -> 'today_ops' from cmp), (select t -> 'today_ops' from cmp), 'Today''s operations do not change with the period');
select is((select c -> 'attention' from cmp), (select t -> 'attention' from cmp), 'Needs attention does not change with the period');
select is((select c ->> 'attention_total' from cmp), (select t ->> 'attention_total' from cmp), 'and neither does its total');
select is((select y -> 'workers_pending' from cmp), (select t -> 'workers_pending' from cmp), 'waiting applicants do not change with the period');
select is((select y -> 'reports_open' from cmp), (select t -> 'reports_open' from cmp), 'open reports do not change with the period');

-- 8. Refused periods -----------------------------------------------------------------------------------------------------------------
select throws_ok($$select public.admin_dashboard('1y')$$, '22023', 'unknown period', 'an unknown period is still refused');
select throws_ok($$select public.admin_dashboard('custom:2026-12-05:2026-12-01')$$, '22023', 'the start date is after the end date', 'a start after the end is refused');
select throws_ok($$select public.admin_dashboard('custom:2026-02-30:2026-03-01')$$, '22023', 'unknown period', 'an impossible date is refused');
select throws_ok($$select public.admin_dashboard('custom:2026-13-01:2026-13-02')$$, '22023', 'unknown period', 'an impossible month is refused');
select throws_ok($$select public.admin_dashboard('custom:2026-12-01')$$, '22023', 'unknown period', 'one date only is refused');
select throws_ok($$select public.admin_dashboard('custom:abc:def')$$, '22023', 'unknown period', 'text instead of dates is refused');
select throws_ok($$select public.admin_dashboard('custom:2024-01-01:2025-01-01')$$, '22023', 'choose at most one year, from 2020', 'more than a year is refused');
select throws_ok($$select public.admin_dashboard('custom:2019-12-01:2019-12-31')$$, '22023', 'choose at most one year, from 2020', 'before 2020 is refused');
select throws_ok($$select public.admin_dashboard('custom:2026-12-01:2026-12-05; drop table x')$$, '22023', 'unknown period', 'extra text after the dates is refused');
select throws_ok($$select public.admin_dashboard('Yesterday')$$, '22023', 'unknown period', 'periods are exact (no case guessing)');
select is(public.admin_dashboard(null) ->> 'range', 'today', 'no period still means today');
select tests.back();

-- 9. Still one function, still not open to anon -----------------------------------------------------------------------------------------
select is((select count(*) from pg_proc where proname = 'admin_dashboard'), 1::bigint, 'there is still exactly one admin_dashboard');
select is(has_function_privilege('anon', 'public.admin_dashboard(text)', 'execute'), false, 'anon cannot run it');
select is(has_function_privilege('authenticated', 'public.admin_dashboard(text)', 'execute'), true, 'signed-in callers reach it (and are then checked inside)');

select * from finish();
rollback;
