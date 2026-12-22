-- Migration 0104: reactivating a worker (by hand, or when a timed suspension ends) clears the "worker_suspended" flags on their live jobs, and only those.
-- Wrong callers first, then one data set that has a job of every kind: released, kept, and belonging to somebody else.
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

-- a1 resident; b1, b2, b3 approved workers; c1 admin with a code-verified session; c2 admin with a password-only session.
insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b3', 'authenticated', 'authenticated', 'w3@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'w2@test.dev', '03005556666', 'approved'),
  ('00000000-0000-0000-0000-0000000000b3', 'worker', 'Chand Three', 'w3@test.dev', '03007778888', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '03009990002', 'approved');
insert into public.worker_details (profile_id) values
  ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2'), ('00000000-0000-0000-0000-0000000000b3');
insert into public.worker_categories (worker_id, category_id) values
  ('00000000-0000-0000-0000-0000000000b1', 1), ('00000000-0000-0000-0000-0000000000b2', 1), ('00000000-0000-0000-0000-0000000000b3', 1);
insert into public.worker_areas (worker_id, phase) values
  ('00000000-0000-0000-0000-0000000000b1', 6), ('00000000-0000-0000-0000-0000000000b2', 6), ('00000000-0000-0000-0000-0000000000b3', 6);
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
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing today', 'asap'::public.job_urgency, null, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;
-- A job the worker quoted and the resident accepted: it is scheduled.
create function tests.scheduled_for(p_title text, p_n text, p_worker uuid) returns uuid language plpgsql as $$
declare
  v_job uuid := tests.make_job(p_title, p_n);
begin
  perform tests.act(p_worker);
  perform public.accept_job(v_job, 500, 0);
  perform tests.back();
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  perform public.accept_quote((select id from public.quotes where job_id = v_job and status = 'sent'));
  perform tests.back();
  return v_job;
end $$;

-- b1: j1 scheduled, j2 scheduled then started, j3 scheduled with an open report, j4 scheduled and already flagged by a report,
--     j5 scheduled and later cancelled. b2: j6 scheduled (flagged by hand, b2 is never suspended). b3: j7 scheduled (timed suspension).
create temp table t as select tests.scheduled_for('Job one', '1', '00000000-0000-0000-0000-0000000000b1') as j1;
grant select on t to authenticated;
alter table t add column j2 uuid, add column j3 uuid, add column j4 uuid, add column j5 uuid, add column j6 uuid, add column j7 uuid;
update t set j2 = tests.scheduled_for('Job two', '2', '00000000-0000-0000-0000-0000000000b1'),
             j3 = tests.scheduled_for('Job three', '3', '00000000-0000-0000-0000-0000000000b1'),
             j4 = tests.scheduled_for('Job four', '4', '00000000-0000-0000-0000-0000000000b1'),
             j5 = tests.scheduled_for('Job five', '5', '00000000-0000-0000-0000-0000000000b1'),
             j6 = tests.scheduled_for('Job six', '6', '00000000-0000-0000-0000-0000000000b2'),
             j7 = tests.scheduled_for('Job seven', '7', '00000000-0000-0000-0000-0000000000b3');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.start_job((select j2 from t));
select tests.back();

-- 0. Where the helper may be called from ----------------------------------------------------------------------------------------
select is(has_function_privilege('authenticated', 'private.clear_worker_suspension_flags(uuid, uuid)', 'execute'), false, 'a signed-in user cannot call the helper');
select is(has_function_privilege('anon', 'private.clear_worker_suspension_flags(uuid, uuid)', 'execute'), false, 'anon cannot call the helper');
select is(has_function_privilege('anon', 'public.admin_set_account_status(uuid, boolean, text, integer)', 'execute'), false, 'anon still cannot run admin_set_account_status');

-- Set-up by hand: j4 already carries a report flag; j6 (b2) carries the suspension flag although b2 is active.
update public.jobs set under_review_reason = 'report_unsafe' where id = (select j4 from t);
update public.jobs set under_review_reason = 'worker_suspended' where id = (select j6 from t);

-- 1. Suspending still flags exactly what it flagged before -------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', true, 'Repeated no-shows', null);
select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b3', true, 'Short break', 1);
select tests.back();
select is((select count(*) from public.jobs where under_review_reason = 'worker_suspended' and id in ((select j1 from t), (select j2 from t), (select j3 from t), (select j5 from t))),
          4::bigint, 'suspending b1 flags j1, j2, j3 and j5');
select is((select under_review_reason from public.jobs where id = (select j4 from t)), 'report_unsafe', 'j4 keeps its report flag (a job with a flag is not re-flagged)');
select is((select under_review_reason from public.jobs where id = (select j7 from t)), 'worker_suspended', 'suspending b3 flags j7');

-- Between the suspension and the reactivation: an open report lands on j3, and j5 is cancelled.
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind)
values ((select j3 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'resident', 'poor_work');
update public.jobs set status = 'cancelled' where id = (select j5 from t);

-- 2. Wrong callers cannot reactivate ------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', false, 'Cleared')$$, '42501', 'not available', 'a password-only admin is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', false, 'Cleared')$$, '42501', 'not available', 'a worker is refused');
select tests.back();
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), 'suspended', 'b1 is still suspended after the refused calls');
select is((select under_review_reason from public.jobs where id = (select j1 from t)), 'worker_suspended', 'and j1 is still flagged');

-- 3. Reactivating by hand ---------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select lives_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', false, 'Cleared after the call')$$, 'staff reactivate b1');
select tests.back();
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), 'active', 'b1 is active again');
select is((select under_review_reason from public.jobs where id = (select j1 from t)), null, 'j1 (scheduled) is released');
select is((select under_review_reason from public.jobs where id = (select j2 from t)), null, 'j2 (in progress) is released');
select is((select under_review_reason from public.jobs where id = (select j3 from t)), 'worker_suspended', 'j3 keeps its flag: it has an open report');
select is((select under_review_reason from public.jobs where id = (select j4 from t)), 'report_unsafe', 'j4: a report flag is never touched');
select is((select under_review_reason from public.jobs where id = (select j5 from t)), 'worker_suspended', 'j5 keeps its flag: it is cancelled, so it is not resumed');
select is((select status::text from public.jobs where id = (select j5 from t)), 'cancelled', 'and j5 is still cancelled');
select is((select under_review_reason from public.jobs where id = (select j6 from t)), 'worker_suspended', 'j6 belongs to b2 and is untouched');
select is((select under_review_reason from public.jobs where id = (select j7 from t)), 'worker_suspended', 'j7 belongs to b3, who is still suspended: untouched');
select is((select status::text from public.jobs where id = (select j2 from t)), 'in_progress', 'nothing else changed: j2 is still in progress');
select is((select status::text from public.jobs where id = (select j1 from t)), 'scheduled', 'and j1 is still scheduled');
select is((select count(*) from public.job_events where event_type = 'review_cleared' and actor_id = '00000000-0000-0000-0000-0000000000c1'
             and job_id in ((select j1 from t), (select j2 from t))), 2::bigint, 'each released job has a review_cleared event by the admin');
select is((select count(*) from public.job_events where event_type = 'review_cleared' and job_id in ((select j3 from t), (select j4 from t), (select j5 from t), (select j6 from t), (select j7 from t))),
          0::bigint, 'no event on the jobs that kept their flag');
select is((select count(*) from public.audit_log where action = 'review_cleared' and table_name = 'jobs' and record_id in ((select j1::text from t), (select j2::text from t))),
          2::bigint, 'each released job has an audit row');
select is((select new_data -> 'jobs_cleared' from public.audit_log where action = 'account_reactivated' and record_id = '00000000-0000-0000-0000-0000000000b1'
             order by id desc limit 1),
          (select jsonb_build_array((select code from public.jobs where id = j1), (select code from public.jobs where id = j2)) from t),
          'the reactivation audit row lists exactly the two job codes it released');

-- 4. A timed suspension that ends by itself does the same --------------------------------------------------------------------------
update public.profiles set suspended_until = now() - interval '1 minute' where id = '00000000-0000-0000-0000-0000000000b3';
select is(private.lift_expired_suspensions(), 1, 'the sweep lifts one suspension');
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000b3'), 'active', 'b3 is active again');
select is((select under_review_reason from public.jobs where id = (select j7 from t)), null, 'j7 is released by the sweep');
select is((select count(*) from public.job_events where event_type = 'review_cleared' and job_id = (select j7 from t) and actor_id is null), 1::bigint, 'the sweep event has no actor (it is the system)');
select is((select new_data -> 'jobs_cleared' from public.audit_log where action = 'account_reactivated' and record_id = '00000000-0000-0000-0000-0000000000b3'
             order by id desc limit 1),
          (select jsonb_build_array((select code from public.jobs where id = j7)) from t),
          'the sweep audit row lists j7');
select is((select under_review_reason from public.jobs where id = (select j3 from t)), 'worker_suspended', 'the sweep did not touch b1''s jobs');
select is(private.lift_expired_suspensions(), 0, 'a second sweep finds nothing');

-- 5. Suspending again flags again; a resident and a not-suspended worker behave as before ------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', true, 'Second suspension', null);
select tests.back();
select is((select under_review_reason from public.jobs where id = (select j1 from t)), 'worker_suspended', 'suspending b1 again flags j1 again');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select throws_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b2', false, 'Not suspended')$$, 'P0001', 'this account is not suspended', 'an active worker cannot be "reactivated"');
select lives_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000a1', true, 'Resident test')$$, 'a resident can be suspended');
select lives_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000a1', false, 'Resident back')$$, 'and reactivated');
select tests.back();
select is((select new_data -> 'jobs_cleared' from public.audit_log where action = 'account_reactivated' and record_id = '00000000-0000-0000-0000-0000000000a1'
             order by id desc limit 1), '[]'::jsonb, 'a resident reactivation clears no job flags (empty list)');
select is((select under_review_reason from public.jobs where id = (select j6 from t)), 'worker_suspended', 'b2''s job is still untouched at the end');

-- 6. Suspending from a report (0133): the reported job must not lose its flag when the case closes ---------------------------------------
-- b2 has j6. Two reports against b2 on it; the first is closed without action, the second suspends b2.
update public.jobs set under_review_reason = 'report_unsafe' where id = (select j6 from t);
insert into public.reports (id, job_id, reporter_id, against_id, reporter_role, kind) values
  ('00000000-0000-0000-0000-00000000e001', (select j6 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b2', 'resident', 'cash_price'),
  ('00000000-0000-0000-0000-00000000e002', (select j6 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b2', 'resident', 'unsafe'),
  ('00000000-0000-0000-0000-00000000e003', (select j6 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b2', 'resident', 'cash_price');
update public.jobs set under_review_reason = 'report_unsafe' where id = (select j6 from t);
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select lives_ok($$select public.admin_report_decide('00000000-0000-0000-0000-00000000e001', 'close', 'Price was agreed')$$, 'staff close the first case');
select tests.back();
select is((select under_review_reason from public.jobs where id = (select j6 from t)), 'report_unsafe', 'another open report keeps the report flag');
update public.reports set status = 'resolved', action = 'no_action', action_reason = 'test', resolved_at = now() where id = '00000000-0000-0000-0000-00000000e003';
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select lives_ok($$select public.admin_report_decide('00000000-0000-0000-0000-00000000e002', 'suspend', 'Unsafe behaviour')$$, 'staff suspend b2 from the second case');
select tests.back();
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000b2'), 'suspended', 'b2 is suspended');
select is((select under_review_reason from public.jobs where id = (select j6 from t)), 'worker_suspended', 'the reported job stays flagged, now for the suspension');
select is((select count(*) from public.job_events where job_id = (select j6 from t) and event_type = 'under_review' and payload ->> 'reason' = 'worker_suspended'), 1::bigint, 'and the job history says why');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select lives_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b2', false, 'Cleared')$$, 'staff reactivate b2');
select tests.back();
select is((select under_review_reason from public.jobs where id = (select j6 from t)), null, 'reactivating releases the reported job');
-- a case closed without a suspension still releases the job, as before
update public.jobs set under_review_reason = 'report_unsafe' where id = (select j6 from t);
insert into public.reports (id, job_id, reporter_id, against_id, reporter_role, kind) values
  ('00000000-0000-0000-0000-00000000e004', (select j6 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b2', 'resident', 'unsafe');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select lives_ok($$select public.admin_report_decide('00000000-0000-0000-0000-00000000e004', 'warning', 'Be careful next time')$$, 'staff warn an active worker');
select tests.back();
select is((select under_review_reason from public.jobs where id = (select j6 from t)), null, 'an active worker''s job is released when the last case closes');

select * from finish();
rollback;
