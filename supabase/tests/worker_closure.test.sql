-- Migration 0090: a worker asks to close their account; staff check jobs, dues and payments, then approve or decline.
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
create function tests.anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'set local role anon';
end $$;
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
create function tests.q(p_sql text) returns text language plpgsql security definer as $$
declare v text;
begin execute p_sql into v; return v; end $$;
grant execute on function tests.act(uuid, uuid), tests.anon(), tests.back(), tests.q(text) to authenticated, anon;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b3', 'authenticated', 'authenticated', 'w3@test.dev'),
  ('00000000-0000-0000-0000-0000000000b4', 'authenticated', 'authenticated', 'w4@test.dev'),
  ('00000000-0000-0000-0000-0000000000b5', 'authenticated', 'authenticated', 'w5@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Clean One', 'w1@test.dev', '03003334441', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Active Two', 'w2@test.dev', '03003334442', 'approved'),
  ('00000000-0000-0000-0000-0000000000b3', 'worker', 'Owes Three', 'w3@test.dev', '03003334443', 'approved'),
  ('00000000-0000-0000-0000-0000000000b4', 'worker', 'Pending Four', 'w4@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b5', 'worker', 'Banned Five', 'w5@test.dev', '03003334445', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '03009990002', 'approved');
insert into public.worker_details (profile_id) values
  ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2'), ('00000000-0000-0000-0000-0000000000b3'),
  ('00000000-0000-0000-0000-0000000000b4'), ('00000000-0000-0000-0000-0000000000b5');
insert into public.worker_categories (worker_id, category_id)
  select id, 1 from public.profiles where role = 'worker';
insert into public.worker_areas (worker_id, phase)
  select id, 6 from public.profiles where role = 'worker';
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
-- staff 1 is fully signed in (password plus emailed code); staff 2 passed only the password
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

create function tests.make_job(p_title text, p_n text) returns uuid language plpgsql as $$
declare v_job uuid; v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing today', 'asap'::public.job_urgency, null, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;
create function tests.to_accepted(p_title text, p_n text, p_worker uuid, p_labour integer) returns uuid language plpgsql as $$
declare v_job uuid := tests.make_job(p_title, p_n);
begin
  perform tests.act(p_worker);
  perform public.accept_job(v_job, p_labour, 0);
  perform tests.back();
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  perform public.accept_quote((select id from public.quotes where job_id = v_job and status = 'sent'));
  perform tests.back();
  return v_job;
end $$;
create function tests.to_cash(p_job uuid, p_worker uuid, p_amount integer) returns void language plpgsql as $$
begin
  perform tests.act(p_worker);
  perform public.start_job(p_job);
  perform public.complete_job(p_job, null);
  perform public.record_cash_worker(p_job, p_amount);
  perform tests.back();
end $$;

update public.app_settings set value = '20'::jsonb where key = 'dha_fee_percent';
update public.app_settings set value = '50'::jsonb where key = 'dha_fee_min';

-- worker 2: a job still to do. worker 3: a finished job, so Rs 200 is owed. worker 4: a payment waiting for confirmation.
create temp table t as select tests.to_accepted('Active job', '1', '00000000-0000-0000-0000-0000000000b2', 1000) as j_active,
                              tests.to_accepted('Paid job', '2', '00000000-0000-0000-0000-0000000000b3', 1000) as j_paid;
grant select on t to authenticated;
select tests.to_cash((select j_paid from t), '00000000-0000-0000-0000-0000000000b3', 1000);
insert into public.dues_payments (worker_id, amount, method, status, created_by)
values ('00000000-0000-0000-0000-0000000000b4', 50, 'office_cash', 'pending', '00000000-0000-0000-0000-0000000000c1');
-- an open report against worker 2 (shown to staff, never a blocker)
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text)
values ((select j_active from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b2', 'resident', 'no_show', 'Did not come');
select is((private.dues_summary('00000000-0000-0000-0000-0000000000b3') ->> 'owed')::int, 200, 'fixture: worker 3 owes Rs 200');
select is((private.dues_summary('00000000-0000-0000-0000-0000000000b4') ->> 'pending_count')::int, 1, 'fixture: worker 4 has one payment waiting');

-- 1. The worker asks ------------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.submit_deactivation_request('no')$$, 'P0001', 'tell DHA why in 5 to 500 characters', 'a reason is needed');
select throws_ok($$select public.submit_deactivation_request(repeat('x', 501))$$, 'P0001', 'tell DHA why in 5 to 500 characters', 'and a sane length');
select lives_ok($$select public.submit_deactivation_request('I am moving to another city')$$, 'a clean worker asks to close the account');
select throws_ok($$select public.submit_deactivation_request('asking again, one more time')$$, 'P0001', 'you already asked to close your account; wait for DHA or withdraw it first', 'only one waiting request at a time');
select is((select count(*) from public.my_requests() where kind = 'deactivation' and status = 'open'), 1::bigint, 'it shows in the worker''s own list');
select is((select body from public.my_requests() where kind = 'deactivation'), 'I am moving to another city', 'with the reason they wrote');
select tests.back();

select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.submit_deactivation_request('I am a resident')$$, '42501', null, 'a resident cannot use it');
select tests.back();
select tests.anon();
select throws_ok($$select public.submit_deactivation_request('I am nobody at all')$$, '42501', null, 'anon cannot use it');
select tests.back();

-- 2. Withdrawing, and the monthly limit ---------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b4');
select lives_ok($$select public.submit_deactivation_request('First reason here')$$, 'worker 4 asks');
select lives_ok($$select public.withdraw_deactivation_request()$$, 'and withdraws');
select is((select status from public.my_requests() where kind = 'deactivation' limit 1), 'withdrawn', 'the request is marked withdrawn, not deleted');
select throws_ok($$select public.withdraw_deactivation_request()$$, 'P0001', 'there is no waiting closure request', 'nothing left to withdraw');
select lives_ok($$select public.submit_deactivation_request('Second reason here')$$, 'a new request after withdrawing is fine');
select lives_ok($$select public.withdraw_deactivation_request()$$, 'withdrawn again');
select lives_ok($$select public.submit_deactivation_request('Third reason here')$$, 'third request');
select lives_ok($$select public.withdraw_deactivation_request()$$, 'withdrawn the third time');
select throws_ok($$select public.submit_deactivation_request('Fourth reason here')$$, 'P0001', 'you asked 3 times this month; contact DHA support', 'a fourth in a month is refused');
select tests.back();

-- the open requests the staff checks need (worker 4's own three were withdrawn)
select tests.act('00000000-0000-0000-0000-0000000000b2');
select lives_ok($$select public.submit_deactivation_request('Stopping work this year')$$, 'worker 2 (a job still to do) asks');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b3');
select lives_ok($$select public.submit_deactivation_request('Stopping work this year')$$, 'worker 3 (owes DHA) asks');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b5');
select lives_ok($$select public.submit_deactivation_request('Stopping work this year')$$, 'worker 5 asks');
select tests.back();
insert into public.worker_requests (worker_id, kind, subject, body)
values ('00000000-0000-0000-0000-0000000000b4', 'deactivation', 'Close my account', 'Stopping work (inserted for the payment check)');

-- 3. Staff see the facts -----------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((public.admin_requests_counts() ->> 'deactivation')::int, 5, 'the staff counts show five waiting closure requests');
select is((public.admin_requests_list('deactivation', 'open', 25, 0) ->> 'total')::int, 5, 'and the list filters them');
select is((public.admin_requests_list('support', 'open', 25, 0) ->> 'total')::int, 0, 'other kinds do not include them');
select tests.back();
create temp table req as select
  (select id from public.worker_requests where worker_id = '00000000-0000-0000-0000-0000000000b1' and kind = 'deactivation') as r1,
  (select id from public.worker_requests where worker_id = '00000000-0000-0000-0000-0000000000b2' and kind = 'deactivation') as r2,
  (select id from public.worker_requests where worker_id = '00000000-0000-0000-0000-0000000000b3' and kind = 'deactivation') as r3,
  (select id from public.worker_requests where worker_id = '00000000-0000-0000-0000-0000000000b4' and kind = 'deactivation' and status = 'open') as r4,
  (select id from public.worker_requests where worker_id = '00000000-0000-0000-0000-0000000000b5' and kind = 'deactivation') as r5;
grant select on req to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((public.admin_deactivation_check((select r1 from req)) ->> 'can_approve')::boolean, true, 'a clean worker can be closed');
select is((public.admin_deactivation_check((select r2 from req)) -> 'blockers')::text, '["active_jobs"]', 'a job still to do blocks it');
select is((public.admin_deactivation_check((select r2 from req)) ->> 'active_jobs')::int, 1, 'with the count');
select is((public.admin_deactivation_check((select r2 from req)) -> 'active_job_list' -> 0 ->> 'status'), 'scheduled', 'and the job''s status');
select is((public.admin_deactivation_check((select r2 from req)) ->> 'open_reports')::int, 1, 'the open report is shown to staff');
select is((public.admin_deactivation_check((select r2 from req)) -> 'open_report_list' -> 0 ->> 'kind'), 'no_show', 'with its kind');
select is((public.admin_deactivation_check((select r3 from req)) -> 'blockers')::text, '["dues_owed"]', 'dues owed block it');
select is((public.admin_deactivation_check((select r3 from req)) ->> 'owed')::int, 200, 'with the amount');
select is((public.admin_deactivation_check((select r4 from req)) -> 'blockers')::text, '["payments_pending"]', 'a payment waiting for confirmation blocks it');
select is((public.admin_deactivation_check((select r4 from req)) ->> 'pending_total')::int, 50, 'with its amount');
select throws_ok($$select public.admin_deactivation_check(gen_random_uuid())$$, 'P0001', 'request not found', 'an unknown request');
select tests.back();

-- 4. Approval is refused while anything blocks it -----------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select throws_ok($$select public.admin_deactivation_decide((select r2 from req), 'approve')$$, 'P0001', 'cannot close yet: 1 active job(s)', 'refused with an active job');
select throws_ok($$select public.admin_deactivation_decide((select r3 from req), 'approve')$$, 'P0001', 'cannot close yet: Rs 200 owed', 'refused with dues owed');
select throws_ok($$select public.admin_deactivation_decide((select r4 from req), 'approve')$$, 'P0001', 'cannot close yet: 1 payment(s) waiting for confirmation', 'refused with a payment waiting');
select tests.back();
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000b2'), 'active', 'the blocked worker is still active');
select is((select status from public.worker_requests where id = (select r2 from req)), 'open', 'and the request is still open');

-- 5. Decline needs a reason, and tells the worker ---------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select throws_ok($$select public.admin_deactivation_decide((select r5 from req), 'reject', '')$$, 'P0001', 'write the reason for the worker (at least 3 characters)', 'a decline needs a reason');
select lives_ok($$select public.admin_deactivation_decide((select r5 from req), 'reject', 'Please finish your reviews first')$$, 'staff decline worker 5');
select tests.back();
select is((select status from public.worker_requests where id = (select r5 from req)), 'rejected', 'the request is rejected');
select is((select staff_reply from public.worker_requests where id = (select r5 from req)), 'Please finish your reviews first', 'with the reason kept');
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000b5'), 'active', 'the account stays active');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b5' and type = 'staff_message' and payload ->> 'text' like 'DHA did not close your account:%'), 1::bigint, 'the worker is told');
select is((select count(*) from public.audit_log where action = 'closure_declined' and record_id = (select r5 from req)::text), 1::bigint, 'the decision is audited');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select throws_ok($$select public.admin_deactivation_decide((select r5 from req), 'approve')$$, 'P0001', 'this request was already decided or withdrawn', 'a decided request cannot be decided again');
select tests.back();

-- 6. Staff who are not fully signed in cannot decide ----------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_deactivation_decide((select r1 from req), 'approve')$$, '42501', 'not available', 'staff with only a password cannot decide');
select throws_ok($$select public.admin_deactivation_check((select r1 from req))$$, '42501', 'not available', 'or look');
select throws_ok($$select public.admin_user_closure('00000000-0000-0000-0000-0000000000b1')$$, '42501', 'not available', 'or read the closure marker');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_deactivation_decide((select r1 from req), 'approve')$$, '42501', 'not available', 'a worker cannot decide their own request');
select throws_ok($$select public.admin_deactivation_check((select r1 from req))$$, '42501', 'not available', 'or look at it');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.admin_deactivation_decide((select r1 from req), 'approve')$$, '42501', 'not available', 'a resident cannot decide');
select tests.back();
select tests.anon();
select throws_ok($$select public.admin_deactivation_decide((select r1 from req), 'approve')$$, '42501', null, 'anon cannot decide');
select tests.back();

-- 7. A clean worker is closed -------------------------------------------------------------------------------------------------------------------------------
create temp table before_counts as select
  (select count(*) from public.jobs) as jobs, (select count(*) from public.quotes) as quotes, (select count(*) from public.dues_payments) as pays,
  (select count(*) from public.reports) as reports, (select count(*) from public.reviews) as reviews;
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select lives_ok($$select public.admin_deactivation_decide((select r1 from req), 'approve', 'Goodbye and thank you')$$, 'staff approve the clean worker');
select tests.back();
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), 'suspended', 'the account is locked');
select isnt((select closed_at from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), null, 'and marked as a voluntary closure');
select is((select suspension_reason from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), 'Closed at the worker''s request', 'with the closure reason, not a disciplinary one');
select is((select suspended_until from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), null, 'no end date (staff reopen it by hand)');
select is((select status from public.worker_requests where id = (select r1 from req)), 'approved', 'the request is approved');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'account_suspended'), 0::bigint, 'no "suspended" notice is sent for a closure');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'staff_message' and payload ->> 'text' like 'DHA has closed your account as you asked.%'), 1::bigint, 'a closure notice is sent instead');
select is((select count(*) from public.audit_log where action = 'closure_approved' and record_id = (select r1 from req)::text), 1::bigint, 'the approval is audited');
select is((select count(*) from public.jobs), (select jobs from before_counts), 'no job was deleted');
select is((select count(*) from public.quotes), (select quotes from before_counts), 'no quote was deleted');
select is((select count(*) from public.dues_payments), (select pays from before_counts), 'no payment was deleted');
select is((select count(*) from public.reports), (select reports from before_counts), 'no report was deleted');
select is((select count(*) from public.reviews), (select reviews from before_counts), 'no review was deleted');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.my_reviews()$$, '42501', 'your account is suspended', 'the closed worker is locked out of the app functions');
select throws_ok($$select public.submit_deactivation_request('trying again after closing')$$, '42501', 'your account is suspended', 'and cannot ask again');
select tests.back();

-- 8. Closed and disciplinary are told apart --------------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select lives_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b5', true, 'Repeated no-shows')$$, 'staff suspend worker 5 for discipline');
select is((public.admin_users_list('worker', 'closed', null, null, 25, 0) ->> 'total')::int, 1, 'the "closed" filter shows only the voluntary closure');
select is((public.admin_users_list('worker', 'closed', null, null, 25, 0) -> 'rows' -> 0 ->> 'full_name'), 'Clean One', 'which is worker 1');
select is((public.admin_users_list('worker', 'suspended', null, null, 25, 0) ->> 'total')::int, 1, 'the "suspended" filter shows only the disciplinary one');
select is((public.admin_users_list('worker', 'suspended', null, null, 25, 0) -> 'rows' -> 0 ->> 'full_name'), 'Banned Five', 'which is worker 5');
select is((public.admin_users_list('worker', 'all', null, 'Clean', 25, 0) -> 'rows' -> 0 ->> 'closed_at') is not null, true, 'the list row carries closed_at');
select is((public.admin_users_list('worker', 'all', null, 'Banned', 25, 0) -> 'rows' -> 0 ->> 'closed_at'), null, 'and it is empty for a disciplinary suspension');
select isnt((public.admin_user_closure('00000000-0000-0000-0000-0000000000b1') ->> 'closed_at'), null, 'the person page marker is set for the closure');
select is((public.admin_user_closure('00000000-0000-0000-0000-0000000000b5') ->> 'closed_at'), null, 'and empty for the suspension');
select is((public.admin_user_closure('00000000-0000-0000-0000-0000000000b1') ->> 'request_id'), (select r1 from req)::text, 'and points at the approved request');
select throws_ok($$select public.admin_users_list('worker', 'banana', null, null, 25, 0)$$, 'P0001', 'state must be all, active, suspended, closed or open_reports', 'an unknown filter is refused');
select tests.back();

-- 9. Reopening is audited -------------------------------------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select lives_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', false, 'They came back')$$, 'staff reopen the closed account');
select tests.back();
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), 'active', 'the worker is active again');
select is((select closed_at from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), null, 'and the closure marker is cleared');
select is((select count(*) from public.audit_log where action = 'account_reactivated' and record_id = '00000000-0000-0000-0000-0000000000b1'), 1::bigint, 'the reactivation is audited');
select is((select count(*) from public.audit_log where action = 'account_closure_reversed' and record_id = '00000000-0000-0000-0000-0000000000b1'), 1::bigint, 'and so is the end of the closure');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'account_reactivated'), 1::bigint, 'the worker is told they are active again');
select is((select status from public.worker_requests where id = (select r1 from req)), 'approved', 'the old request keeps its history');
select throws_ok($$update public.profiles set closed_at = now() where id = '00000000-0000-0000-0000-0000000000b1'$$, '23514', null, 'a closure marker cannot be set on an active account');

-- 10. Permissions: nothing open to PUBLIC or anon --------------------------------------------------------------------------------------------------------------------------------
select is(has_function_privilege('anon', 'public.submit_deactivation_request(text)', 'execute'), false, 'anon: submit');
select is(has_function_privilege('anon', 'public.withdraw_deactivation_request()', 'execute'), false, 'anon: withdraw');
select is(has_function_privilege('anon', 'public.admin_deactivation_check(uuid)', 'execute'), false, 'anon: check');
select is(has_function_privilege('anon', 'public.admin_deactivation_decide(uuid, text, text)', 'execute'), false, 'anon: decide');
select is(has_function_privilege('anon', 'public.admin_user_closure(uuid)', 'execute'), false, 'anon: closure marker');
select is(has_function_privilege('public', 'public.submit_deactivation_request(text)', 'execute'), false, 'PUBLIC: submit');
select is(has_function_privilege('public', 'public.admin_deactivation_decide(uuid, text, text)', 'execute'), false, 'PUBLIC: decide');
select is(has_function_privilege('authenticated', 'public.admin_deactivation_decide(uuid, text, text)', 'execute'), true, 'authenticated: decide (it checks staff itself)');
select is(has_function_privilege('anon', 'private.closure_facts(uuid)', 'execute'), false, 'the private helper is closed to anon');
select is(has_function_privilege('authenticated', 'private.closure_facts(uuid)', 'execute'), false, 'and to every app role');
select is(has_function_privilege('authenticated', 'private.profiles_closure_reset()', 'execute'), false, 'and the trigger function too');
select is(has_column_privilege('authenticated', 'public.profiles', 'closed_at', 'update'), false, 'no app role may write closed_at');

select * from finish();
rollback;
