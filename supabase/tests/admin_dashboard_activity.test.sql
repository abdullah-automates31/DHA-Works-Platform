-- Migration 0101: the dashboard Recent activity lists a cancellation request being filed and a job flagged as stuck (5 Dec 2026 portal review).
-- Runs as the app roles; the events are written the way the real code writes them (private.record).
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

create temp table t (n text primary key, id uuid);
insert into t select 'req',   tests.make_job('00000000-0000-0000-0000-0000000000c1', 'Cancellation requested job', '1');
insert into t select 'stuck', tests.make_job('00000000-0000-0000-0000-0000000000c1', 'Stuck job', '2');
grant select on t to authenticated;
update public.jobs set status = 'scheduled', accepted_worker_id = '00000000-0000-0000-0000-0000000000b1', scheduled_start = now() + interval '1 day'
 where id in (select id from t);

select private.record((select id from t where n = 'req'), 'cancellation_requested', '00000000-0000-0000-0000-0000000000b1', '{"reason":"schedule_conflict"}'::jsonb);
select private.record((select id from t where n = 'stuck'), 'stuck', null, '{"reason":"visit time passed"}'::jsonb);

select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a101');   -- admin with an emailed-code session
create temp table d as select public.admin_dashboard('today') as j;
grant select on d to authenticated;
select tests.back();

select is((select count(*) from d, jsonb_array_elements(d.j -> 'activity') e
            where e ->> 'text' = 'Cancellation requested, waiting for staff' and e ->> 'kind' = 'cancellation' and e ->> 'ref' like 'DW-%Cancellation requested job'),
          1::bigint, 'a cancellation request filed today shows in Recent activity, with the Cancel chip kind and the job code');
select is((select count(*) from d, jsonb_array_elements(d.j -> 'activity') e
            where e ->> 'text' = 'Job flagged as stuck' and e ->> 'kind' = 'job' and e ->> 'link' = 'job' and e ->> 'ref' like 'DW-%Stuck job'),
          1::bigint, 'a job flagged as stuck today shows in Recent activity and opens the job');
select ok((select bool_and(e ->> 'ref' !~ '[0-9]{11}') from d, jsonb_array_elements(d.j -> 'activity') e), 'no phone number appears in the activity text');
select ok((select jsonb_array_length(j -> 'activity') <= 20 from d), 'still at most 20 items');

-- the rest of the dashboard is unchanged: the old keys are all still there
select is((select count(*) from d, jsonb_object_keys(d.j) k where k in
           ('workers_pending', 'residents_pending', 'reports_open', 'jobs_today', 'stages', 'period', 'attention', 'attention_total', 'activity', 'range', 'from', 'today_ops', 'fees')), 13::bigint,
          'every key of the earlier versions is still there');

-- who may still call it
select tests.act('00000000-0000-0000-0000-0000000000c1');
select throws_ok($$select public.admin_dashboard()$$, '42501', 'not available', 'a resident is still refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a102');
select throws_ok($$select public.admin_dashboard()$$, '42501', 'not available', 'a password-only admin session is still refused');
select tests.back();
set local role anon;
select throws_ok($$select public.admin_dashboard()$$, '42501', null, 'anon is still refused');
reset role;

select * from finish();
rollback;
