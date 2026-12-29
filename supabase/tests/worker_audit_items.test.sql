-- Worker-app audit items (migrations 0098 and 0099, 5 Dec 2026): worker 20-hour reminder, expiry notices, overdue push,
-- closure information on worker_jobs, complaints about the worker and their status notices.
begin;
select no_plan();
-- This file posts many jobs for one customer: the daily posting limit (0149) is off here.
insert into public.app_settings (key, value) values ('post_job_daily_limit', '0') on conflict (key) do update set value = excluded.value;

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
create function tests.fails(p_sql text) returns boolean language plpgsql as $$
begin execute p_sql; return false; exception when others then return true; end $$;
grant execute on function tests.act(uuid), tests.back(), tests.fails(text) to authenticated;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res1@test.dev'),
  ('00000000-0000-0000-0000-0000000000a9', 'authenticated', 'authenticated', 'admin@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b3', 'authenticated', 'authenticated', 'w3@test.dev'),
  ('00000000-0000-0000-0000-0000000000b4', 'authenticated', 'authenticated', 'w4@test.dev'),
  ('00000000-0000-0000-0000-0000000000b5', 'authenticated', 'authenticated', 'w5@test.dev'),
  ('00000000-0000-0000-0000-0000000000b6', 'authenticated', 'authenticated', 'w6@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida One', 'res1@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000a9', 'admin', 'Staff A', 'admin@test.dev', '03009990009', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334441', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'w2@test.dev', '03003334442', 'approved'),
  ('00000000-0000-0000-0000-0000000000b3', 'worker', 'Zain Three', 'w3@test.dev', '03003334443', 'approved'),
  ('00000000-0000-0000-0000-0000000000b4', 'worker', 'Omar Four', 'w4@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b5', 'worker', 'Hamza Five', 'w5@test.dev', '03003334445', 'approved'),
  ('00000000-0000-0000-0000-0000000000b6', 'worker', 'Sami Six', 'w6@test.dev', '03003334446', 'approved');
insert into public.worker_details (profile_id)
  select id from public.profiles where role = 'worker';
insert into public.worker_categories (worker_id, category_id) select id, 1 from public.profiles where role = 'worker';
insert into public.worker_areas (worker_id, phase) select id, 6 from public.profiles where role = 'worker';

create function tests.make_job(p_n text) returns uuid
language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, 'Audit job ' || p_n, 'Needs fixing today',
                                 'asap'::public.job_urgency, null, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;

-- A scheduled job for worker p_worker, with the visit p_hours_ago hours in the past.
create function tests.scheduled_job(p_n text, p_worker uuid, p_hours_ago numeric) returns uuid
language plpgsql as $$
declare
  v_job uuid := tests.make_job(p_n);
begin
  perform tests.act(p_worker);
  perform public.accept_job(v_job, 3000, p_visit_start => now() + interval '9 days');
  perform tests.back();
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  perform public.accept_quote((select id from public.resident_quotes where job_id = v_job));
  perform tests.back();
  update public.jobs set scheduled_start = now() - make_interval(secs => (p_hours_ago * 3600)::int),
                         scheduled_end = now() - make_interval(secs => ((p_hours_ago - 1) * 3600)::int) where id = v_job;
  return v_job;
end $$;

create function tests.n(p_user uuid, p_type text, p_job uuid default null) returns bigint language sql as $$
  select count(*) from public.notifications where user_id = p_user and type = p_type and (p_job is null or job_id = p_job);
$$;

-- =========================================================== 1. The worker side of the 20-hour reminder (item 7)
create temp table t as select tests.make_job('1') as j1;
grant select on t to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b2'); select public.express_interest((select j1 from t)); select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b4'); select public.express_interest((select j1 from t)); select public.submit_quote((select j1 from t), 1500); select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b5'); select public.express_interest((select j1 from t)); select public.withdraw_interest((select j1 from t)); select tests.back();
update public.jobs set posted_at = now() - interval '21 hours' where id = (select j1 from t);

select is(private.send_worker_expiry_reminders(), 2, 'at 21 hours the interested worker and the quoting worker are reminded');
select is(tests.n('00000000-0000-0000-0000-0000000000b2', 'job_expiring'), 1::bigint, 'the interested worker has one reminder');
select is(tests.n('00000000-0000-0000-0000-0000000000b4', 'job_expiring'), 1::bigint, 'the quoting worker has one reminder');
select is(tests.n('00000000-0000-0000-0000-0000000000b3', 'job_expiring'), 0::bigint, 'an unrelated worker has none');
select is(tests.n('00000000-0000-0000-0000-0000000000b5', 'job_expiring'), 0::bigint, 'a worker who withdrew their interest has none');
select is(private.send_worker_expiry_reminders(), 0, 'a second run sends nothing (no duplicates)');
select ok((select payload ->> 'code' from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b2' and type = 'job_expiring') like 'DW-%', 'the reminder names the job code');
select ok((select (payload ->> 'expires_at')::timestamptz from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b2' and type = 'job_expiring') > now(), 'and carries the expiry time');

select tests.act('00000000-0000-0000-0000-0000000000b3'); select public.express_interest((select j1 from t)); select tests.back();
select is(private.send_worker_expiry_reminders(), 1, 'a worker who shows interest after the reminder hour still gets one');

-- the resident reminder is unchanged: one notice, once
select private.sweep_expired_jobs();
select is(tests.n('00000000-0000-0000-0000-0000000000a1', 'job_expiring', (select j1 from t)), 1::bigint, 'the resident still gets exactly one 20-hour reminder');
select private.sweep_expired_jobs();
select is(tests.n('00000000-0000-0000-0000-0000000000a1', 'job_expiring', (select j1 from t)), 1::bigint, 'and not a second one');
select is(tests.n('00000000-0000-0000-0000-0000000000b2', 'job_expiring'), 1::bigint, 'the resident sweep never adds a worker reminder');

-- a job past its expiry or no longer open gets no worker reminder
create temp table t2 as select tests.make_job('2') as j2;
grant select on t2 to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b6'); select public.express_interest((select j2 from t2)); select tests.back();
update public.jobs set posted_at = now() - interval '25 hours' where id = (select j2 from t2);
select is(private.send_worker_expiry_reminders(), 0, 'a job already past its expiry gets no reminder');
update public.jobs set posted_at = now() - interval '21 hours', status = 'cancelled' where id = (select j2 from t2);
select is(private.send_worker_expiry_reminders(), 0, 'a cancelled job gets no reminder');

-- =========================================================== 2. Expiry notices and the expired job (items 2 and 6)
update public.jobs set posted_at = now() - interval '25 hours' where id = (select j1 from t);
select private.sweep_expired_jobs();
select is((select status::text from public.jobs where id = (select j1 from t)), 'expired', 'the job expired');
select is(tests.n('00000000-0000-0000-0000-0000000000b2', 'job_expired', (select j1 from t)), 1::bigint, 'the interested worker is told it expired');
select is(tests.n('00000000-0000-0000-0000-0000000000b4', 'job_expired', (select j1 from t)), 1::bigint, 'the quoting worker is told');
select is(tests.n('00000000-0000-0000-0000-0000000000b3', 'job_expired', (select j1 from t)), 1::bigint, 'the late-interested worker is told');
select is(tests.n('00000000-0000-0000-0000-0000000000b5', 'job_expired', (select j1 from t)), 0::bigint, 'a worker who withdrew is not told');
select is(tests.n('00000000-0000-0000-0000-0000000000b6', 'job_expired', (select j1 from t)), 0::bigint, 'an unrelated worker is not told');
select ok((select payload ->> 'code' from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b2' and type = 'job_expired') like 'DW-%', 'the expiry notice names the job code');
select private.sweep_expired_jobs();
select is(tests.n('00000000-0000-0000-0000-0000000000b2', 'job_expired', (select j1 from t)), 1::bigint, 'a second sweep sends no duplicate');

select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select closure_kind from public.worker_jobs where id = (select j1 from t)), 'expired', 'the expired job is listed for the interested worker with its kind');
select ok((select closed_at from public.worker_jobs where id = (select j1 from t)) is not null, 'with the time it expired');
select ok((select closure_detail from public.worker_jobs where id = (select j1 from t)) between 24 and 26, 'and the hours it was open');
select is((select closure_reason from public.worker_jobs where id = (select j1 from t)), null, 'an expired job has no staff reason');
select ok(tests.fails($$select public.submit_quote((select j1 from t), 1500)$$), 'an expired job accepts no new quotation');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b6');
select is((select count(*) from public.worker_jobs where id = (select j1 from t)), 0::bigint, 'an unrelated worker cannot see the expired job');
select tests.back();

-- =========================================================== 3. Overdue push (item 8) and the job lifecycle rules
create temp table t3 as select
  tests.scheduled_job('3', '00000000-0000-0000-0000-0000000000b1', 3) as overdue_job,
  tests.scheduled_job('4', '00000000-0000-0000-0000-0000000000b2', 1.5) as not_yet,
  tests.scheduled_job('5', '00000000-0000-0000-0000-0000000000b3', 3) as pending_cancel,
  tests.scheduled_job('6', '00000000-0000-0000-0000-0000000000b4', 3) as open_report,
  tests.scheduled_job('7', '00000000-0000-0000-0000-0000000000b5', 100) as stale,
  tests.scheduled_job('8', '00000000-0000-0000-0000-0000000000b6', 3) as suspended_worker;
grant select on t3 to authenticated;

insert into public.cancellation_requests (job_id, requester_id, requester_role, reason_code)
  values ((select pending_cancel from t3), '00000000-0000-0000-0000-0000000000b3', 'worker', 'schedule_conflict');
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, status)
  values ((select open_report from t3), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b4', 'resident', 'no_show', 'new');
update public.profiles set account_status = 'suspended', suspended_at = now(), suspension_reason = 'test' where id = '00000000-0000-0000-0000-0000000000b6';

select is(private.send_overdue_notices(), 1, 'only the plain overdue job is announced');
select is(tests.n('00000000-0000-0000-0000-0000000000b1', 'job_overdue', (select overdue_job from t3)), 1::bigint, 'the assigned worker gets the overdue notice');
select ok((select payload ->> 'code' from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'job_overdue') like 'DW-%', 'it names the job code');
select ok((select (payload ->> 'start')::timestamptz from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'job_overdue') < now(), 'and the agreed visit time');
select is(tests.n('00000000-0000-0000-0000-0000000000b2', 'job_overdue'), 0::bigint, 'a visit 1.5 hours late is not overdue yet');
select is(tests.n('00000000-0000-0000-0000-0000000000b3', 'job_overdue'), 0::bigint, 'a pending cancellation request protects the job');
select is(tests.n('00000000-0000-0000-0000-0000000000b4', 'job_overdue'), 0::bigint, 'an open report protects the job');
select is(tests.n('00000000-0000-0000-0000-0000000000b5', 'job_overdue'), 0::bigint, 'a job more than three days overdue is stale and sends nothing');
select is(tests.n('00000000-0000-0000-0000-0000000000b6', 'job_overdue'), 0::bigint, 'a suspended worker gets nothing');
select is(private.send_overdue_notices(), 0, 'a second sweep sends nothing (once per job)');
select ok((select worker_overdue_notified_at from public.jobs where id = (select overdue_job from t3)) is not null, 'the once-only flag is set');
select ok((select worker_overdue_notified_at from public.jobs where id = (select suspended_worker from t3)) is null, 'a suspended worker''s job stays unflagged, so it is handled after reinstatement');

-- overdue never closes or expires a job; the auto-close setting stays off (0) and keeps protecting the same jobs
select is(private.close_unvisited_jobs(), 0, 'nothing closes automatically while visit_auto_close_days is 0');
select is((select status::text from public.jobs where id = (select overdue_job from t3)), 'scheduled', 'an overdue job is still scheduled');
update public.cancellation_requests set status = 'declined' where job_id = (select pending_cancel from t3);
select is(private.send_overdue_notices(), 1, 'once the cancellation request is decided the overdue notice is sent');
update public.jobs set status = 'in_progress', started_at = now() where id = (select overdue_job from t3);
select is((select count(*) from public.jobs where id = (select overdue_job from t3) and status = 'scheduled'), 0::bigint, 'a started job is no longer scheduled, so it is never reported overdue again');

-- =========================================================== 4. Closure reason on the job (item 3)
create temp table t4 as select tests.scheduled_job('9', '00000000-0000-0000-0000-0000000000b5', -5) as cj;
grant select on t4 to authenticated;
select private.cancel_job((select cj from t4), '00000000-0000-0000-0000-0000000000a9', 'Customer moved away');
select tests.act('00000000-0000-0000-0000-0000000000b5');
select is((select closure_kind from public.worker_jobs where id = (select cj from t4)), 'cancelled', 'the assigned worker can still open a job staff cancelled');
select is((select closure_reason from public.worker_jobs where id = (select cj from t4)), 'Customer moved away', 'and sees the reason staff wrote');
select is((select closed_by_staff from public.worker_jobs where id = (select cj from t4)), true, 'and that staff closed it');
select is((select concat_ws('|', resident_name, resident_phone, plot_no, floor, lane, description, voice_note_path) from public.worker_jobs where id = (select cj from t4)), '', 'and the customer''s name, phone, plot, floor, lane, description and voice note are gone from it');
select ok((select closed_at from public.worker_jobs where id = (select cj from t4)) > now() - interval '1 minute', 'and when');
select ok(tests.fails($$update public.jobs set cancel_reason = 'edited' where id = (select cj from t4)$$), 'a worker cannot change the closure record');
select tests.back();
update public.jobs set cancel_reason = null where id = (select cj from t4);
select tests.act('00000000-0000-0000-0000-0000000000b5');
select is((select closure_reason from public.worker_jobs where id = (select cj from t4)), null, 'a missing reason is simply empty');
select is((select closure_kind from public.worker_jobs where id = (select cj from t4)), 'cancelled', 'and the job still shows as cancelled');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select count(*) from public.worker_jobs where id = (select cj from t4)), 0::bigint, 'another worker never sees the cancelled job or its reason');
select tests.back();

-- a job cancelled before anyone was assigned stays hidden, as before
create temp table t5 as select tests.make_job('10') as oj;
grant select on t5 to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b2'); select public.express_interest((select oj from t5)); select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1'); select public.cancel_job((select oj from t5), 'changed my mind'); select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select count(*) from public.worker_jobs where id = (select oj from t5)), 0::bigint, 'a job cancelled before assignment stays out of the worker list');
select tests.back();

-- a job closed because nobody visited it (visit_auto_close_days) shows its kind and the days
insert into public.app_settings (key, value) values ('visit_auto_close_days', to_jsonb(1)) on conflict (key) do update set value = excluded.value;
create temp table t6 as select tests.scheduled_job('11', '00000000-0000-0000-0000-0000000000b3', 30) as nv;
grant select on t6 to authenticated;
select private.close_unvisited_jobs();
select is((select status::text from public.jobs where id = (select nv from t6)), 'expired', 'a long-unvisited job is closed by the optional setting');
select tests.act('00000000-0000-0000-0000-0000000000b3');
select is((select closure_kind from public.worker_jobs where id = (select nv from t6)), 'closed_no_visit', 'the worker sees it as closed because nobody visited');
select is((select closure_detail from public.worker_jobs where id = (select nv from t6)), 1, 'with the number of days that was set');
select tests.back();
insert into public.app_settings (key, value) values ('visit_auto_close_days', to_jsonb(0)) on conflict (key) do update set value = excluded.value;

-- =========================================================== 5. Complaints about the worker (items 4 and 5)
create temp table t7 as select tests.scheduled_job('12', '00000000-0000-0000-0000-0000000000b4', 1) as rj;
grant select on t7 to authenticated;
delete from public.reports where job_id = (select rj from t7);
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text, status)
  values ((select rj from t7), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b4', 'resident', 'rude_damage', 'SECRET customer text', 'new');

select tests.act('00000000-0000-0000-0000-0000000000b4');
select is((public.my_reports_about_me() ->> 'total')::int, 0, 'a complaint staff have not opened yet is not shown to the worker');
select tests.back();
select is(tests.n('00000000-0000-0000-0000-0000000000b4', 'report_about_review'), 0::bigint, 'and nothing is sent yet');

update public.reports set status = 'in_review' where job_id = (select rj from t7);
select is(tests.n('00000000-0000-0000-0000-0000000000b4', 'report_about_review'), 1::bigint, 'when staff start the review the worker is told once');
update public.reports set status = 'in_review', updated_at = now() where job_id = (select rj from t7);
select is(tests.n('00000000-0000-0000-0000-0000000000b4', 'report_about_review'), 1::bigint, 'a repeat of the same step adds nothing');

select tests.act('00000000-0000-0000-0000-0000000000b4');
select is((public.my_reports_about_me() ->> 'total')::int, 1, 'the complaint under review is listed');
select is(public.my_reports_about_me() -> 'rows' -> 0 ->> 'status', 'under_review', 'with its investigation status');
select is(public.my_reports_about_me() -> 'rows' -> 0 ->> 'kind', 'rude_damage', 'its category');
select ok((public.my_reports_about_me() -> 'rows' -> 0 ->> 'job_code') like 'DW-%', 'and the related job');
select is(((public.my_reports_about_me() -> 'rows') -> 0) ? 'reporter_id', false, 'the reporter is never exposed');
select is(((public.my_reports_about_me() -> 'rows') -> 0) ? 'details', false, 'nor what the reporter wrote');
select ok(position('SECRET' in public.my_reports_about_me()::text) = 0, 'the customer text appears nowhere in the answer');
select tests.back();

update public.reports set status = 'resolved', action = 'warning', action_reason = 'Please arrive on time', resolved_at = now() where job_id = (select rj from t7);
select tests.act('00000000-0000-0000-0000-0000000000b4');
select is(public.my_reports_about_me() -> 'rows' -> 0 ->> 'status', 'resolved', 'a resolved complaint shows resolved');
select is(public.my_reports_about_me() -> 'rows' -> 0 ->> 'outcome', 'warning', 'with the outcome');
select is(public.my_reports_about_me() -> 'rows' -> 0 ->> 'staff_message', 'Please arrive on time', 'and what staff wrote for the worker');
select tests.back();
select is(tests.n('00000000-0000-0000-0000-0000000000b4', 'report_about_closed'), 0::bigint, 'a warning sends report_warning, not a second "closed" notice');

create temp table t8 as select tests.scheduled_job('13', '00000000-0000-0000-0000-0000000000b4', 1) as rj2;
delete from public.reports where job_id = (select rj2 from t8);
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, status)
  values ((select rj2 from t8), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b4', 'resident', 'poor_work', 'new');
update public.reports set status = 'in_review' where job_id = (select rj2 from t8);
update public.reports set status = 'resolved', action = 'no_action', action_reason = 'staff internal note', resolved_at = now() where job_id = (select rj2 from t8);
select is(tests.n('00000000-0000-0000-0000-0000000000b4', 'report_about_closed'), 1::bigint, 'a complaint closed with no action tells the worker once');
select tests.act('00000000-0000-0000-0000-0000000000b4');
select is((select (r ->> 'staff_message') is null from jsonb_array_elements(public.my_reports_about_me() -> 'rows') r where r ->> 'outcome' = 'no_action'), true, 'the internal note of a no-action decision is never returned');
select is((public.my_reports_about_me() ->> 'total')::int, 2, 'both complaints are listed');
select tests.back();

select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((public.my_reports_about_me() ->> 'total')::int, 0, 'another worker sees none of them');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1');
select ok(tests.fails($$select public.my_reports_about_me()$$), 'a customer cannot call it');
select tests.back();
select is(has_function_privilege('anon', 'public.my_reports_about_me(integer, integer)', 'execute'), false, 'anonymous callers cannot');

-- a complaint against a customer sends the customer nothing
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, status)
  values ((select rj from t7), '00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000000a1', 'worker', 'no_show', 'new');
update public.reports set status = 'in_review' where against_id = '00000000-0000-0000-0000-0000000000a1';
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and type like 'report\_about\_%'), 0::bigint, 'a complaint about a customer sends no worker-style notice');

select * from finish();
rollback;
