-- Migration 0120: admin_nav_counts() returns every sidebar badge in one call, each equal to the count on its page.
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
  ('00000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'res2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b3', 'authenticated', 'authenticated', 'w3@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Sana Waiting', 'res2@test.dev', '03001112233', 'pending'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Waiting', 'w2@test.dev', '03003334455', 'pending'),
  ('00000000-0000-0000-0000-0000000000b3', 'worker', 'Kamran Waiting', 'w3@test.dev', '03003334466', 'pending'),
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

create function tests.make_job(p_title text, p_n text) returns uuid language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing', 'scheduled'::public.job_urgency,
                                 (now() at time zone 'Asia/Karachi')::date + 1, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;
create temp table t as select tests.make_job('Job one', '1') as j1, tests.make_job('Job two', '2') as j2;
grant select on t to authenticated;

-- 2 open reports (one unsafe), 1 resolved unsafe report; 1 pending and 1 decided cancellation request
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, status) values
  ((select j1 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'resident', 'unsafe', 'new'),
  ((select j2 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'resident', 'no_show', 'new');
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, status, action, resolved_at) values
  ((select j2 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'resident', 'unsafe', 'resolved', 'warning', now());
insert into public.cancellation_requests (job_id, requester_id, requester_role, reason_code)
  values ((select j1 from t), '00000000-0000-0000-0000-0000000000a1', 'resident', 'other');
-- 1 open worker request; 1 pending and 1 confirmed dues payment
insert into public.worker_requests (worker_id, kind, subject, body)
  values ('00000000-0000-0000-0000-0000000000b1', 'support', 'Help', 'Need help with the app');
insert into public.dues_payments (worker_id, amount, method, reference, status, created_by, decided_by, decided_at) values
  ('00000000-0000-0000-0000-0000000000b1', 200, 'jazzcash', 'TX-NAV-1', 'pending', '00000000-0000-0000-0000-0000000000b1', null, null),
  ('00000000-0000-0000-0000-0000000000b1', 300, 'jazzcash', 'TX-NAV-2', 'confirmed', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c1', now());

-- 1. Only a verified admin may read it
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_nav_counts()$$, '42501', 'not available', 'a password-only admin is refused');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.admin_nav_counts()$$, '42501', 'not available', 'a resident is refused');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_nav_counts()$$, '42501', 'not available', 'a worker is refused');
select tests.back();
select is(has_function_privilege('anon', 'public.admin_nav_counts()', 'execute'), false, 'anon cannot run it');

-- 2. The numbers
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
create temp table n as select public.admin_nav_counts() as j;
select is((select j ->> 'name' from n), 'Staff One', 'the signed-in admin''s name');
select is((select (j ->> 'workers')::int from n), 2, 'workers: two applications waiting');
select is((select (j ->> 'residents')::int from n), 1, 'residents: one application waiting');
select is((select (j ->> 'cancellations')::int from n), 1, 'cancellations: one pending request');
select is((select (j ->> 'reports')::int from n), 2, 'reports: two open (the resolved one is not counted)');
select is((select (j ->> 'unsafe_open')::int from n), 1, 'unsafe_open: one open unsafe report (the resolved unsafe one is not)');
select is((select (j ->> 'requests')::int from n), 1, 'requests: one open worker request');
select is((select (j ->> 'dues')::int from n), 1, 'dues: one payment waiting to be checked (the confirmed one is not)');

-- 3. Each badge equals the count its page shows
select is((select (j ->> 'workers')::int from n), (public.admin_verification_counts('worker') ->> 'pending')::int, 'workers badge = Workers page Pending tab');
select is((select (j ->> 'residents')::int from n), (public.admin_verification_counts('resident') ->> 'pending')::int, 'residents badge = Residents page Pending tab');
select is((select (j ->> 'cancellations')::int from n), (public.admin_jobs_counts() ->> 'cancellations_pending')::int, 'cancellations badge = Cancellation requests waiting');
select is((select (j ->> 'reports')::int from n), (public.admin_reports_counts() ->> 'open')::int, 'reports badge = Reports page Open tab');
select is((select (j ->> 'requests')::int from n), (public.admin_requests_counts() ->> 'open')::int, 'requests badge = Worker requests Open tab');
select is((select (j ->> 'dues')::int from n), (public.admin_dues_counts() ->> 'pending')::int, 'dues badge = Dues payments waiting');
select tests.back();

select * from finish();
rollback;
