-- Migration 0131: a job whose worker was replaced starts a new 24 hours, the old visit's flags do not follow it, and a quote whose
-- visit time has passed cannot be accepted. Every job here was posted 30 hours ago unless it says otherwise.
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
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Rana Two', 'res2@test.dev', '03001110002', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'w2@test.dev', '03005556666', 'approved');
insert into public.worker_details (profile_id, about) values
  ('00000000-0000-0000-0000-0000000000b1', 'Plumber for ten years'),
  ('00000000-0000-0000-0000-0000000000b2', null);
insert into public.worker_categories (worker_id, category_id) select id, 1 from public.profiles where role = 'worker' and id::text like '00000000-0000-0000-0000-%';
insert into public.worker_areas (worker_id, phase) select id, 6 from public.profiles where role = 'worker' and id::text like '00000000-0000-0000-0000-%';

create function tests.make_job(p_title text, p_photo text, p_stop text) returns uuid
language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home', 6::smallint, 'Lane 4', '12-C', '2nd', true);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing today', 'asap', null, null, null, null, array[p_photo]);
  perform public.post_job(v_job);
  if p_stop in ('quoted', 'scheduled') then
    perform tests.act('00000000-0000-0000-0000-0000000000b1');
    perform public.express_interest(v_job);
    perform public.submit_quote(v_job, 3000, now() + interval '1 day', now() + interval '1 day 2 hours');
  end if;
  if p_stop = 'scheduled' then
    perform tests.act('00000000-0000-0000-0000-0000000000a1');
    perform public.accept_quote((select id from public.quotes where job_id = v_job and status = 'sent'));
  end if;
  perform tests.back();
  return v_job;
end $$;

insert into auth.users (id, aud, role, email) values ('00000000-0000-0000-0000-0000000000f1', 'authenticated', 'authenticated', 'zadmin@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000f1', 'admin', 'Staff Z', 'zadmin@test.dev', '03009990991', 'approved');
insert into auth.sessions (id, user_id) values ('00000000-0000-0000-0000-00000000f101', '00000000-0000-0000-0000-0000000000f1');
insert into public.admin_verified_sessions (session_id, user_id) values ('00000000-0000-0000-0000-00000000f101', '00000000-0000-0000-0000-0000000000f1');
create function tests.staff() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000f1","role":"authenticated","session_id":"00000000-0000-0000-0000-00000000f101"}', true);
  execute 'set local role authenticated';
end $$;
grant execute on function tests.staff() to authenticated;

create temp table t as select
  tests.make_job('By customer', '00000000-0000-0000-0000-0000000000a1/p1.jpg', 'scheduled') as c,
  tests.make_job('By staff', '00000000-0000-0000-0000-0000000000a1/p2.jpg', 'scheduled') as s,
  tests.make_job('Reported', '00000000-0000-0000-0000-0000000000a1/p3.jpg', 'scheduled') as rep,
  tests.make_job('Never replaced', '00000000-0000-0000-0000-0000000000a1/p4.jpg', 'open') as n,
  tests.make_job('Late quote', '00000000-0000-0000-0000-0000000000a1/p5.jpg', 'quoted') as late,
  tests.make_job('Good quote', '00000000-0000-0000-0000-0000000000a1/p6.jpg', 'quoted') as good;
grant select on t to authenticated;
create temp table was as select id, now() - interval '30 hours' as posted from public.jobs where id in (select c from t union select s from t union select rep from t union select n from t);
update public.jobs j set posted_at = w.posted, urgency = 'scheduled', preferred_date = (now() at time zone 'Asia/Karachi')::date - 2,
       stuck_since = now(), stuck_reason = 'scheduled_not_started', worker_reminded_at = now(), worker_overdue_notified_at = now()
  from was w where w.id = j.id;
update public.jobs set under_review_reason = 'worker_suspended' where id = (select c from t);
update public.jobs set under_review_reason = 'report_unsafe' where id = (select rep from t);
insert into public.job_events (job_id, event_type, created_at) select c, 'expiry_reminder', now() - interval '10 hours' from t;

select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok(format('select public.replace_worker(%L, %L)', (select c from t), 'late'), 'the customer replaces the worker');
select lives_ok(format('select public.replace_worker(%L, %L)', (select rep from t), 'late'), 'and on the job with an unsafe report');
select tests.staff();
select lives_ok(format('select public.admin_job_replace_worker(%L, %L)', (select s from t), 'late'), 'staff replace the worker');

-- the other worker sees and can take both jobs, although they were posted 30 hours ago
select tests.act('00000000-0000-0000-0000-0000000000b2');
select ok(exists (select 1 from public.worker_feed where id = (select c from t)), 'a job replaced by the customer is offered again');
select ok(exists (select 1 from public.worker_feed where id = (select s from t)), 'a job replaced by staff is offered again');
select ok((select expires_at > now() + interval '23 hours' from public.worker_feed where id = (select c from t)), 'with a full new 24 hours');
select ok(not exists (select 1 from public.worker_feed where id = (select n from t)), 'a job that was never replaced still leaves the feed after 24 hours');
select tests.back();

select private.sweep_expired_jobs();
select is((select status::text from public.jobs where id = (select c from t)), 'open', 'the hourly sweep keeps the job replaced by the customer');
select is((select status::text from public.jobs where id = (select s from t)), 'open', 'and the one replaced by staff');
select is((select status::text from public.jobs where id = (select n from t)), 'expired', 'an old job nobody took still expires');
select is((select j.posted_at from public.jobs j where j.id = (select c from t)), (select posted from was where id = (select c from t)), 'posted_at does not change (Analytics counts by it)');

-- the day the customer chose is over: the job moves to the next possible day, so it can be quoted
select ok((select bool_and(preferred_date >= (now() at time zone 'Asia/Karachi')::date) from public.jobs where id in ((select c from t), (select s from t))), 'the passed day is moved');
select is(private.reopened_day((now() at time zone 'Asia/Karachi')::date + 5), (now() at time zone 'Asia/Karachi')::date + 5, 'a day still to come is kept');
select is(private.reopened_day(null), null, 'a job with no day keeps no day');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select lives_ok(format('select public.accept_job(%L, 500, 0, null, null, %L)', (select c from t),
  (select greatest(now() + interval '45 minutes', (preferred_date + time '00:01') at time zone 'Asia/Karachi') from public.worker_feed where id = (select c from t))),
  'the new worker can quote it');
select tests.back();

-- flags of the old visit
select ok((select stuck_since is null and stuck_reason is null from public.jobs where id = (select c from t)), 'the stuck flag is gone');
select ok((select worker_reminded_at is null and worker_overdue_notified_at is null from public.jobs where id = (select c from t)), 'the next worker gets their own reminder and overdue notice');
select is((select under_review_reason from public.jobs where id = (select c from t)), null, 'the old worker''s suspension flag is gone');
select is((select under_review_reason from public.jobs where id = (select rep from t)), 'report_unsafe', 'a flag from an unsafe report stays for staff');

-- the 20-hour reminders count from the new start, once more
update public.jobs set open_since = now() - interval '21 hours' where id = (select c from t);
insert into public.notifications (user_id, type, job_id, payload, created_at)
  select '00000000-0000-0000-0000-0000000000b2', 'job_expiring', c, '{}', now() - interval '28 hours' from t;
update public.job_events set created_at = now() - interval '28 hours' where event_type = 'expiry_reminder' and job_id = (select c from t);
select private.sweep_expired_jobs();
select private.sweep_expired_jobs();
select private.send_worker_expiry_reminders();
select private.send_worker_expiry_reminders();
select is((select count(*)::integer from public.job_events where event_type = 'expiry_reminder' and job_id = (select c from t)), 2, 'the customer is reminded once in the new period');
select is((select count(*)::integer from public.notifications where type = 'job_expiring' and user_id = '00000000-0000-0000-0000-0000000000b2' and job_id = (select c from t)), 2, 'and so is the worker who quoted');
update public.jobs set open_since = now() - interval '25 hours' where id = (select c from t);
select private.sweep_expired_jobs();
select is((select status::text from public.jobs where id = (select c from t)), 'expired', 'the new 24 hours also end');

-- a quote whose visit time has passed
update public.quotes set visit_start = now() - interval '3 hours', visit_end = now() - interval '2 hours' where job_id = (select late from t);
update public.quotes set visit_start = now() + interval '3 hours', visit_end = now() + interval '4 hours' where job_id = (select good from t);
create temp table q as select (select id from public.quotes where job_id = (select late from t) and status = 'sent') as late, (select id from public.quotes where job_id = (select good from t) and status = 'sent') as good;
grant select on q to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok(format('select public.accept_quote(%L)', (select late from q)), 'the visit time on this quote has already passed: ask for another time or choose another worker', 'a visit cannot be booked in the past');
select lives_ok(format('select public.accept_quote(%L)', (select good from q)), 'a visit still ahead is booked');
select tests.back();
select is((select status::text from public.jobs where id = (select late from t)), 'quoted', 'the refused job is unchanged');

select * from finish();
rollback;
