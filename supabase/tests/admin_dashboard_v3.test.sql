-- Migration 0094: admin_dashboard v3 = overdue visits in Needs attention, Today's operations (Karachi day, upcoming schedule) and the
-- DHA fee snapshot. Everything runs as the app roles (verified admin, resident, worker, anon), never as the database owner.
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

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'admin@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'res2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin', 'Staff A', 'admin@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'resident', 'Rida Resident', 'res@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'resident', 'Sana Resident', 'res2@test.dev', '03001110002', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Ali Raza', 'w1@test.dev', '03213334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Khan', 'w2@test.dev', '03215556666', 'approved');
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into public.worker_categories (worker_id, category_id) values ('00000000-0000-0000-0000-0000000000b1', 1);
insert into public.worker_areas (worker_id, phase) values ('00000000-0000-0000-0000-0000000000b1', 6);
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000a101', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000a102', '00000000-0000-0000-0000-0000000000a1');
insert into public.admin_verified_sessions (session_id, user_id) values ('00000000-0000-0000-0000-00000000a101', '00000000-0000-0000-0000-0000000000a1');

create function tests.make_job(p_resident uuid, p_title text, p_n text) returns uuid language plpgsql as $$
declare v_job uuid; v_addr uuid;
begin
  perform tests.act(p_resident);
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing today', 'asap', null, null, null, null,
                                 array[p_resident::text || '/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;

-- Twelve jobs, spread over two residents. t.n is the name used below.
create temp table t (n text primary key, id uuid);
insert into t select 'over',    tests.make_job('00000000-0000-0000-0000-0000000000c1', 'Overdue job', '1');
insert into t select 'edge',    tests.make_job('00000000-0000-0000-0000-0000000000c1', 'Not yet overdue', '2');
insert into t select 'done',    tests.make_job('00000000-0000-0000-0000-0000000000c1', 'Completed job', '3');
insert into t select 'canc',    tests.make_job('00000000-0000-0000-0000-0000000000c1', 'Cancelled job', '4');
insert into t select 'prog',    tests.make_job('00000000-0000-0000-0000-0000000000c1', 'In progress job', '5');
insert into t select 'creq',    tests.make_job('00000000-0000-0000-0000-0000000000c1', 'Cancellation requested', '6');
insert into t select 'rep',     tests.make_job('00000000-0000-0000-0000-0000000000c2', 'Reported job', '7');
insert into t select 'stuck',   tests.make_job('00000000-0000-0000-0000-0000000000c2', 'Stuck scheduled job', '8');
insert into t select 'nostart', tests.make_job('00000000-0000-0000-0000-0000000000c2', 'No start time', '9');
insert into t select 'soon',    tests.make_job('00000000-0000-0000-0000-0000000000c2', 'Visit in one hour', '10');
insert into t select 'later',   tests.make_job('00000000-0000-0000-0000-0000000000c2', 'Visit in three days', '11');
insert into t select 'open',    tests.make_job('00000000-0000-0000-0000-0000000000c2', 'Still open', '12');
grant select on t to authenticated;

-- Karachi day boundaries, worked out here the same way the database does (Karachi has no daylight saving time).
create temp table b as select
  (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi' as d0,
  (date_trunc('day', now() at time zone 'Asia/Karachi') + interval '1 day') at time zone 'Asia/Karachi' as d1;
grant select on b to authenticated;

-- Job states (as the database owner; the lifecycle rules are tested elsewhere) -----------------------------------------------
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() - interval '3 hours'
 where id = (select id from t where n = 'over');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() - interval '1 hour 50 minutes'
 where id = (select id from t where n = 'edge');
update public.jobs set status = 'completed', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() - interval '5 hours'
 where id = (select id from t where n = 'done');
update public.jobs set status = 'cancelled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() - interval '5 hours'
 where id = (select id from t where n = 'canc');
update public.jobs set status = 'in_progress', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() - interval '5 hours'
 where id = (select id from t where n = 'prog');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() - interval '4 hours'
 where id = (select id from t where n = 'creq');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() - interval '4 hours'
 where id = (select id from t where n = 'rep');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() - interval '30 hours',
       stuck_since = now() - interval '6 hours', stuck_reason = 'visit time passed'
 where id = (select id from t where n = 'stuck');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = null
 where id = (select id from t where n = 'nostart');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() + interval '1 hour'
 where id = (select id from t where n = 'soon');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b2', scheduled_start = now() + interval '3 days'
 where id = (select id from t where n = 'later');
insert into public.cancellation_requests (job_id, requester_id, requester_role, reason_code)
values ((select id from t where n = 'creq'), '00000000-0000-0000-0000-0000000000b1', 'worker', 'schedule_conflict');
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind)
values ((select id from t where n = 'rep'), '00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-0000000000b1', 'resident', 'no_show');

-- 1. Who may call it ------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a102');   -- admin, password only
select throws_ok($$select public.admin_dashboard()$$, '42501', 'not available', 'a password-only admin session is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000c1');
select throws_ok($$select public.admin_dashboard()$$, '42501', 'not available', 'a resident is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_dashboard()$$, '42501', 'not available', 'a worker is refused');
select tests.back();
select is(has_function_privilege('anon', 'public.admin_dashboard(text)', 'execute'), false, 'anon cannot run it');
select is(has_function_privilege('authenticated', 'private.overdue_visits()', 'execute'), false, 'the overdue helper is not callable by an app role');
select is(has_function_privilege('authenticated', 'private.dashboard_fees()', 'execute'), false, 'the fee helper is not callable by an app role');
select is(has_function_privilege('anon', 'private.dashboard_fees()', 'execute'), false, 'nor by anon');
select is((select count(*) from pg_proc where proname = 'admin_dashboard'), 1::bigint, 'still exactly one admin_dashboard');

-- 2. Overdue visits in Needs attention -------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a101');
create temp table d as select public.admin_dashboard('today') as j;
grant select on d to authenticated;
select is((select count(*) from d, jsonb_array_elements(j -> 'attention') e where e ->> 'kind' = 'overdue'), 2::bigint,
          'two overdue visits are listed (the late one and the late stuck one)');
select is((select e ->> 'id' from d, jsonb_array_elements(j -> 'attention') e where e ->> 'kind' = 'overdue' and e ->> 'id' = (select id::text from t where n = 'over')), (select id::text from t where n = 'over'),
          'it is the scheduled job whose agreed time was 3 hours ago');
select is((select e ->> 'priority' from d, jsonb_array_elements(j -> 'attention') e where e ->> 'kind' = 'overdue' and e ->> 'id' = (select id::text from t where n = 'over')), 'normal', 'normal priority');
select is((select e ->> 'status' from d, jsonb_array_elements(j -> 'attention') e where e ->> 'kind' = 'overdue' and e ->> 'id' = (select id::text from t where n = 'over')), 'Scheduled', 'status Scheduled');
select ok((select e ->> 'title' like '% is overdue' and e ->> 'person' = 'Ali Raza · for Rida Resident' from d, jsonb_array_elements(j -> 'attention') e where e ->> 'kind' = 'overdue' and e ->> 'id' = (select id::text from t where n = 'over')),
          'it names the worker and the resident');
select ok((select abs(extract(epoch from (e ->> 'since')::timestamptz - (select scheduled_start + interval '2 hours' from public.jobs where id = (select id from t where n = 'over')))) < 1
             from d, jsonb_array_elements(j -> 'attention') e where e ->> 'kind' = 'overdue' and e ->> 'id' = (select id::text from t where n = 'over')),
          'its waiting time starts when it became overdue (agreed time + 2 hours)');
select is((select count(*) from d, jsonb_array_elements(j -> 'attention') e where e ->> 'id' = (select id::text from t where n = 'edge')), 0::bigint,
          '1 h 50 min late is not overdue yet (the rule is more than 2 hours)');
select is((select count(*) from d, jsonb_array_elements(j -> 'attention') e where e ->> 'id' in (select id::text from t where n in ('done', 'canc', 'prog', 'open', 'nostart', 'soon', 'later'))), 0::bigint,
          'completed, cancelled, in progress, open, no start time and future visits are never overdue');
select is((select count(*) from d, jsonb_array_elements(j -> 'attention') e where e ->> 'id' = (select id::text from t where n = 'creq')), 0::bigint,
          'a late visit with a pending cancellation request is listed once, as the cancellation (not again as overdue)');
select is((select count(*) from d, jsonb_array_elements(j -> 'attention') e where e ->> 'kind' = 'cancellation'), 1::bigint, 'the cancellation request itself is still listed');
select is((select count(*) from d, jsonb_array_elements(j -> 'attention') e where e ->> 'kind' = 'report'), 1::bigint, 'the "worker did not come" report is listed');
select is((select count(*) from d, jsonb_array_elements(j -> 'attention') e where e ->> 'id' = (select id::text from t where n = 'rep') and e ->> 'kind' = 'overdue'), 0::bigint,
          'a late visit with an open report is not listed a second time as overdue');
select is((select count(*) from d, jsonb_array_elements(j -> 'attention') e where e ->> 'id' = (select id::text from t where n = 'stuck') and e ->> 'kind' = 'stuck'), 0::bigint,
          'a visit that is stuck AND past its time is not listed as stuck (0119) ...');
select is((select count(*) from d, jsonb_array_elements(j -> 'attention') e where e ->> 'id' = (select id::text from t where n = 'stuck') and e ->> 'kind' = 'overdue'), 1::bigint,
          '... but once, as overdue (the DW-2870 case)');
select is((select j ->> 'attention_total' from d), '4', 'attention_total = 2 overdue (one was stuck) + 1 cancellation + 1 report');
select is((select (j -> 'today_ops' ->> 'overdue')::int from d), 4, 'the overdue tile counts every late visit (the shared rule), also those listed under a cancellation or report');

-- 3. Today's operations (Karachi day) --------------------------------------------------------------------------------------------
select tests.back();
-- four more scheduled visits around the Karachi midnight edges
insert into t select 'edge_in1',  tests.make_job('00000000-0000-0000-0000-0000000000c1', 'Edge start of day', '13');
insert into t select 'edge_in2',  tests.make_job('00000000-0000-0000-0000-0000000000c1', 'Edge end of day', '14');
insert into t select 'edge_out1', tests.make_job('00000000-0000-0000-0000-0000000000c2', 'Edge one second before', '15');
insert into t select 'edge_out2', tests.make_job('00000000-0000-0000-0000-0000000000c2', 'Edge midnight after', '16');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b2', scheduled_start = (select d0 from b)
 where id = (select id from t where n = 'edge_in1');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b2', scheduled_start = (select d1 from b) - interval '1 second'
 where id = (select id from t where n = 'edge_in2');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b2', scheduled_start = (select d0 from b) - interval '1 second'
 where id = (select id from t where n = 'edge_out1');
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b2', scheduled_start = (select d1 from b)
 where id = (select id from t where n = 'edge_out2');
-- completion events: today (counted), one second before Karachi midnight (not), and the same job twice (counted once)
insert into public.job_events (job_id, event_type, created_at) values
  ((select id from t where n = 'done'), 'completed', now()),
  ((select id from t where n = 'done'), 'completed', now()),
  ((select id from t where n = 'prog'), 'completed', (select d0 from b) - interval '1 second'),
  ((select id from t where n = 'canc'), 'posted', now());
-- Since 0112 the dashboard counts jobs.completed_at (the events above stay, to prove they are no longer what is counted):
-- today (counted) and one second before Karachi midnight (not counted).
update public.jobs set completed_at = now() where id = (select id from t where n = 'done');
update public.jobs set completed_at = (select d0 from b) - interval '1 second' where id = (select id from t where n = 'nostart');
grant select on t to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a101');
create temp table d2 as select public.admin_dashboard('today') as j;
grant select on d2 to authenticated;
select ok((select (j -> 'today_ops' ->> 'scheduled_today')::int >= 2 from d2), 'the visits at 00:00:00 and 23:59:59 Karachi time are today');
select is((select (j -> 'today_ops' ->> 'scheduled_today')::int from d2),
          (select count(*)::int from public.jobs where status = 'scheduled'
             and (scheduled_start at time zone 'Asia/Karachi')::date = (now() at time zone 'Asia/Karachi')::date),
          'scheduled today = scheduled visits whose Karachi calendar date is today (not the second before, not midnight after)');
select is((select j -> 'today_ops' ->> 'in_progress' from d2), '1', 'one job in progress right now');
select is((select j -> 'today_ops' ->> 'completed_today' from d2), '1', 'completed today counts a job once however many events it has, and not yesterday''s Karachi time');
select is((select j -> 'jobs_today' ->> 'in_progress' from d2), '1', 'the old jobs_today key is unchanged');
select is((select j -> 'today_ops' ->> 'upcoming_total' from d2),
          (select count(*)::text from public.jobs where status = 'scheduled' and scheduled_start >= now()), 'upcoming total = scheduled visits from now on');
select is((select jsonb_array_length(j -> 'today_ops' -> 'upcoming') from d2), (select least(8, count(*))::int from public.jobs where status = 'scheduled' and scheduled_start >= now()),
          'the upcoming list holds the future scheduled visits (at most 8)');
select is((select (j -> 'today_ops' -> 'upcoming' -> 0 ->> 'id') from d2),
          (select id::text from public.jobs where status = 'scheduled' and scheduled_start >= now() order by scheduled_start, id limit 1), 'the next visit is first');
select ok((select bool_and((e ->> 'start')::timestamptz >= now()) from d2, jsonb_array_elements(j -> 'today_ops' -> 'upcoming') e), 'no overdue or past visit is in the upcoming list');
select ok((select coalesce(bool_and((a.s <= b.s)), true)
             from d2,
                  lateral (select (x.e ->> 'start')::timestamptz s, x.n from jsonb_array_elements(d2.j -> 'today_ops' -> 'upcoming') with ordinality x(e, n)) a
                  join lateral (select (y.e ->> 'start')::timestamptz s, y.n from jsonb_array_elements(d2.j -> 'today_ops' -> 'upcoming') with ordinality y(e, n)) b on b.n = a.n + 1),
          'earliest first');
select ok((select bool_and(e ? 'code' and e ? 'category' and e ? 'worker_name' and e ? 'resident_name' and e ? 'start' and e ? 'status' and e ->> 'status' = 'scheduled')
             from d2, jsonb_array_elements(j -> 'today_ops' -> 'upcoming') e), 'each row has code, category, worker, resident, start and status');
select is((select e ->> 'worker_name' from d2, jsonb_array_elements(j -> 'today_ops' -> 'upcoming') e where e ->> 'id' = (select id::text from t where n = 'soon')), 'Ali Raza', 'the worker is named');
select is((select e ->> 'resident_name' from d2, jsonb_array_elements(j -> 'today_ops' -> 'upcoming') e where e ->> 'id' = (select id::text from t where n = 'soon')), 'Sana Resident', 'the resident is named');
select ok((select position('0300' in (j -> 'today_ops')::text) = 0 and position('0321' in (j -> 'today_ops')::text) = 0 and position('0300111' in (j -> 'today_ops')::text) = 0 from d2),
          'no phone number in Today''s operations');
-- the period pills never change today's block
create temp table d3 as select public.admin_dashboard('90d') as j;
grant select on d3 to authenticated;
select is((select j -> 'today_ops' from d3), (select j -> 'today_ops' from d2), 'the chosen period does not change Today''s operations');
select tests.back();

-- 4. The DHA fee snapshot -------------------------------------------------------------------------------------------------------
-- Worker b1: dues 100 + 200, a waived 50. Confirmed payments 120 (today) and 30 (office cash, last month), pending 80, rejected 999.
-- Worker b2: due 60, confirmed 100 (so 40 credit), pending 25 (nothing is owed, so nothing is "awaiting").
insert into public.worker_dues (worker_id, job_id, amount, accrued_at, due_at) values
  ('00000000-0000-0000-0000-0000000000b1', (select id from t where n = 'done'), 100, now() - interval '5 days', now() + interval '1 day'),
  ('00000000-0000-0000-0000-0000000000b1', (select id from t where n = 'canc'), 200, now() - interval '4 days', now() + interval '2 days'),
  ('00000000-0000-0000-0000-0000000000b2', (select id from t where n = 'later'), 60, now() - interval '4 days', now() + interval '2 days');
insert into public.worker_dues (worker_id, job_id, amount, accrued_at, due_at, waived_at, waived_by, waive_reason, waived_amount) values
  ('00000000-0000-0000-0000-0000000000b1', (select id from t where n = 'prog'), 50, now() - interval '3 days', now() + interval '3 days', now(), '00000000-0000-0000-0000-0000000000a1', 'test', 50);
insert into public.dues_payments (worker_id, amount, method, reference, status, created_by, created_at, decided_by, decided_at) values
  ('00000000-0000-0000-0000-0000000000b1', 120, 'jazzcash', 'F-1', 'confirmed', '00000000-0000-0000-0000-0000000000b1', now(), '00000000-0000-0000-0000-0000000000a1', now()),
  ('00000000-0000-0000-0000-0000000000b1', 30, 'office_cash', null, 'confirmed', '00000000-0000-0000-0000-0000000000a1',
     (select d0 from b) - interval '40 days', '00000000-0000-0000-0000-0000000000a1', date_trunc('month', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi' - interval '1 second'),
  ('00000000-0000-0000-0000-0000000000b2', 100, 'bank', 'F-3', 'confirmed', '00000000-0000-0000-0000-0000000000b2', now(), '00000000-0000-0000-0000-0000000000a1', now());
insert into public.dues_payments (worker_id, amount, method, reference, status, created_by, created_at, decided_by, decided_at, decision_reason) values
  ('00000000-0000-0000-0000-0000000000b1', 999, 'easypaisa', 'F-X', 'rejected', '00000000-0000-0000-0000-0000000000b1', now(), '00000000-0000-0000-0000-0000000000a1', now(), 'not found');
insert into public.dues_payments (worker_id, amount, method, reference, status, created_by, created_at) values
  ('00000000-0000-0000-0000-0000000000b1', 80, 'jazzcash', 'F-4', 'pending', '00000000-0000-0000-0000-0000000000b1', now()),
  ('00000000-0000-0000-0000-0000000000b2', 25, 'jazzcash', 'F-5', 'pending', '00000000-0000-0000-0000-0000000000b2', now());

create temp table ref as select coalesce(sum(w.owed), 0)::int as owed, coalesce(sum(w.paid_total), 0)::int as paid from private.dues_workers(null) w;
grant select on ref to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a101');
create temp table f as select public.admin_dashboard('today') -> 'fees' as j;
grant select on f to authenticated;
select is((select j ->> 'generated' from f), '410', 'generated: every due ever created (350 + 60)');
select is((select j ->> 'waived' from f), '50', 'waived: the waived due');
select is((select j ->> 'waived_count' from f), '1', 'one waived due');
select is((select j ->> 'collected' from f), '250', 'collected: confirmed payments only (120 + 30 + 100); pending and the rejected 999 are not');
select is((select j ->> 'collected_today' from f), '220', 'collected today (Karachi day of the decision): 120 + 100');
select is((select j ->> 'collected_month' from f), '220', 'collected this Karachi month: last month''s 30 is not in it');
select is((select j ->> 'credit' from f), '40', 'credit: what worker b2 paid above what was owed');
select is((select j ->> 'awaiting' from f), '80', 'awaiting confirmation: 80 (b2''s 25 is not counted: they owe nothing, it would only be more credit)');
select is((select j ->> 'awaiting_count' from f), '2', 'but both waiting payments are counted as waiting for staff');
select is((select j ->> 'outstanding' from f), '70', 'outstanding: owed 150 minus the 80 already sent = 70 (no double counting)');
select is((select (j ->> 'generated')::int - (j ->> 'waived')::int from f),
          (select (j ->> 'collected')::int - (j ->> 'credit')::int + (j ->> 'awaiting')::int + (j ->> 'outstanding')::int from f),
          'the parts add up: generated - waived = (collected - credit) + awaiting + outstanding');
select is((select (j ->> 'outstanding')::int + (j ->> 'awaiting')::int from f),
          (select owed from ref), 'outstanding + awaiting = what the Dues page calls owed');
select is((select (j ->> 'collected')::int from f), (select paid from ref), 'collected = the Dues page paid total');

-- Worker cash never enters the fee numbers -----------------------------------------------------------------------------------------
select tests.back();
insert into public.cash_records (job_id, agreed_amount, worker_amount, worker_reason, worker_recorded_at, resident_amount, resident_confirmed_at, matched)
values ((select id from t where n = 'done'), 5000, 5000, null, now(), 5000, now(), true);
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a101');
select is((public.admin_dashboard('today') -> 'fees'), (select j from f), 'Rs 5,000 of cash a worker collected from a resident changes no fee number');
select ok((select position('5000' in j::text) = 0 from f), 'and 5000 appears nowhere in the fee block');
-- a confirmed payment does move the numbers, once
select tests.back();
update public.dues_payments set status = 'confirmed', decided_by = '00000000-0000-0000-0000-0000000000a1', decided_at = now() where reference = 'F-4';
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a101');
create temp table f2 as select public.admin_dashboard('today') -> 'fees' as j;
select is((select j ->> 'collected' from f2), '330', 'confirming the waiting 80 moves it to collected');
select is((select j ->> 'awaiting' from f2), '0', 'it is no longer awaiting');
select is((select j ->> 'outstanding' from f2), '70', 'and the outstanding amount stays 70: it was already counted once, not twice');
select is((select (j ->> 'generated')::int - (j ->> 'waived')::int from f2),
          (select (j ->> 'collected')::int - (j ->> 'credit')::int + (j ->> 'awaiting')::int + (j ->> 'outstanding')::int from f2), 'still adds up');
select ok((select bool_and(jsonb_typeof(v.value) = 'number') from f2, jsonb_each(f2.j) v), 'the fee block holds numbers only: no name, phone number or text');

-- 5. Nothing else changed ------------------------------------------------------------------------------------------------------------
select is((select count(*) from jsonb_object_keys(public.admin_dashboard('today')) k where k in
           ('workers_pending', 'residents_pending', 'reports_open', 'jobs_today', 'stages', 'period', 'attention', 'attention_total', 'activity', 'range', 'from')), 11::bigint,
          'every key of the earlier version is still there');
select tests.back();

select * from finish();
rollback;
