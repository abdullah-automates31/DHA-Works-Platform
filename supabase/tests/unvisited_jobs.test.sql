-- Migration 0088: a scheduled job nobody visited is closed automatically after N days (rule visit_auto_close_days, OFF = 0).
-- It is skipped while a cancellation request or an open report exists, both people are told, and the closed job cannot be quoted again.
begin;
select no_plan();

create schema tests;
grant usage on schema tests to authenticated;
create function tests.act(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $$;
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
grant execute on function tests.act(uuid), tests.back() to authenticated;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida One', 'res1@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'w2@test.dev', '03005556666', 'approved');
insert into public.worker_details (profile_id) values
  ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into public.worker_categories (worker_id, category_id) values
  ('00000000-0000-0000-0000-0000000000b1', 1), ('00000000-0000-0000-0000-0000000000b2', 1);
insert into public.worker_areas (worker_id, phase) values
  ('00000000-0000-0000-0000-0000000000b1', 6), ('00000000-0000-0000-0000-0000000000b2', 6);

-- A job posted with a customer time (the older shape), quoted by worker 1 without a time and accepted: it is scheduled.
create function tests.scheduled_job(p_title text, p_n text) returns uuid
language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
  v_day date := (now() at time zone 'Asia/Karachi')::date + 1;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing', 'scheduled'::public.job_urgency,
                                 v_day, time '14:00', time '15:00', null, array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.act('00000000-0000-0000-0000-0000000000b1');
  perform public.accept_job(v_job, 2000);
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  perform public.accept_quote((select id from public.resident_quotes where job_id = v_job));
  perform tests.back();
  return v_job;
end $$;

create temp table t as select
  tests.scheduled_job('Old unvisited', '1') as a,
  tests.scheduled_job('Old with a cancellation request', '2') as b,
  tests.scheduled_job('Old with an open report', '3') as c,
  tests.scheduled_job('Only two days old', '4') as d;
grant select on t to authenticated;
update public.jobs set scheduled_start = now() - interval '4 days', scheduled_end = now() - interval '4 days' + interval '1 hour'
 where id in (select a from t union select b from t union select c from t);
update public.jobs set scheduled_start = now() - interval '2 days', scheduled_end = now() - interval '2 days' + interval '1 hour' where id = (select d from t);

select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$ select public.request_cancellation((select b from t), 'worker_unavailable', 'nobody came') $$, 'the customer asks to cancel job B (the normal flow)');
select lives_ok($$ select public.file_report((select c from t), 'no_show', 'the worker did not come') $$, 'and reports job C as a no-show (the normal flow)');
select tests.back();

-- The rule is a normal editable rule, off by default ---------------------------------------------------------------------------------------------
select is((select count(*)::int from private.rule_registry() where key = 'visit_auto_close_days' and grp = 'jobs' and def = 0), 1, 'the rule exists under Jobs and booking and defaults to 0 (never)');
select is(private.close_unvisited_jobs(), 0, 'with the rule at 0 nothing is closed');
select is((select count(*)::int from public.jobs where id in (select a from t union select b from t union select c from t union select d from t) and status = 'scheduled'), 4, 'all four jobs are still scheduled');

-- Switched on: 3 days -----------------------------------------------------------------------------------------------------------------------------
insert into public.app_settings (key, value) values ('visit_auto_close_days', '3'::jsonb) on conflict (key) do update set value = excluded.value;
select is(private.close_unvisited_jobs(), 1, 'with 3 days only the old unvisited job is closed');
select is((select status::text from public.jobs where id = (select a from t)), 'expired', 'job A is closed as expired');
select is((select status::text from public.jobs where id = (select b from t)), 'scheduled', 'job B stays: a cancellation request is waiting for staff');
select is((select status::text from public.jobs where id = (select c from t)), 'scheduled', 'job C stays: a report is open');
select is((select status::text from public.jobs where id = (select d from t)), 'scheduled', 'job D stays: it is only two days old');
select is((select count(*)::int from public.job_events where job_id = (select a from t) and event_type = 'closed_no_visit'), 1, 'the closing is in the job history');
select is((select count(*)::int from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and type = 'job_closed_no_visit' and job_id = (select a from t)), 1, 'the customer is told');
select is((select count(*)::int from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'job_closed_no_visit' and job_id = (select a from t)), 1, 'and the worker');
select is((select agreed_amount from public.cash_records where job_id = (select a from t)), 2000, 'the agreed amount is kept (nothing was collected, so there is no DHA fee)');
select is((select count(*)::int from public.worker_dues where job_id = (select a from t)), 0, 'and no due exists for it');
select is(private.close_unvisited_jobs(), 0, 'a second run closes nothing more');

-- A closed job cannot be quoted again ----------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$ select public.accept_job((select a from t), 1500) $$, 'this job is not available', 'the same worker cannot quote the closed job again');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select throws_ok($$ select public.accept_job((select a from t), 1500) $$, 'this job is not available', 'nor can another worker');
select tests.back();

select is(has_function_privilege('authenticated', 'private.close_unvisited_jobs()', 'execute'), false, 'the sweep is not callable by the apps');

select * from finish();
rollback;
