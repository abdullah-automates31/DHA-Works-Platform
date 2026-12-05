-- Migration 0105: admin_job_schedule (the overdue badge and the history of the visit time on the job page).
-- Wrong callers first, then the content on a small known data set: a job whose time was changed and accepted, one whose request was declined,
-- and scheduled jobs that are, and are not, past the two-hour rule.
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

-- a1 resident; b1 and b2 approved workers; c1 admin with a code-verified session; c2 admin with a password-only session.
insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'w2@test.dev', '03005556666', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '03009990002', 'approved');
insert into public.worker_details (profile_id) values
  ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into public.worker_categories (worker_id, category_id) values
  ('00000000-0000-0000-0000-0000000000b1', 1), ('00000000-0000-0000-0000-0000000000b2', 1);
insert into public.worker_areas (worker_id, phase) values
  ('00000000-0000-0000-0000-0000000000b1', 6), ('00000000-0000-0000-0000-0000000000b2', 6);
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

create function tests.make_job(p_title text, p_n text, p_date date, p_post boolean default true) returns uuid language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing',
                                 case when p_date is null then 'asap' else 'scheduled' end::public.job_urgency,
                                 p_date, null, null, null, array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  if p_post then
    perform public.post_job(v_job);
  end if;
  perform tests.back();
  return v_job;
end $$;

-- Times on "tomorrow" in Karachi
create temp table k as select (now() at time zone 'Asia/Karachi')::date + 1 as d;
create temp table w as select
  ((k.d + time '15:00') at time zone 'Asia/Karachi') as t15, ((k.d + time '17:00') at time zone 'Asia/Karachi') as t17,
  ((k.d + time '18:00') at time zone 'Asia/Karachi') as t18, ((k.d + time '19:00') at time zone 'Asia/Karachi') as t19
from k;
-- ja: time changed and accepted. jb: a request that the worker declines. jc and jd: scheduled, past and not past the two-hour rule.
-- je: open job with no quote. jf: a draft nobody posted.
create temp table t as select
  tests.make_job('Time changed', '1', (select d from k)) as ja,
  tests.make_job('Time declined', '2', (select d from k)) as jb,
  tests.make_job('Three hours late', '3', (select d from k)) as jc,
  tests.make_job('Ninety minutes late', '4', (select d from k)) as jd,
  tests.make_job('Open, no quote', '5', (select d from k)) as je,
  tests.make_job('Draft', '6', (select d from k), false) as jf;
grant select on k, w, t to authenticated;

-- ja: b1 proposes 15:00, the customer asks for 17:00, b1 accepts, the customer books the new time (revision 1).
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.accept_job((select ja from t), 3000, 0, null, null, (select t15 from w));
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.request_another_time((select id from public.resident_quotes where job_id = (select ja from t)), (select t17 from w));
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'accept');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.accept_quote((select id from public.resident_quotes where job_id = (select ja from t)), 1::smallint);
select tests.back();

-- jb: b2 proposes 15:00, the customer asks for a 17:00 to 19:00 window, b2 declines (the quote is withdrawn).
select tests.act('00000000-0000-0000-0000-0000000000b2');
select public.accept_job((select jb from t), 2500, 0, null, null, (select t15 from w));
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.request_another_time((select id from public.resident_quotes where job_id = (select jb from t)), (select t17 from w), (select t19 from w));
select tests.act('00000000-0000-0000-0000-0000000000b2');
select public.respond_time_request((select request_id from public.my_time_requests() limit 1), 'decline');
select tests.back();

-- jc and jd: b1 quotes, the customer books, then the agreed start is moved into the past by hand.
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.accept_job((select jc from t), 1000, 0, null, null, (select t15 from w));
select public.accept_job((select jd from t), 1100, 0, null, null, (select t15 from w));
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.accept_quote((select id from public.resident_quotes where job_id = (select jc from t)), 0::smallint);
select public.accept_quote((select id from public.resident_quotes where job_id = (select jd from t)), 0::smallint);
select tests.back();
update public.jobs set scheduled_start = now() - interval '3 hours', scheduled_end = now() - interval '2 hours' where id = (select jc from t);
update public.jobs set scheduled_start = now() - interval '90 minutes', scheduled_end = now() - interval '30 minutes' where id = (select jd from t);

-- 1. Wrong callers --------------------------------------------------------------------------------------------------------------
select is(has_function_privilege('anon', 'public.admin_job_schedule(uuid)', 'execute'), false, 'anon cannot run admin_job_schedule');
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_job_schedule((select ja from t))$$, '42501', 'not available', 'a password-only admin is refused');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.admin_job_schedule((select ja from t))$$, '42501', 'not available', 'a resident is refused');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_job_schedule((select ja from t))$$, '42501', 'not available', 'a worker is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select throws_ok($$select public.admin_job_schedule(gen_random_uuid())$$, 'P0001', 'no such job', 'an unknown job is refused');
select throws_ok($$select public.admin_job_schedule((select jf from t))$$, 'P0001', 'no such job', 'a draft is not visible to staff');
select throws_ok($$select public.admin_job_schedule(null::uuid)$$, 'P0001', 'no such job', 'a null id is refused');

-- 2. A job whose time was changed and accepted --------------------------------------------------------------------------------------
select is((select (public.admin_job_schedule((select ja from t)) -> 'requested' ->> 'preferred_date')::date), (select d from k), 'ja: the customer asked for tomorrow');
select is((select (public.admin_job_schedule((select ja from t)) -> 'agreed' ->> 'start')::timestamptz), (select t17 from w), 'ja: the agreed time is 17:00');
select is((select public.admin_job_schedule((select ja from t)) -> 'overdue'), 'null'::jsonb, 'ja: not overdue (the visit is tomorrow)');
select is((select jsonb_array_length(public.admin_job_schedule((select ja from t)) -> 'quotes')), 1, 'ja: one quote');
select is((select (public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 ->> 'proposed_start')::timestamptz), (select t15 from w), 'ja: the worker first proposed 15:00');
select is((select (public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 ->> 'visit_start')::timestamptz), (select t17 from w), 'ja: the quote now carries 17:00');
select is((select (public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 ->> 'accepted')::boolean), true, 'ja: the quote is the accepted one');
select is((select public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 ->> 'worker_name'), 'Usman One', 'ja: the worker is named');
select is((select jsonb_array_length(public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 -> 'requests')), 1, 'ja: one request for another time');
select is((select public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 -> 'requests' -> 0 ->> 'status'), 'accepted', 'ja: the worker accepted it');
select is((select (public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 -> 'requests' -> 0 ->> 'from')::timestamptz), (select t17 from w), 'ja: the customer asked for 17:00');
select is((select public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 -> 'requests' -> 0 -> 'to'), 'null'::jsonb, 'ja: an exact time has no window end');
select is((select (public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 -> 'requests' -> 0 ->> 'response_time')::timestamptz), (select t17 from w), 'ja: the worker settled on 17:00');
select isnt((select public.admin_job_schedule((select ja from t)) -> 'quotes' -> 0 -> 'requests' -> 0 ->> 'answered_at'), null, 'ja: the answer has a time');

-- 3. A request the worker declined -----------------------------------------------------------------------------------------------------
select is((select public.admin_job_schedule((select jb from t)) -> 'quotes' -> 0 ->> 'status'), 'withdrawn', 'jb: the quote was withdrawn by the decline');
select is((select public.admin_job_schedule((select jb from t)) -> 'quotes' -> 0 -> 'requests' -> 0 ->> 'status'), 'declined', 'jb: the request is shown as declined');
select is((select (public.admin_job_schedule((select jb from t)) -> 'quotes' -> 0 -> 'requests' -> 0 ->> 'to')::timestamptz), (select t19 from w), 'jb: the window end is kept');
select is((select public.admin_job_schedule((select jb from t)) -> 'quotes' -> 0 -> 'requests' -> 0 -> 'response_time'), 'null'::jsonb, 'jb: a decline has no settled time');
select is((select (public.admin_job_schedule((select jb from t)) -> 'quotes' -> 0 ->> 'accepted')::boolean), false, 'jb: no accepted quote');
select is((select public.admin_job_schedule((select jb from t)) -> 'agreed' -> 'start'), 'null'::jsonb, 'jb: nothing is agreed');

-- 4. The overdue badge --------------------------------------------------------------------------------------------------------------------
select is((select public.admin_job_schedule((select jc from t)) -> 'overdue' is not null), true, 'jc: three hours past the agreed start is overdue');
select cmp_ok((select (public.admin_job_schedule((select jc from t)) -> 'overdue' ->> 'minutes')::integer), '>=', 180, 'jc: the minutes are counted from the agreed start');
select cmp_ok((select (public.admin_job_schedule((select jc from t)) -> 'overdue' ->> 'minutes')::integer), '<', 185, 'jc: and are about three hours');
select is((select (public.admin_job_schedule((select jc from t)) -> 'overdue' ->> 'since')::timestamptz < now()), true, 'jc: overdue since a moment in the past (start plus two hours)');
select is((select public.admin_job_schedule((select jd from t)) -> 'overdue'), 'null'::jsonb, 'jd: ninety minutes past is not yet overdue (the rule is two hours)');
select is((select public.admin_job_schedule((select je from t)) -> 'overdue'), 'null'::jsonb, 'je: an open job is never overdue');
select is((select jsonb_array_length(public.admin_job_schedule((select je from t)) -> 'quotes')), 0, 'je: no quotes');
select is((select public.admin_job_schedule((select je from t)) -> 'agreed' -> 'start'), 'null'::jsonb, 'je: nothing agreed');
-- the rule is a plain time check: a job that is also stuck is still overdue here (the dashboard lists it once, as stuck)
select tests.back();
update public.jobs set stuck_since = now() - interval '1 hour', stuck_reason = 'scheduled_not_started' where id = (select jc from t);
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select public.admin_job_schedule((select jc from t)) -> 'overdue' is not null), true, 'jc: still overdue when it is also flagged stuck');
-- a job that is no longer scheduled is not overdue
select tests.back();
update public.jobs set status = 'cancelled' where id = (select jc from t);
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select public.admin_job_schedule((select jc from t)) -> 'overdue'), 'null'::jsonb, 'jc: a cancelled job is not overdue');

-- 5. Nothing private leaks ----------------------------------------------------------------------------------------------------------------
select is((select public.admin_job_schedule((select ja from t))::text ~ '0300|0301|03[0-9]{9}|\+92'), false, 'no phone number appears in the result');
select is((select count(*) from jsonb_object_keys(public.admin_job_schedule((select ja from t)))), 4::bigint, 'the result has exactly four parts: requested, agreed, overdue, quotes');
select tests.back();

select * from finish();
rollback;
