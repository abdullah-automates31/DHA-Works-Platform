-- Migration 0147: quotes, suspension, cancellation requests, reviews, notices, and things sent twice.
begin;
select no_plan();
-- This file posts many jobs for one customer: the daily posting limit (0149) is off here.
insert into public.app_settings (key, value) values ('post_job_daily_limit', '0') on conflict (key) do update set value = excluded.value;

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
create function tests.try(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return sqlerrm;
end $$;
create function tests.st(p_job uuid) returns text language sql stable security definer as $$ select status::text from public.jobs where id = p_job $$;
grant execute on function tests.act(uuid, uuid), tests.back(), tests.try(text), tests.st(uuid) to authenticated;

insert into auth.users (id, aud, role, email)
select ('00000000-0000-0000-0000-0000000000' || n)::uuid, 'authenticated', 'authenticated', n || '@test.dev' from unnest(array['a1', 'b1', 'b2', 'c1']) n;
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'a1@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'b1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'b2@test.dev', '03005556666', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'c1@test.dev', '03009990001', 'approved');
insert into public.worker_details (profile_id) select id from public.profiles where role = 'worker';
insert into public.worker_categories (worker_id, category_id) select id, 1 from public.profiles where role = 'worker';
insert into public.worker_areas (worker_id, phase) select id, 6 from public.profiles where role = 'worker';
insert into auth.sessions (id, user_id) values ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');
insert into public.admin_verified_sessions (session_id, user_id) values ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

create function tests.posted(p_n text) returns uuid language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, 'Job ' || p_n, 'Needs fixing today', 'asap'::public.job_urgency, null, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/q' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;
create function tests.booked(p_n text, p_worker uuid) returns uuid language plpgsql as $$
declare
  v_job uuid := tests.posted(p_n);
begin
  perform tests.act(p_worker);
  perform public.accept_job(v_job, 1000);
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  perform public.accept_quote((select id from public.resident_quotes where job_id = v_job));
  perform tests.back();
  return v_job;
end $$;

-- 1. The same quote sent twice --------------------------------------------------------------------------------------------------------------
create temp table q as select tests.posted('q1') as j1;
grant select on q to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b1');
create temp table sent as select public.accept_job((select j1 from q), 1000, 500, 'pipe', 'today') as id;
grant select on sent to authenticated;
select is(public.accept_job((select j1 from q), 1000, 500, 'pipe', 'today'), (select id from sent), 'the same quote again gives the first one back');
select is(tests.try($$select public.accept_job((select j1 from q), 900, 500, 'pipe', 'today')$$), 'this job is not available: you already sent a quote on it', 'another price is not a repeat');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try($$select public.accept_job((select j1 from q), 1000, 500, 'pipe', 'today')$$), 'this job is not available', 'another worker gets the normal answer');
select tests.back();
select is((select count(*) from public.quotes where job_id = (select j1 from q)), 1::bigint, 'one quote is stored');
select is((select count(*) from public.notifications where job_id = (select j1 from q) and type = 'quote_received'), 1::bigint, 'and the customer was told once');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.accept_quote((select id from sent));
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(public.accept_job((select j1 from q), 1000, 500, 'pipe', 'today'), (select id from sent), 'also when the customer accepted it in the meantime');

-- 2. Withdrawing ends it for this job; at most five quotes wait for an answer -----------------------------------------------------------------
select tests.back();
create temp table w as select tests.posted('w1') as j1;
grant select on w to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.accept_job((select j1 from w), 1000);
select public.withdraw_quote((select id from public.quotes where job_id = (select j1 from w)));
select is(tests.try($$select public.accept_job((select j1 from w), 800)$$), 'this job is not available: you withdrew your quote on it', 'a worker who took the quote back cannot send a new price');
select is(tests.try($$select public.express_interest((select j1 from w))$$), 'this job is not available: you withdrew your quote on it', 'nor show interest in it again');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try($$select public.accept_job((select j1 from w), 800)$$), 'ok', 'another worker can take the job');
select tests.back();
create temp table five as select n, tests.posted('f' || n) as id from generate_series(1, 7) n;
grant select on five to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select string_agg(tests.try(format('select public.accept_job(%L, 1000)', id)), ',' order by n) from five where n <= 5), 'ok,ok,ok,ok,ok', 'five quotes can wait at the same time');
select is(tests.try($$select public.accept_job((select id from five where n = 6), 1000)$$), 'you already have 5 quotes waiting for an answer', 'the sixth is refused');
select public.express_interest((select id from five where n = 6));
select is(tests.try($$select public.submit_quote((select id from five where n = 6), 1000)$$), 'you already have 5 quotes waiting for an answer', 'also through the older function');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.reject_quote((select id from public.resident_quotes where job_id = (select id from five where n = 1)));
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.try($$select public.accept_job((select id from five where n = 6), 1000)$$), 'ok', 'an answered quote makes room');
select tests.back();
insert into public.app_settings (key, value) values ('worker_max_open_quotes', '0');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.try($$select public.accept_job((select id from five where n = 7), 1000)$$), 'ok', '0 means no limit');
select tests.back();
delete from public.app_settings where key = 'worker_max_open_quotes';

-- 3. A suspended worker's quotes ------------------------------------------------------------------------------------------------------------
delete from public.notifications;
create temp table s as select tests.booked('s1', '00000000-0000-0000-0000-0000000000b2') as booked;
grant select on s to authenticated;
delete from public.notifications;
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', true, 'Complaints from customers');
select tests.back();
select is((select count(*) from public.quotes where worker_id = '00000000-0000-0000-0000-0000000000b1' and status = 'sent'), 0::bigint, 'no quote of a suspended worker waits any more');
select is((select string_agg(distinct tests.st(id), ',') from five), 'open', 'their jobs are open for others again');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and type = 'staff_message' and payload ->> 'text' like 'The worker who sent you a quote for "Job f%'), 6::bigint, 'the customer is told for each job, without the reason');
select is(tests.st((select j1 from q)), 'scheduled', 'a job that is already booked is left for staff');
select is(tests.st((select booked from s)), 'scheduled', 'and so is another worker''s job');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.try($$select public.accept_job((select id from five where n = 2), 1000)$$), 'your account is suspended', 'a suspended worker cannot quote');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', false, 'Sorted out by phone');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.try($$select public.accept_job((select id from five where n = 2), 1000)$$), 'ok', 'after the suspension the worker may quote again: they did not withdraw it themselves');
select tests.back();
update public.profiles set account_status = 'suspended', suspension_reason = 'x' where id = '00000000-0000-0000-0000-0000000000b1';
select is(tests.st((select id from five where n = 2)), 'open', 'it works for every way to suspend, also a direct change');
update public.profiles set account_status = 'active', suspension_reason = null where id = '00000000-0000-0000-0000-0000000000b1';

-- 4. A cancellation request that waits for staff ----------------------------------------------------------------------------------------------
create temp table c as select tests.booked('c1', '00000000-0000-0000-0000-0000000000b2') as theirs, tests.booked('c2', '00000000-0000-0000-0000-0000000000b2') as own;
grant select on c to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.request_cancellation((select theirs from c), 'other', 'I found somebody else');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try($$select public.start_job((select theirs from c))$$), 'the customer asked to cancel this job: wait until DHA staff decide', 'the worker cannot start while the customer''s request waits');
select is(tests.st((select theirs from c)), 'scheduled', 'the job did not move');
select public.request_cancellation((select own from c), 'schedule_conflict', 'I am late');
select is(tests.try($$select public.start_job((select own from c))$$), 'ok', 'a worker who starts anyway takes back their own request');
select tests.back();
select is((select status::text from public.cancellation_requests where job_id = (select own from c)), 'withdrawn', 'the request is withdrawn');
select is((select count(*) from public.job_events where job_id = (select own from c) and event_type = 'cancellation_withdrawn'), 1::bigint, 'and that is written down');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.request_cancellation((select own from c), 'other', 'Too slow');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try($$select public.complete_job((select own from c))$$), 'the customer asked to cancel this job: wait until DHA staff decide', 'nor complete a job the customer wants to cancel');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_decide_cancellation((select r.id from public.cancellation_requests r where r.job_id = (select own from c) and r.status = 'pending'), false, 'The work is nearly done');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try($$select public.complete_job((select own from c))$$), 'ok', 'after staff declined it, the worker goes on');
select tests.back();
insert into public.cancellation_requests (job_id, requester_id, requester_role, reason_code) values ((select own from c), '00000000-0000-0000-0000-0000000000a1', 'resident', 'other');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try($$select public.record_cash_worker((select own from c), 1000)$$), 'the customer asked to cancel this job: wait until DHA staff decide', 'the cash waits for the decision too');
select tests.back();
select is((select worker_amount from public.cash_records where job_id = (select own from c)), null, 'and nothing was stored');
update public.cancellation_requests set status = 'declined', decided_at = now() where job_id = (select own from c) and status = 'pending';
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try($$select public.record_cash_worker((select own from c), 1000)$$), 'ok', 'then it is recorded');
select tests.back();

-- 5. Reviews hidden by staff ------------------------------------------------------------------------------------------------------------------
insert into public.reviews (job_id, resident_id, worker_id, behaviour, completeness, quality, hire_again, comment, hidden_at, hidden_by)
values ((select booked from s), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b2', 1, 1, 1, false, 'Bad words here', now(), '00000000-0000-0000-0000-0000000000c1');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.submit_review((select own from c), 5::smallint, 4::smallint, 3::smallint, true, 'Good work');
select is((select string_agg(r ->> 'comment', ',') from jsonb_array_elements(public.worker_public_profile('00000000-0000-0000-0000-0000000000b2') -> 'reviews') r), 'Good work', 'customers do not see the hidden review');
select tests.back();
select is((select rating_count || ' ' || rating_avg from public.worker_details where profile_id = '00000000-0000-0000-0000-0000000000b2'), '1 4.00', 'and it does not count again after the next review');

-- 6. Clear all, and old notices -----------------------------------------------------------------------------------------------------------------
delete from public.notifications;
insert into public.worker_dues (worker_id, job_id, amount, due_at) values ('00000000-0000-0000-0000-0000000000b2', (select booked from s), 200, now() + interval '3 hours');
select is(private.dues_reminders(), 1, 'the worker is reminded of a due');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select count(*) from public.notifications), 1::bigint, 'and sees the notice');
select public.clear_my_notifications();
select is((select count(*) from public.notifications), 0::bigint, 'Clear all empties the list');
select tests.back();
select is(private.dues_reminders(), 0, 'and does not bring the same reminder back');
select is((select count(*) from public.notifications where cleared_at is not null and read_at is not null), 1::bigint, 'the cleared notice is kept, read');
insert into public.notifications (user_id, type, created_at, cleared_at) values
  ('00000000-0000-0000-0000-0000000000b2', 'z_old', now() - interval '91 days', null), ('00000000-0000-0000-0000-0000000000b2', 'z_keep', now() - interval '89 days', null),
  ('00000000-0000-0000-0000-0000000000b2', 'z_cleared_old', now() - interval '20 days', now() - interval '15 days'), ('00000000-0000-0000-0000-0000000000b2', 'z_cleared_new', now() - interval '20 days', now() - interval '13 days');
select is(private.cleanup_notifications(), 2, 'the nightly run deletes notices over 90 days old and cleared ones after 14 days');
select is((select string_agg(type, ',' order by type) from public.notifications where type like 'z%'), 'z_cleared_new,z_keep', 'and leaves the others');
insert into public.app_settings (key, value) values ('notification_keep_days', '1') on conflict (key) do update set value = excluded.value;
insert into public.notifications (user_id, type, created_at) values ('00000000-0000-0000-0000-0000000000b2', 'z_week', now() - interval '8 days');
select private.cleanup_notifications();
select is((select count(*) from public.notifications where type = 'z_week'), 1::bigint, 'a wrong setting cannot delete notices younger than 14 days');
select is((select count(*) from cron.job where jobname = 'dw-notifications-cleanup'), 1::bigint, 'the run is scheduled');

-- 7. Sent twice, and limits -----------------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b2');
create temp table r as select public.file_report((select booked from s), 'other', 'He was rude', array['00000000-0000-0000-0000-0000000000b2/r1.jpg', '00000000-0000-0000-0000-0000000000b2/r1.jpg']) as id;
grant select on r to authenticated;
select is(public.file_report((select booked from s), 'other', 'He was rude', array['00000000-0000-0000-0000-0000000000b2/r1.jpg']), (select id from r), 'the same report again is the first one');
select isnt(public.file_report((select booked from s), 'other', 'He was rude again'), (select id from r), 'other words are another report');
select is(tests.try(format('select public.file_report(%L, ''other'', ''Many photos'', array(select ''00000000-0000-0000-0000-0000000000b2/m'' || g || ''.jpg'' from generate_series(1, 7) g))', (select booked from s))),
  'attach at most 6 photos to one report', 'seven photos are refused');
select is(tests.try(format('select public.file_report(%L, ''other'', ''Six photos'', array(select ''00000000-0000-0000-0000-0000000000b2/m'' || g || ''.jpg'' from generate_series(1, 6) g))', (select booked from s))), 'ok', 'six are fine');
select is(tests.try($$select public.file_report((select booked from s), 'unsafe', null, null)$$), 'ok', 'a report without text or photos works');
create temp table sup as select public.submit_support_request('App problem', 'The app is slow today') as id;
grant select on sup to authenticated;
select is(public.submit_support_request('App problem', ' The app is slow today '), (select id from sup), 'the same message again is the first one');
select isnt(public.submit_support_request('App problem', 'Something else now'), (select id from sup), 'another message is a new one');
create temp table doc as select public.submit_document_update('cnic_front', '00000000-0000-0000-0000-0000000000b2/update-1.jpg') as id;
grant select on doc to authenticated;
select is(public.submit_document_update('cnic_front', '00000000-0000-0000-0000-0000000000b2/update-1.jpg'), (select id from doc), 'the same file again is the first request');
select is((select string_agg(tests.try(format('select public.submit_document_update(''cnic_front'', ''00000000-0000-0000-0000-0000000000b2/update-%s.jpg'')', g)), ',' order by g) from generate_series(2, 7) g),
  'ok,ok,ok,ok,ok,too many document updates today; try again tomorrow', 'six files a day, also when each one replaces the one before');
select tests.back();
select is((select count(*) from public.report_photos where report_id = (select id from r)), 1::bigint, 'the photo is attached once');
select is((select count(*) from public.worker_requests where worker_id = '00000000-0000-0000-0000-0000000000b2' and kind = 'document' and status = 'open'), 1::bigint, 'one document request waits');
insert into public.device_tokens (user_id, push_token, platform, updated_at)
select '00000000-0000-0000-0000-0000000000b2', 'phone-' || lpad(g::text, 2, '0'), 'android', now() - make_interval(days => 20 - g) from generate_series(1, 12) g;
select tests.act('00000000-0000-0000-0000-0000000000b2');
select public.register_device_token('phone-new', 'android');
select is(tests.try($$select public.register_device_token('  ', 'android')$$), 'invalid push token', 'an empty token is refused');
select tests.back();
select is((select string_agg(push_token, ',' order by push_token) from public.device_tokens where user_id = '00000000-0000-0000-0000-0000000000b2'),
  'phone-04,phone-05,phone-06,phone-07,phone-08,phone-09,phone-10,phone-11,phone-12,phone-new', 'ten phones stay: the new one and the nine used last');

select * from finish();
rollback;
