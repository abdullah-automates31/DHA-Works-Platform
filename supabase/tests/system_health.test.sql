-- Migration 0136: System status shows failed, late and switched-off jobs and pushes nobody will send; the scheduler history is trimmed.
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

-- a1 admin with a code-verified session, a2 admin with a password only; c1 resident; b1 worker.
insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000136a1', 'authenticated', 'authenticated', 'health-a1@test.dev'),
  ('00000000-0000-0000-0000-0000000136a2', 'authenticated', 'authenticated', 'health-a2@test.dev'),
  ('00000000-0000-0000-0000-0000000136c1', 'authenticated', 'authenticated', 'health-c1@test.dev'),
  ('00000000-0000-0000-0000-0000000136b1', 'authenticated', 'authenticated', 'health-b1@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000136a1', 'admin', 'Health Staff', 'health-a1@test.dev', '03009136001', 'approved'),
  ('00000000-0000-0000-0000-0000000136a2', 'admin', 'Health Staff Two', 'health-a2@test.dev', '03009136002', 'approved'),
  ('00000000-0000-0000-0000-0000000136c1', 'resident', 'Health Resident', 'health-c1@test.dev', '03009136003', 'approved'),
  ('00000000-0000-0000-0000-0000000136b1', 'worker', 'Health Worker', 'health-b1@test.dev', '03009136004', 'approved');
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000136a101', '00000000-0000-0000-0000-0000000136a1'),
  ('00000000-0000-0000-0000-00000136a201', '00000000-0000-0000-0000-0000000136a2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000136a101', '00000000-0000-0000-0000-0000000136a1');

-- 1. Wrong callers
set local role anon;
select throws_ok($$select public.admin_system_status()$$, '42501', null, 'a signed-out caller is refused');
reset role;
select tests.act('00000000-0000-0000-0000-0000000136c1');
select throws_ok($$select public.admin_system_status()$$, '42501', 'not available', 'a resident is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000136b1');
select throws_ok($$select public.admin_system_status()$$, '42501', 'not available', 'a worker is refused');
select throws_ok($$select private.cleanup_cron_history()$$, '42501', null, 'a worker cannot run the history clean-up');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000136a2', '00000000-0000-0000-0000-00000136a201');
select throws_ok($$select public.admin_system_status()$$, '42501', 'not available', 'an admin without the emailed code is refused');
select tests.back();
select is(has_function_privilege(r, 'private.cron_interval_minutes(text)', 'execute'), false, r || ' cannot call the interval helper')
  from unnest(array['anon', 'authenticated']) r;

-- 2. How often a job runs
select is(private.cron_interval_minutes('*/5 * * * *'), 5, 'every 5 minutes');
select is(private.cron_interval_minutes('15 * * * *'), 60, 'every hour');
select is(private.cron_interval_minutes('30 21 * * *'), 1440, 'every day');
select is(private.cron_interval_minutes('0 5 * * 1'), null, 'an unknown pattern gives no answer instead of a guess');
select is((select count(*) from cron.job where jobname like 'dw-%' and private.cron_interval_minutes(schedule) is null), 0::bigint,
  'every scheduled dw- job has a schedule the late check understands');

-- 3. The scheduler: fine, failing now and then, late, switched off. (Everything here is rolled back.)
select cron.schedule('dw-zz-fine', '*/5 * * * *', 'select 1');
select cron.schedule('dw-zz-flaky', '*/5 * * * *', 'select 1');
select cron.schedule('dw-zz-late', '*/5 * * * *', 'select 1');
select cron.schedule('dw-zz-off', '*/5 * * * *', 'select 1');
select cron.schedule('dw-zz-new', '*/5 * * * *', 'select 1');
select cron.alter_job((select jobid from cron.job where jobname = 'dw-zz-off'), active => false);
create function tests.ran(p_job text, p_status text, p_ago interval, p_run bigint) returns void language sql as $$
  insert into cron.job_run_details (jobid, runid, database, username, command, status, start_time, end_time)
  select jobid, p_run, 'postgres', 'postgres', 'select 1', p_status, now() - p_ago, now() - p_ago from cron.job where jobname = p_job;
$$;
select tests.ran('dw-zz-fine', 'succeeded', '2 minutes', -1);
select tests.ran('dw-zz-flaky', 'succeeded', '2 minutes', -2);
select tests.ran('dw-zz-flaky', 'failed', '7 minutes', -3);
select tests.ran('dw-zz-flaky', 'failed', '30 hours', -4);
select tests.ran('dw-zz-late', 'succeeded', '40 minutes', -5);
select tests.ran('dw-zz-late', 'succeeded', '15 days', -6);

-- 4. Pushes: one being retried, two given up today, one given up earlier this week, one older than the window, one sent
insert into public.notifications (user_id, type, payload, created_at, push_sent_at) values
  ('00000000-0000-0000-0000-0000000136b1', 'staff_message', '{}', now() - interval '10 minutes', null),
  ('00000000-0000-0000-0000-0000000136b1', 'staff_message', '{}', now() - interval '3 hours', null),
  ('00000000-0000-0000-0000-0000000136b1', 'staff_message', '{}', now() - interval '20 hours', null),
  ('00000000-0000-0000-0000-0000000136b1', 'staff_message', '{}', now() - interval '3 days', null),
  ('00000000-0000-0000-0000-0000000136b1', 'staff_message', '{}', now() - interval '9 days', null),
  ('00000000-0000-0000-0000-0000000136b1', 'staff_message', '{}', now() - interval '5 minutes', now());

select tests.act('00000000-0000-0000-0000-0000000136a1', '00000000-0000-0000-0000-00000136a101');
create temp table ss as select public.admin_system_status() as j;
select tests.back();
create temp table c as select x ->> 'name' as name, x from ss, jsonb_array_elements(j -> 'cron') x;

select is((select x ->> 'late' from c where name = 'dw-zz-fine'), 'false', 'a job that ran 2 minutes ago is not late');
select is((select x ->> 'failed_24h' from c where name = 'dw-zz-fine'), '0', 'and has no failure');
select is((select x ->> 'status' from c where name = 'dw-zz-flaky'), 'succeeded', 'a job whose last run was fine');
select is((select x ->> 'failed_24h' from c where name = 'dw-zz-flaky'), '1', 'still shows its failure of the last 24 hours, not the older one');
select is((select x ->> 'late' from c where name = 'dw-zz-late'), 'true', 'a 5-minute job silent for 40 minutes is late');
select is((select x ->> 'active' from c where name = 'dw-zz-off'), 'false', 'a switched-off job is shown as such');
select is((select x -> 'late' from c where name = 'dw-zz-new'), 'null'::jsonb, 'a job that never ran is not called late');
select is((select j -> 'push' ->> 'waiting' from ss), '1', 'one push is still being tried');
select is((select j -> 'push' ->> 'given_up_24h' from ss), '2', 'two of the last 24 hours will never be sent');
select is((select j -> 'push' ->> 'given_up_7d' from ss), '3', 'three of the last 7 days');
select is((select j -> 'push' ->> 'waiting_24h' from ss), '3', 'the number the older portal reads is unchanged');
select ok((select j ?& array['database_bytes', 'storage', 'push', 'active_admins', 'cron'] from ss), 'every earlier key is still there');

-- 5. The history clean-up
select is((select count(*) from cron.job where jobname = 'dw-cron-history-cleanup' and active), 1::bigint, 'the clean-up is scheduled');
select private.cleanup_cron_history();
select is((select count(*) from cron.job_run_details where runid = -6), 0::bigint, 'a run of 15 days ago is removed');
select is((select count(*) from cron.job_run_details where runid between -5 and -1), 5::bigint, 'newer runs stay');

select * from finish();
rollback;
