-- Migration 0127: admin_jobs_list(p_stage => 'scheduled_today') returns exactly the visits the dashboard card "Scheduled today" counts
-- (status scheduled, agreed start inside today's Asia/Karachi calendar day), at the day boundaries too.
-- j1: 09:00 today (in). j2: exactly 00:00 today (in, first instant). j3: 23:59 today (in, last minute). j4: exactly 00:00 tomorrow (out).
-- j5: 23:59 yesterday (out). j6: three days ahead (out). j7: open job, never scheduled (out).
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

-- 0147: one worker sends more than five quotes here
insert into public.app_settings (key, value) values ('worker_max_open_quotes', '0') on conflict (key) do update set value = excluded.value;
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

create temp table k as select
  (now() at time zone 'Asia/Karachi')::date + 1 as d,
  ((date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi') as day0;
create temp table w as select ((k.d + time '15:00') at time zone 'Asia/Karachi') as t15 from k;
create temp table t as select
  tests.make_job('Nine today', '1', (select d from k)) as j1,
  tests.make_job('Midnight today', '2', (select d from k)) as j2,
  tests.make_job('Last minute today', '3', (select d from k)) as j3,
  tests.make_job('Midnight tomorrow', '4', (select d from k)) as j4,
  tests.make_job('Yesterday late', '5', (select d from k)) as j5,
  tests.make_job('Three days ahead', '6', (select d from k)) as j6,
  tests.make_job('Open, never scheduled', '7', (select d from k)) as j7;
grant select on k, w, t to authenticated;

select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.accept_job((select j1 from t), 1000, 0, null, null, (select t15 from w));
select public.accept_job((select j2 from t), 1100, 0, null, null, (select t15 from w));
select public.accept_job((select j3 from t), 1200, 0, null, null, (select t15 from w));
select public.accept_job((select j4 from t), 1300, 0, null, null, (select t15 from w));
select public.accept_job((select j5 from t), 1400, 0, null, null, (select t15 from w));
select public.accept_job((select j6 from t), 1500, 0, null, null, (select t15 from w));
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.accept_quote((select id from public.resident_quotes where job_id = (select j1 from t)), 0::smallint);
select public.accept_quote((select id from public.resident_quotes where job_id = (select j2 from t)), 0::smallint);
select public.accept_quote((select id from public.resident_quotes where job_id = (select j3 from t)), 0::smallint);
select public.accept_quote((select id from public.resident_quotes where job_id = (select j4 from t)), 0::smallint);
select public.accept_quote((select id from public.resident_quotes where job_id = (select j5 from t)), 0::smallint);
select public.accept_quote((select id from public.resident_quotes where job_id = (select j6 from t)), 0::smallint);
select tests.back();
update public.jobs set scheduled_start = (select day0 + interval '9 hours' from k), scheduled_end = (select day0 + interval '10 hours' from k) where id = (select j1 from t);
update public.jobs set scheduled_start = (select day0 from k), scheduled_end = (select day0 + interval '1 hour' from k) where id = (select j2 from t);
update public.jobs set scheduled_start = (select day0 + interval '23 hours 59 minutes' from k), scheduled_end = (select day0 + interval '24 hours 59 minutes' from k) where id = (select j3 from t);
update public.jobs set scheduled_start = (select day0 + interval '1 day' from k), scheduled_end = (select day0 + interval '1 day 1 hour' from k) where id = (select j4 from t);
update public.jobs set scheduled_start = (select day0 - interval '1 minute' from k), scheduled_end = (select day0 + interval '59 minutes' from k) where id = (select j5 from t);
update public.jobs set scheduled_start = (select day0 + interval '3 days 9 hours' from k), scheduled_end = (select day0 + interval '3 days 10 hours' from k) where id = (select j6 from t);

-- 1. Wrong callers still refused
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_jobs_list(p_stage => 'scheduled_today')$$, '42501', 'not available', 'a password-only admin is refused');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.admin_jobs_list(p_stage => 'scheduled_today')$$, '42501', 'not available', 'a resident is refused');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_jobs_list(p_stage => 'scheduled_today')$$, '42501', 'not available', 'a worker is refused');
select tests.back();
select is(has_function_privilege('anon', 'public.admin_jobs_list(public.job_status, smallint, smallint, boolean, text, integer, integer, text, uuid, text)', 'execute'), false, 'anon cannot run admin_jobs_list');

-- 2. The today-only list
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select (public.admin_jobs_list(p_stage => 'scheduled_today') ->> 'total')::int), 3, 'scheduled today: j1 (09:00), j2 (00:00) and j3 (23:59)');
select set_eq($$select (r ->> 'id')::uuid from jsonb_array_elements(public.admin_jobs_list(p_stage => 'scheduled_today') -> 'rows') r$$,
              $$select j1 from t union all select j2 from t union all select j3 from t$$, 'scheduled today: exactly those three');
select is((select (public.admin_jobs_list(p_stage => 'scheduled_today') ->> 'total')::int),
          (select (public.admin_dashboard('today') -> 'today_ops' ->> 'scheduled_today')::int), 'the list has the same number as the dashboard card');
select is((select (public.admin_jobs_list(p_stage => 'scheduled_today') ->> 'total')::int),
          (select (public.admin_dashboard('7d') -> 'today_ops' ->> 'scheduled_today')::int), 'the card counts the same whatever period the dashboard shows');
select is((select count(*)::int from jsonb_array_elements(public.admin_jobs_list(p_stage => 'scheduled_today') -> 'rows') r where r ->> 'id' = (select j4::text from t)), 0, 'boundary: exactly 00:00 tomorrow is not today');
select is((select count(*)::int from jsonb_array_elements(public.admin_jobs_list(p_stage => 'scheduled_today') -> 'rows') r where r ->> 'id' = (select j5::text from t)), 0, 'boundary: 23:59 yesterday is not today');
select is((select count(*)::int from jsonb_array_elements(public.admin_jobs_list(p_stage => 'scheduled_today') -> 'rows') r where r ->> 'id' = (select j2::text from t)), 1, 'boundary: exactly 00:00 today is today');
select is((select count(*)::int from jsonb_array_elements(public.admin_jobs_list(p_stage => 'scheduled_today') -> 'rows') r where r ->> 'id' = (select j6::text from t)), 0, 'a visit three days ahead is not listed');
select is((select count(*)::int from jsonb_array_elements(public.admin_jobs_list(p_stage => 'scheduled_today') -> 'rows') r where r ->> 'id' = (select j7::text from t)), 0, 'an open job is not listed');

-- 3. A job that started is no longer "scheduled today" (the card counts status scheduled only), in both the card and the list
select tests.back();
update public.jobs set status = 'in_progress', started_at = now() where id = (select j1 from t);
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select (public.admin_jobs_list(p_stage => 'scheduled_today') ->> 'total')::int), 2, 'a visit that has started leaves the list');
select is((select (public.admin_jobs_list(p_stage => 'scheduled_today') ->> 'total')::int),
          (select (public.admin_dashboard('today') -> 'today_ops' ->> 'scheduled_today')::int), 'and the card follows it');

-- 4. It combines with the other filters; the older stages are unchanged
select is((select (public.admin_jobs_list(p_stage => 'scheduled_today', p_phase => 6::smallint) ->> 'total')::int), 2, 'scheduled today and phase 6');
select is((select (public.admin_jobs_list(p_stage => 'scheduled_today', p_phase => 5::smallint) ->> 'total')::int), 0, 'scheduled today and another phase is empty');
select is((select (public.admin_jobs_list(p_stage => 'scheduled_today', p_search => 'Midnight today') ->> 'total')::int), 1, 'scheduled today and a search that matches');
select is((select (public.admin_jobs_list(p_stage => 'scheduled_today', p_search => 'Three days') ->> 'total')::int), 0, 'scheduled today and a search for a job that is not today');
select is((select (public.admin_jobs_list(p_stage => 'scheduled') ->> 'total')::int), 5, 'the scheduled stage still lists every scheduled job (five, j1 has started)');
select is((select (public.admin_jobs_list(p_stage => 'open') ->> 'total')::int), 1, 'open stage still lists the open job');
select is((select (public.admin_jobs_list() ->> 'total')::int), 7, 'no filter still lists every job');
select throws_ok($$select public.admin_jobs_list(p_stage => 'nonsense')$$, '22023', 'unknown stage', 'an unknown stage is still refused');
select tests.back();

select * from finish();
rollback;
