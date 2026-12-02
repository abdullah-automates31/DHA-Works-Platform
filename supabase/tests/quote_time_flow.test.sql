-- Migration 0085: the worker proposes the arrival time on the customer's day; the customer can ask for another time; the worker accepts,
-- suggests another time or declines. Every change of time raises quotes.revision, so a stale accept is refused.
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
  ('00000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'res2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida One', 'res1@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Rida Two', 'res2@test.dev', '03001110002', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'w2@test.dev', '03005556666', 'approved');
insert into public.worker_details (profile_id) values
  ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into public.worker_categories (worker_id, category_id) values
  ('00000000-0000-0000-0000-0000000000b1', 1), ('00000000-0000-0000-0000-0000000000b2', 1);
insert into public.worker_areas (worker_id, phase) values
  ('00000000-0000-0000-0000-0000000000b1', 6), ('00000000-0000-0000-0000-0000000000b2', 6);

create function tests.make_job(p_title text, p_n text, p_date date, p_from time) returns uuid
language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing',
                                 case when p_date is null then 'asap' else 'scheduled' end::public.job_urgency,
                                 p_date, p_from, case when p_from is null then null else p_from + interval '1 hour' end, null,
                                 array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;

-- Times on "tomorrow" in Karachi
create temp table k as select (now() at time zone 'Asia/Karachi')::date + 1 as d;
create temp table w as select
  ((k.d + time '15:00') at time zone 'Asia/Karachi') as t15, ((k.d + time '16:00') at time zone 'Asia/Karachi') as t16,
  ((k.d + time '17:00') at time zone 'Asia/Karachi') as t17, ((k.d + time '18:00') at time zone 'Asia/Karachi') as t18,
  ((k.d + time '19:00') at time zone 'Asia/Karachi') as t19, ((k.d + time '20:00') at time zone 'Asia/Karachi') as t20,
  ((k.d + time '11:00') at time zone 'Asia/Karachi') as t11, ((k.d + time '06:00') at time zone 'Asia/Karachi') as t06,
  ((k.d + time '22:00') at time zone 'Asia/Karachi') as t22, (((k.d + 1) + time '15:00') at time zone 'Asia/Karachi') as next_day_15,
  (((k.d + 1) + time '01:00') at time zone 'Asia/Karachi') as next_day_01
from k;
-- day-only jobs (no exact time), one per scenario, and an old job whose customer chose a time (window_from)
create temp table t as select
  tests.make_job('Accept as offered', '1', (select d from k), null) as a,
  tests.make_job('Exact time request', '2', (select d from k), null) as b,
  tests.make_job('Window request', '3', (select d from k), null) as c,
  tests.make_job('Counter and rounds', '4', (select d from k), null) as d,
  tests.make_job('Decline', '5', (select d from k), null) as e,
  tests.make_job('Old job with a customer time', '6', (select d from k), time '14:00') as f;
grant select on k, w, t to authenticated;

-- 1. The worker proposes a time on the customer's day -----------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$ select public.accept_job((select a from t), 3000) $$, 'choose the time you will arrive', 'a day-only job needs the worker''s time');
select throws_ok($$ select public.accept_job((select a from t), 3000, 0, null, null, (select next_day_15 from w)) $$, null, 'a time on another day is refused');
select lives_ok($$ select public.accept_job((select a from t), 3000, 0, null, null, (select t15 from w)) $$, 'a time on the customer''s day is accepted');
select tests.back();
-- Migration 0091: no daytime limit any more, an arrival time only has to be on the customer's day and 30 minutes ahead
select is(private.setting_int('visit_first_hour', 8), 0, 'the first allowed hour is 0');
select is(private.setting_int('visit_last_hour', 21), 23, 'the last allowed hour is 23, so up to 23:59');
select lives_ok($$ select private.check_arrival_time(j, (select t06 from w)) from public.jobs j where j.id = (select a from t) $$, 'an early morning arrival is allowed');
select lives_ok($$ select private.check_arrival_time(j, (select t22 from w)) from public.jobs j where j.id = (select a from t) $$, 'a late evening arrival is allowed');
select throws_ok($$ select private.check_arrival_time(j, now() + interval '10 minutes') from public.jobs j where j.id = (select a from t) $$, null, 'a time less than 30 minutes ahead is still refused');
select is((select visit_start from public.quotes where job_id = (select a from t)), (select t15 from w), 'the quote carries the worker''s time');
select is((select visit_end from public.quotes where job_id = (select a from t)), (select t16 from w), 'the stored end is only the placeholder, one hour later');

select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select visit_start from public.resident_quotes where job_id = (select a from t)), (select t15 from w), 'the customer sees the proposed time');
select is((select time_requests_left from public.resident_quotes where job_id = (select a from t)), 3, 'and that three requests for another time are left');
select is((select time_request_status from public.resident_quotes where job_id = (select a from t)), null, 'no request yet');
select lives_ok($$ select public.accept_quote((select id from public.resident_quotes where job_id = (select a from t)), 0::smallint) $$, 'accepting the proposed time books it');
select tests.back();
select is((select scheduled_start from public.jobs where id = (select a from t)), (select t15 from w), 'the job is booked at the worker''s time');

-- 2. The customer asks for an exact other time; the worker accepts -------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.accept_job((select b from t), 2500, 0, null, null, (select t15 from w)) $$, 'a worker quotes the second job at 15:00');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a2');
select throws_ok($$ select public.request_another_time((select id from public.quotes where job_id = (select b from t)), (select t17 from w)) $$, 'quote not found', 'another customer cannot ask');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select b from t)), (select t15 from w)) $$, 'that is the time the worker already offered', 'asking for the time already offered is refused');
select throws_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select b from t)), (select next_day_15 from w)) $$, null, 'another day is refused');
select throws_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select b from t)), (select t22 from w), (select next_day_01 from w)) $$, 'the window must end on the same day, before 23:00', 'a window that runs past midnight is refused');
select throws_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select b from t)), (select t11 from w), (select t19 from w)) $$, 'ask for a window of at most 6 hours', 'a window wider than six hours is refused');
select throws_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select b from t)), (select t17 from w), (select t16 from w)) $$, 'the end of the window must be after its start', 'a backwards window is refused');
select lives_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select b from t)), (select t17 from w)) $$, 'the customer asks for 17:00');
select throws_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select b from t)), (select t18 from w)) $$, 'you already asked for another time: wait for the worker to answer', 'only one request can wait');
select throws_ok($$ select public.accept_quote((select id from public.resident_quotes where job_id = (select b from t))) $$, 'the worker has not answered your request for another time yet', 'the quote cannot be accepted while a request waits');
select is((select time_request_status from public.resident_quotes where job_id = (select b from t)), 'pending', 'the customer sees the request is waiting');
select is((select time_requests_left from public.resident_quotes where job_id = (select b from t)), 2, 'and two are left');
select tests.back();
select is((select count(*)::int from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'time_change_requested' and job_id = (select b from t)), 1, 'the worker is notified');

create temp table rq as select id from public.quote_time_requests where quote_id = (select id from public.quotes where job_id = (select b from t));
grant select on rq to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select count(*)::int from public.my_time_requests()), 0, 'another worker sees no requests');
select throws_ok($$ select public.respond_time_request((select id from rq), 'accept') $$, 'request not found', 'and cannot answer someone else''s request');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$ select public.respond_time_request((select id from rq), 'accept') $$, null, 'a customer cannot answer a request');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select count(*)::int from public.my_time_requests()), 1, 'the worker sees the request');
select is((select window_from from public.my_time_requests() limit 1), (select t17 from w), 'with the time that was asked for');
select throws_ok($$ select public.revise_quote((select quote_id from public.my_time_requests() limit 1), 2400, 0, null, null) $$, 'answer the customer''s request for another time first', 'a price change waits until the request is answered');
select lives_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'accept') $$, 'the worker accepts 17:00');
select tests.back();
select is((select visit_start from public.quotes where job_id = (select b from t)), (select t17 from w), 'the quote now carries 17:00');
select is((select revision from public.quotes where job_id = (select b from t)), 1::smallint, 'the revision went up, so an old screen cannot accept');
select is((select count(*)::int from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and type = 'time_change_accepted' and job_id = (select b from t)), 1, 'the customer is notified');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select time_request_status from public.resident_quotes where job_id = (select b from t)), 'accepted', 'the customer sees it was accepted');
select throws_ok($$ select public.accept_quote((select id from public.resident_quotes where job_id = (select b from t)), 0::smallint) $$, 'the worker changed the quote', 'an accept made on the old time is refused');
select lives_ok($$ select public.accept_quote((select id from public.resident_quotes where job_id = (select b from t)), 1::smallint) $$, 'accepting what the customer saw works');
select tests.back();
select is((select scheduled_start from public.jobs where id = (select b from t)), (select t17 from w), 'the job is booked at 17:00');

-- 3. A window: the worker must pick a time inside it ---------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b2');
select lives_ok($$ select public.accept_job((select c from t), 2000, 0, null, null, (select t11 from w)) $$, 'the second worker quotes the third job at 11:00');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select c from t)), (select t16 from w), (select t18 from w)) $$, 'the customer asks for 16:00 to 18:00');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select throws_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'accept') $$, 'choose a time inside the window the customer asked for', 'accepting a window needs a time');
select throws_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'accept', (select t19 from w)) $$, 'choose a time inside the window the customer asked for', 'a time outside the window is refused');
select lives_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'accept', (select t17 from w)) $$, 'a time inside the window is accepted');
select tests.back();
select is((select visit_start from public.quotes where job_id = (select c from t)), (select t17 from w), 'the quote carries the time the worker picked inside the window');

-- 4. Suggest another time, and the limit on rounds ------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.accept_job((select d from t), 1800, 0, null, null, (select t15 from w)) $$, 'a worker quotes the fourth job at 15:00');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select d from t)), (select t17 from w)) $$, 'round 1: the customer asks for 17:00');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'counter') $$, 'choose a time', 'a suggestion needs a time');
select lives_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'counter', (select t16 from w)) $$, 'the worker suggests 16:00');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select time_request_status from public.resident_quotes where job_id = (select d from t)), 'countered', 'the customer sees a suggestion');
select is((select time_request_response from public.resident_quotes where job_id = (select d from t)), (select t16 from w), 'with the suggested time');
select is((select visit_start from public.resident_quotes where job_id = (select d from t)), (select t16 from w), 'which is now the quote''s time');
select lives_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select d from t)), (select t18 from w)) $$, 'round 2: the customer asks again');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'counter', (select t17 from w)) $$, 'the worker suggests 17:00');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select d from t)), (select t19 from w)) $$, 'round 3: the customer asks once more');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'counter', (select t18 from w)) $$, 'the worker suggests 18:00');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select time_requests_left from public.resident_quotes where job_id = (select d from t)), 0, 'no requests are left');
select throws_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select d from t)), (select t20 from w)) $$, 'you can ask for another time 3 times on one quote: accept this one or choose another worker', 'a fourth request is refused');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.revise_quote((select id from public.quotes where job_id = (select d from t)), 1700, 0, null, null) $$, 'the one price change is still available after the time changes');
select throws_ok($$ select public.revise_quote((select id from public.quotes where job_id = (select d from t)), 1600, 0, null, null) $$, 'you have already changed this quote once', 'and only once');
select tests.back();
select is((select visit_start from public.quotes where job_id = (select d from t)), (select t18 from w), 'a price change keeps the agreed time');
select is((select revision from public.quotes where job_id = (select d from t)), 4::smallint, 'three time changes and one price change: revision 4');

-- 5. Decline to proceed ----------------------------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.accept_job((select e from t), 1500, 0, null, null, (select t15 from w)) $$, 'a worker quotes the fifth job');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select e from t)), (select t19 from w)) $$, 'the customer asks for 19:00');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'maybe') $$, 'choose accept, counter or decline', 'an unknown answer is refused');
select lives_ok($$ select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'decline') $$, 'the worker declines to proceed');
select tests.back();
select is((select status::text from public.quotes where job_id = (select e from t)), 'withdrawn', 'the quote is withdrawn');
select isnt((select status::text from public.jobs where id = (select e from t)), 'quoted', 'the job is no longer waiting on that quote');
select is((select count(*)::int from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and type = 'time_change_declined' and job_id = (select e from t)), 1, 'the customer is told');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$ select public.accept_job((select e from t), 1500, 0, null, null, (select t15 from w)) $$, 'you declined this job', 'the worker who declined cannot quote the job again');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select lives_ok($$ select public.accept_job((select e from t), 1400, 0, null, null, (select t16 from w)) $$, 'but another worker can');
select tests.back();

-- 6. A job posted before this change with a customer time still books that time -------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.accept_job((select f from t), 1200) $$, 'a quote without a time on a job with a customer time is accepted');
select tests.back();
select is((select visit_start from public.quotes where job_id = (select f from t)), (((select d from k) + time '14:00') at time zone 'Asia/Karachi'), 'and carries the customer''s time');

-- The worker app reads these columns of its own quote on the job status screen (a missing column grant made it fail, 0087)
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select id, created_at, total, materials, status, price_revisions, visit_start, visit_end, material_bill_path, busy_eta_pending from public.quotes where job_id = (select a from t) $$, 'the worker can read its own quote the way the status screen does');
select lives_ok($$ select id, status, labour, materials, materials_note, price_revisions from public.quotes where job_id = (select a from t) $$, 'and the way Change quote does');
select tests.back();

-- 7. Staff can switch asking for another time off (migration 0086, Settings > Jobs and booking) ------------------------------------------------------
select tests.back();
update public.app_settings set value = '0'::jsonb where key = 'time_request_max_rounds';
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select time_requests_left from public.resident_quotes where job_id = (select f from t)), 0, 'with the rule at 0 the customer sees no requests left');
select throws_ok($$ select public.request_another_time((select id from public.resident_quotes where job_id = (select f from t)), (select t17 from w)) $$, 'asking for another time is switched off', 'and cannot ask');
select tests.back();
select is((select count(*)::int from private.rule_registry() where key in ('time_request_max_rounds', 'busy_estimate_window_hours') and grp = 'jobs'), 2, 'both rules are editable under Jobs and booking');

-- Access ------------------------------------------------------------------------------------------------------------------------------------------------------
select is(has_function_privilege('anon', 'public.request_another_time(uuid, timestamptz, timestamptz)', 'execute'), false, 'signed-out callers cannot ask');
select is(has_function_privilege('anon', 'public.respond_time_request(uuid, text, timestamptz)', 'execute'), false, 'or answer');
select is(has_function_privilege('anon', 'public.my_time_requests()', 'execute'), false, 'or list');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$ select * from public.quote_time_requests $$, '42501', 'permission denied for table quote_time_requests', 'the requests table is not readable directly');
select tests.back();
select is(has_function_privilege('authenticated', 'private.check_arrival_time(public.jobs, timestamptz)', 'execute'), false, 'the time check is not callable by apps');

select * from finish();
rollback;
