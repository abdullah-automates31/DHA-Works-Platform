-- Cancellation flow end to end (migration 0108 and everything it touches), through the real functions as each person:
-- worker asks, customer asks, only one request waits at a time, withdraw, staff decline (note needed) and approve, who is told,
-- what each side then sees (worker_jobs closure fields, resident_jobs), the staff list order, and that the read views are owner-run
-- (on hosted DEV they had drifted to invoker rights and the assigned worker could no longer read a cancelled job).
begin;
select no_plan();

create schema tests;
grant usage on schema tests to authenticated;
create function tests.act(p_uid uuid, p_session uuid default null) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated', 'session_id', coalesce(p_session, p_uid))::text, true);
  execute 'set local role authenticated';
end $$;
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
-- notifications are not readable by the app roles directly: count them as the owner
create function tests.n(p_user uuid, p_type text, p_job uuid default null) returns bigint language sql security definer set search_path = public as $$
  select count(*) from public.notifications where user_id = p_user and type = p_type and (p_job is null or job_id = p_job);
$$;
grant execute on function tests.act(uuid, uuid), tests.back(), tests.n(uuid, text, uuid) to authenticated;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res1@test.dev'),
  ('00000000-0000-0000-0000-0000000000a9', 'authenticated', 'authenticated', 'admin@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida One', 'res1@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000a9', 'admin', 'Staff A', 'admin@test.dev', '03009990009', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334441', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'w2@test.dev', '03003334442', 'approved');
insert into public.worker_details (profile_id) select id from public.profiles where role = 'worker';
insert into public.worker_categories (worker_id, category_id) select id, 1 from public.profiles where role = 'worker';
insert into public.worker_areas (worker_id, phase) select id, 6 from public.profiles where role = 'worker';
insert into auth.sessions (id, user_id) values ('00000000-0000-0000-0000-00000000a901', '00000000-0000-0000-0000-0000000000a9');
insert into public.admin_verified_sessions (session_id, user_id) values ('00000000-0000-0000-0000-00000000a901', '00000000-0000-0000-0000-0000000000a9');

-- a job scheduled for worker w1 with the customer's yes
create function tests.scheduled_job(p_n text) returns uuid language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, 'Cancel job ' || p_n, 'Needs fixing today',
                                 'asap'::public.job_urgency, null, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/c' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  perform tests.act('00000000-0000-0000-0000-0000000000b1');
  perform public.accept_job(v_job, 3000, p_visit_start => now() + interval '3 days');
  perform tests.back();
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  perform public.accept_quote((select id from public.resident_quotes where job_id = v_job));
  perform tests.back();
  return v_job;
end $$;
create temp table t as select tests.scheduled_job('1') as j1, tests.scheduled_job('2') as j2, tests.scheduled_job('3') as j3;
grant select on t to authenticated;

-- =========================================================== 0. The read views are owner-run
select is((select reloptions from pg_class where oid = 'public.worker_jobs'::regclass), array['security_invoker=false'], 'worker_jobs runs with the owner''s rights');
select is((select reloptions from pg_class where oid = 'public.resident_jobs'::regclass), array['security_invoker=false'], 'resident_jobs runs with the owner''s rights');
select is((select reloptions from pg_class where oid = 'public.resident_quotes'::regclass), array['security_invoker=false'], 'resident_quotes runs with the owner''s rights');
select is((select reloptions from pg_class where oid = 'public.worker_feed'::regclass), array['security_invoker=false'], 'worker_feed runs with the owner''s rights');
select is((select reloptions from pg_class where oid = 'public.categories_with_counts'::regclass), array['security_invoker=false'], 'categories_with_counts runs with the owner''s rights');

-- =========================================================== 1. The worker asks
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.request_cancellation((select j1 from t), 'schedule_conflict', 'I have another job that day');
select is((select cancellation_pending from public.worker_jobs where id = (select j1 from t)), true, 'the worker sees the request is waiting');
select throws_ok(format($$select public.request_cancellation(%L, 'other', null)$$, (select j1 from t)), 'P0001', 'a cancellation request is already waiting for review', 'a second request on the same job is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select cancellation_pending from public.resident_jobs where id = (select j1 from t)), true, 'the customer sees it too');
select throws_ok(format($$select public.request_cancellation(%L, 'other', null)$$, (select j1 from t)), 'P0001', 'a cancellation request is already waiting for review', 'the customer cannot add a second one while one waits');
select throws_ok(format($$select public.withdraw_cancellation_request(%L)$$, (select id from public.cancellation_requests where job_id = (select j1 from t))), 'P0001', 'no pending request found', 'only the person who asked can withdraw it');
select throws_ok(format($$select public.admin_decide_cancellation(%L, true, null)$$, (select id from public.cancellation_requests where job_id = (select j1 from t))), '42501', 'not available', 'a customer cannot decide');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok(format($$select public.admin_decide_cancellation(%L, true, null)$$, (select id from public.cancellation_requests where job_id = (select j1 from t))), '42501', 'not available', 'a worker cannot decide');
select tests.back();
select is(tests.n('00000000-0000-0000-0000-0000000000a1', 'cancellation_requested', (select j1 from t)), 1::bigint, 'the customer is told the worker asked');
select is(tests.n('00000000-0000-0000-0000-0000000000a9', 'cancellation_requested', (select j1 from t)), 1::bigint, 'staff are told');
select is((select count(*) from public.job_events where job_id = (select j1 from t) and event_type = 'cancellation_requested'), 1::bigint, 'the timeline records it');

-- =========================================================== 2. Staff see it and decline it
select tests.act('00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-00000000a901');
select is((public.admin_jobs_counts() ->> 'cancellations_pending')::int, 1, 'one request is waiting');
select is((public.admin_cancellations_list('pending', 25, 0) -> 'rows' -> 0 ->> 'requester_name'), 'Usman One', 'the list names who asked');
select is((public.admin_cancellations_list('pending', 25, 0) -> 'rows' -> 0 ->> 'details'), 'I have another job that day', 'and what they wrote');
select throws_ok(format($$select public.admin_decide_cancellation(%L, false, null)$$, (select id from public.cancellation_requests where job_id = (select j1 from t))), 'P0001', 'write a note the requester will see (3 to 500 characters)', 'declining needs a note');
select throws_ok(format($$select public.admin_decide_cancellation(%L, false, 'no')$$, (select id from public.cancellation_requests where job_id = (select j1 from t))), 'P0001', 'write a note the requester will see (3 to 500 characters)', 'a two letter note is too short');
select public.admin_decide_cancellation((select id from public.cancellation_requests where job_id = (select j1 from t)), false, 'Please keep the visit, the customer is waiting.');
select tests.back();
select is((select status::text from public.cancellation_requests where job_id = (select j1 from t)), 'declined', 'declined');
select is((select status::text from public.jobs where id = (select j1 from t)), 'scheduled', 'the job carries on');
select is((select decision_note from public.cancellation_requests where job_id = (select j1 from t)), 'Please keep the visit, the customer is waiting.', 'the note is kept');
select is(tests.n('00000000-0000-0000-0000-0000000000b1', 'cancellation_declined', (select j1 from t)), 1::bigint, 'the worker is told');
select is((select payload ->> 'message' from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'cancellation_declined' and job_id = (select j1 from t)), 'Please keep the visit, the customer is waiting.', 'with the staff note');
select is(tests.n('00000000-0000-0000-0000-0000000000a1', 'cancellation_declined', (select j1 from t)), 0::bigint, 'the customer is not told about a decline of the worker''s request');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select cancellation_pending from public.worker_jobs where id = (select j1 from t)), false, 'nothing is waiting any more');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-00000000a901');
select throws_ok(format($$select public.admin_decide_cancellation(%L, true, null)$$, (select id from public.cancellation_requests where job_id = (select j1 from t))), 'P0001', 'this request is not waiting for a decision', 'a decided request cannot be decided again');
select tests.back();

-- =========================================================== 3. After a decline the worker may ask again, and may withdraw
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.request_cancellation((select j1 from t), 'other', 'Still cannot come');
select public.withdraw_cancellation_request((select id from public.cancellation_requests where job_id = (select j1 from t) and status = 'pending'));
select is((select count(*) from public.cancellation_requests where job_id = (select j1 from t) and status = 'pending'), 0::bigint, 'withdrawn: nothing is waiting');
select is((select count(*) from public.job_events where job_id = (select j1 from t) and event_type = 'cancellation_withdrawn'), 1::bigint, 'the timeline records the withdrawal');
select tests.back();

-- =========================================================== 4. The customer asks, staff approve with a note
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.request_cancellation((select j1 from t), 'no_longer_needed', 'Plans changed');
select tests.back();
select is((select requester_role::text from public.cancellation_requests where job_id = (select j1 from t) and status = 'pending'), 'resident', 'the request came from the customer');
select is(tests.n('00000000-0000-0000-0000-0000000000b1', 'cancellation_requested', (select j1 from t)), 1::bigint, 'the worker is told the customer asked');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select cancellation_pending from public.worker_jobs where id = (select j1 from t)), true, 'the worker sees a request is waiting');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-00000000a901');
select public.admin_decide_cancellation((select id from public.cancellation_requests where job_id = (select j1 from t) and status = 'pending'), true, 'Agreed by phone with both.');
select tests.back();
select is((select status::text from public.jobs where id = (select j1 from t)), 'cancelled', 'approved: the job is cancelled');
select is((select cancel_reason from public.jobs where id = (select j1 from t)), 'Agreed by phone with both.', 'the staff note is the cancel reason');
select is((select cancelled_by from public.jobs where id = (select j1 from t)), '00000000-0000-0000-0000-0000000000a9'::uuid, 'and the staff member is kept for the audit trail');
select is((select status::text from public.cancellation_requests where job_id = (select j1 from t) and requester_role = 'resident'), 'approved', 'the request is approved');
select is((select decision_note from public.cancellation_requests where job_id = (select j1 from t) and requester_role = 'resident'), 'Agreed by phone with both.', 'with the note');
select is(tests.n('00000000-0000-0000-0000-0000000000a1', 'job_cancelled', (select j1 from t)), 1::bigint, 'the customer is told it is cancelled');
select is(tests.n('00000000-0000-0000-0000-0000000000b1', 'job_cancelled', (select j1 from t)), 1::bigint, 'the worker is told it is cancelled');
select is((select count(*) from public.audit_log where action = 'job_cancelled_by_staff' and record_id = (select j1 from t)::text), 1::bigint, 'the audit log has one row');

select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select count(*) from public.worker_jobs where id = (select j1 from t)), 1::bigint, 'the assigned worker can still open the cancelled job (owner-run view)');
select is((select closure_kind from public.worker_jobs where id = (select j1 from t)), 'cancelled', 'it says it was cancelled');
select is((select closure_reason from public.worker_jobs where id = (select j1 from t)), 'Agreed by phone with both.', 'with the staff note');
select is((select closed_by_staff from public.worker_jobs where id = (select j1 from t)), true, 'and that staff closed it');
select is((select resident_name from public.worker_jobs where id = (select j1 from t)), null, 'the customer''s name is hidden again');
select is((select cancellation_pending from public.worker_jobs where id = (select j1 from t)), false, 'nothing is waiting any more');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select count(*) from public.worker_jobs where id = (select j1 from t)), 0::bigint, 'another worker never sees it');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select status::text from public.resident_jobs where id = (select j1 from t)), 'cancelled', 'the customer sees it as cancelled');
select tests.back();

select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok(format($$select public.request_cancellation(%L, 'other', null)$$, (select j1 from t)), 'P0001', 'cancellation can be requested while the job is scheduled or in progress', 'no request on a cancelled job');
select tests.back();

-- =========================================================== 5. Approving without a note writes one that says who asked (not why: the other person reads it, 0147)
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.request_cancellation((select j2 from t), 'safety_concern', null);
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-00000000a901');
select public.admin_decide_cancellation((select id from public.cancellation_requests where job_id = (select j2 from t)), true, null);
select tests.back();
select is((select cancel_reason from public.jobs where id = (select j2 from t)), 'Cancellation requested by the worker', 'no note: the reason says who asked, and not why');
select is((select decision_note from public.cancellation_requests where job_id = (select j2 from t)), 'Cancellation requested by the worker', 'and the request keeps the same text');

-- =========================================================== 6. The staff list: waiting first (oldest first), decided newest decision first
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.request_cancellation((select j3 from t), 'price_dispute', 'Price changed');
select tests.back();
update public.cancellation_requests set created_at = now() - interval '10 days', decided_at = now() - interval '9 days' where job_id = (select j1 from t) and status = 'declined';
update public.cancellation_requests set created_at = now() - interval '5 days', decided_at = now() - interval '4 days' where job_id = (select j1 from t) and status = 'approved';
update public.cancellation_requests set created_at = now() - interval '3 days', decided_at = now() - interval '1 day' where job_id = (select j2 from t);
update public.cancellation_requests set created_at = now() - interval '7 days', decided_at = now() - interval '6 days' where job_id = (select j1 from t) and status = 'withdrawn';
select tests.act('00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-00000000a901');
select is((public.admin_cancellations_list('all', 25, 0) -> 'rows' -> 0 ->> 'status'), 'pending', 'all requests: the waiting one is first');
select is((public.admin_cancellations_list('all', 25, 0) -> 'rows' -> 1 ->> 'job_id')::uuid, (select j2 from t), 'then the newest decision (yesterday)');
select is((public.admin_cancellations_list('all', 25, 0) -> 'rows' -> 2 ->> 'status'), 'approved', 'then the approval four days ago');
select is((public.admin_cancellations_list('all', 25, 0) -> 'rows' -> 3 ->> 'status'), 'withdrawn', 'then the withdrawal');
select is((public.admin_cancellations_list('all', 25, 0) -> 'rows' -> 4 ->> 'status'), 'declined', 'the oldest decision is last');
select is((public.admin_cancellations_list('all', 25, 0) ->> 'total')::int, 5, 'five requests in all (pending, two approved, declined, withdrawn)');
select is((public.admin_cancellations_list('all', 2, 2) -> 'rows' -> 0 ->> 'status'), 'approved', 'paging keeps the same order (page 2 starts at the approval)');
select is((public.admin_cancellations_list('pending', 25, 0) ->> 'total')::int, 1, 'one is still waiting');
select tests.back();

select * from finish();
rollback;
