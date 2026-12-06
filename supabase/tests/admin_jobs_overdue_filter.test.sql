-- Migration 0106: admin_jobs_list(p_stage => 'overdue') returns exactly the overdue visits the dashboard counts.
-- jc: three hours late (listed). jd: ninety minutes late (not yet). je: open, no quote. jf: three hours late but already flagged stuck (the dashboard
-- lists it as stuck, so it is NOT in the overdue count or this filter). jg: three hours late with a pending cancellation request (also left out).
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
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '03009990002', 'approved');
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000000b1');
insert into public.worker_categories (worker_id, category_id) values ('00000000-0000-0000-0000-0000000000b1', 1);
insert into public.worker_areas (worker_id, phase) values ('00000000-0000-0000-0000-0000000000b1', 6);
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

create function tests.make_job(p_title text, p_n text, p_date date) returns uuid language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing', 'scheduled'::public.job_urgency,
                                 p_date, null, null, null, array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;

create temp table k as select (now() at time zone 'Asia/Karachi')::date + 1 as d;
create temp table w as select ((k.d + time '15:00') at time zone 'Asia/Karachi') as t15 from k;
create temp table t as select
  tests.make_job('Three hours late', '1', (select d from k)) as jc,
  tests.make_job('Ninety minutes late', '2', (select d from k)) as jd,
  tests.make_job('Open, no quote', '3', (select d from k)) as je,
  tests.make_job('Late but stuck', '4', (select d from k)) as jf,
  tests.make_job('Late with a cancellation request', '5', (select d from k)) as jg;
grant select on k, w, t to authenticated;

select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.accept_job((select jc from t), 1000, 0, null, null, (select t15 from w));
select public.accept_job((select jd from t), 1100, 0, null, null, (select t15 from w));
select public.accept_job((select jf from t), 1200, 0, null, null, (select t15 from w));
select public.accept_job((select jg from t), 1300, 0, null, null, (select t15 from w));
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.accept_quote((select id from public.resident_quotes where job_id = (select jc from t)), 0::smallint);
select public.accept_quote((select id from public.resident_quotes where job_id = (select jd from t)), 0::smallint);
select public.accept_quote((select id from public.resident_quotes where job_id = (select jf from t)), 0::smallint);
select public.accept_quote((select id from public.resident_quotes where job_id = (select jg from t)), 0::smallint);
select tests.back();
update public.jobs set scheduled_start = now() - interval '3 hours', scheduled_end = now() - interval '2 hours' where id in (select jc from t union select jf from t union select jg from t);
update public.jobs set scheduled_start = now() - interval '90 minutes', scheduled_end = now() - interval '30 minutes' where id = (select jd from t);
update public.jobs set stuck_since = now() - interval '1 hour', stuck_reason = 'scheduled_not_started' where id = (select jf from t);
insert into public.cancellation_requests (job_id, requester_id, requester_role, reason_code)
  values ((select jg from t), '00000000-0000-0000-0000-0000000000b1', 'worker', 'other');

-- 1. Wrong callers still refused
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_jobs_list(p_stage => 'overdue')$$, '42501', 'not available', 'a password-only admin is refused');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.admin_jobs_list(p_stage => 'overdue')$$, '42501', 'not available', 'a resident is refused');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_jobs_list(p_stage => 'overdue')$$, '42501', 'not available', 'a worker is refused');
select tests.back();
select is(has_function_privilege('anon', 'public.admin_jobs_list(public.job_status, smallint, smallint, boolean, text, integer, integer, text)', 'execute'), false, 'anon cannot run admin_jobs_list');

-- 2. The overdue filter
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select (public.admin_jobs_list(p_stage => 'overdue') ->> 'total')::int), 1, 'overdue: exactly one job (the three-hours-late one)');
select is((select public.admin_jobs_list(p_stage => 'overdue') -> 'rows' -> 0 ->> 'id'), (select jc::text from t), 'overdue: it is jc');
select is((select (public.admin_jobs_list(p_stage => 'overdue') ->> 'total')::int),
          (select (public.admin_dashboard('today') -> 'today_ops' ->> 'overdue')::int), 'overdue: the same number as the dashboard card counts');
select is((select count(*)::int from jsonb_array_elements(public.admin_jobs_list(p_stage => 'overdue') -> 'rows') r where r ->> 'id' = (select jd::text from t)), 0, 'ninety minutes late is not listed');
select is((select count(*)::int from jsonb_array_elements(public.admin_jobs_list(p_stage => 'overdue') -> 'rows') r where r ->> 'id' = (select jf::text from t)), 0, 'a stuck job is not listed (the dashboard lists it as stuck)');
select is((select count(*)::int from jsonb_array_elements(public.admin_jobs_list(p_stage => 'overdue') -> 'rows') r where r ->> 'id' = (select jg::text from t)), 0, 'a job with a pending cancellation request is not listed');
select is((select count(*)::int from jsonb_array_elements(public.admin_jobs_list(p_stage => 'overdue') -> 'rows') r where r ->> 'id' = (select je::text from t)), 0, 'an open job is not listed');

-- 3. It combines with the other filters, and the older stages are unchanged
select is((select (public.admin_jobs_list(p_stage => 'overdue', p_phase => 6::smallint) ->> 'total')::int), 1, 'overdue and phase 6');
select is((select (public.admin_jobs_list(p_stage => 'overdue', p_phase => 5::smallint) ->> 'total')::int), 0, 'overdue and another phase is empty');
select is((select (public.admin_jobs_list(p_stage => 'overdue', p_search => 'Three hours') ->> 'total')::int), 1, 'overdue and a search that matches');
select is((select (public.admin_jobs_list(p_stage => 'overdue', p_search => 'Ninety') ->> 'total')::int), 0, 'overdue and a search for a job that is not overdue');
select is((select (public.admin_jobs_list(p_stage => 'scheduled') ->> 'total')::int), 4, 'scheduled stage still lists all four scheduled jobs');
select is((select (public.admin_jobs_list(p_stage => 'open') ->> 'total')::int), 1, 'open stage still lists the open job');
select is((select (public.admin_jobs_list() ->> 'total')::int), 5, 'no filter still lists every job');
select throws_ok($$select public.admin_jobs_list(p_stage => 'nonsense')$$, '22023', 'unknown stage', 'an unknown stage is still refused');
select tests.back();

select * from finish();
rollback;
