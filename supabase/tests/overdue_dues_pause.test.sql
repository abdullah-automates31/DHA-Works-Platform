-- Migration 0142: no new quotes while DHA dues are overdue. OFF by default (nothing changes); when ON only NEW quotes are refused.
begin;
select no_plan();
-- This file posts many jobs for one customer: the daily posting limit (0149) is off here.
insert into public.app_settings (key, value) values ('post_job_daily_limit', '0') on conflict (key) do update set value = excluded.value;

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

-- 0147: one worker sends more than five quotes here
insert into public.app_settings (key, value) values ('worker_max_open_quotes', '0') on conflict (key) do update set value = excluded.value;
-- Helpers: a posted job, a quoted job, an accepted job, a job taken to cash_collected.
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

-- a due of Rs 500 on a finished job, straight into the ledger; p_past = how long ago it had to be paid
create function tests.due(p_worker uuid, p_past interval, p_amount integer default 500) returns uuid language plpgsql as $$
declare v_job uuid; v uuid;
begin
  insert into public.jobs (resident_id, category_id, phase, lane, title, description, status, posted_at)
  values ('00000000-0000-0000-0000-0000000000a1', 1, 6, 'Lane 4', 'Paid job', 'x', 'cash_collected', now() - interval '20 days') returning id into v_job;
  insert into public.worker_dues (worker_id, job_id, amount, accrued_at, due_at) values (p_worker, v_job, p_amount, now() - p_past - interval '5 days', now() - p_past) returning id into v;
  return v;
end $$;
create function tests.pause(p_on boolean, p_grace integer default 2, p_min integer default 0) returns void language plpgsql as $$
begin
  perform tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
  perform public.admin_dues_quote_pause_save(p_on, p_grace, p_min);
  perform tests.back();
end $$;
-- b1 or b2 sends a new quote through the real function; '' = it went through
create function tests.try_quote(p_worker uuid, p_n text) returns text language plpgsql as $$
declare v_job uuid := tests.make_job('Job ' || p_n, p_n); v text := '';
begin
  perform tests.act(p_worker);
  begin perform public.accept_job(v_job, 1000, 0); exception when others then v := sqlerrm; end;
  perform tests.back();
  return v;
end $$;

-- 1. OFF by default: nothing changes for a worker who is far overdue ----------------------------------------------------------------------
select is((select value from public.app_settings where key = 'overdue_dues_pause_quotes'), 'false'::jsonb, 'the switch is OFF by default');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(public.my_quote_pause(), false, 'OFF: the app is told quotes are not paused');
select tests.back();
create temp table old_due as select tests.due('00000000-0000-0000-0000-0000000000b1', '30 days') as id;
create temp table running as select tests.make_job('Running job', '90') as job;
grant select on running, old_due to authenticated;
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '1'), '', 'OFF: a worker 30 days overdue can quote as before');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.accept_job((select job from running), 2000, 0) $$, 'OFF: and quote on a second job');
select tests.back();
select is((select count(*) from public.quotes where worker_id = '00000000-0000-0000-0000-0000000000b1' and status = 'sent'), 2::bigint, '(both quotes were sent)');

-- 2. ON: new quotes are refused, everything already agreed goes on ---------------------------------------------------------------------------
select tests.pause(true);
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '2'), 'new quotes are paused until your overdue DHA dues are paid', 'ON: accept_job is refused with a clear reason');
select is((select status::text from public.jobs where title = 'Job 2'), 'open', 'and the job stays open for others');
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b2', '3'), '', 'a worker without overdue dues can quote');
-- the older path: interest, then submit_quote
create temp table oldpath as select tests.make_job('Old path', '91') as job;
grant select on oldpath to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.express_interest((select job from oldpath));
select throws_ok($$ select public.submit_quote((select job from oldpath), 900) $$, 'new quotes are paused until your overdue DHA dues are paid', 'submit_quote is refused too');
select tests.back();
-- the job quoted before the switch: the customer accepts, the worker finishes it and records the cash
select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$ select public.accept_quote((select q.id from public.resident_quotes q where q.job_id = (select job from running))) $$, 'a quote sent earlier can still be accepted');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.start_job((select job from running)) $$, 'the worker can start the job');
select lives_ok($$ select public.complete_job((select job from running)) $$, 'complete it');
select lives_ok($$ select public.record_cash_worker((select job from running), 2000) $$, 'and record the cash');
select lives_ok($$ select public.my_dues() $$, 'My Dues opens');
select tests.back();

-- 3. The grace, to the minute ----------------------------------------------------------------------------------------------------------------
delete from public.worker_dues where worker_id = '00000000-0000-0000-0000-0000000000b1';
create temp table d as select tests.due('00000000-0000-0000-0000-0000000000b1', '47 hours 59 minutes') as id;
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '4'), '', 'overdue, but inside the 2 days of grace: not paused');
update public.worker_dues set due_at = now() - interval '48 hours 1 minute' where id = (select id from d);
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '5'), 'new quotes are paused until your overdue DHA dues are paid', 'past the grace: paused');
select tests.pause(true, 5);
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '6'), '', 'a longer grace in the settings counts at once');
select tests.pause(true, 0, 500);
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '7'), '', 'Rs 500 overdue with a smallest amount of Rs 500: not paused');
select tests.pause(true, 0, 499);
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '8'), 'new quotes are paused until your overdue DHA dues are paid', 'Rs 499: paused');
select tests.pause(true);

-- 4. Paying or waiving lifts it at once --------------------------------------------------------------------------------------------------------
insert into storage.objects (bucket_id, name) select 'dues-proof', '00000000-0000-0000-0000-0000000000b1/dues/p' || g || '.jpg' from generate_series(1, 3) g;
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.submit_dues_payment(200, 'jazzcash', 'PAUSE001', '00000000-0000-0000-0000-0000000000b1/dues/p1.jpg');
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '9'), 'new quotes are paused until your overdue DHA dues are paid', 'a payment that covers only part of it: still paused');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.submit_dues_payment(300, 'jazzcash', 'PAUSE002', '00000000-0000-0000-0000-0000000000b1/dues/p2.jpg');
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '10'), '', 'sent payments cover it: quoting works again before staff look at them');
create temp table pay as select id, reference from public.dues_payments;
grant select on pay to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_dues_payment_decide((select id from pay where reference = 'PAUSE002'), false, null, 'no such payment');
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '11'), 'new quotes are paused until your overdue DHA dues are paid', 'staff reject one: paused again');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_dues_record_payment('00000000-0000-0000-0000-0000000000b1', 300, 'office_cash');
select public.admin_dues_payment_decide((select id from pay where reference = 'PAUSE001'), true, null, null);
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b1', '12'), '', 'confirmed payments: not paused');
create temp table w as select tests.due('00000000-0000-0000-0000-0000000000b2', '10 days') as id;
grant select on w to authenticated;
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b2', '13'), 'new quotes are paused until your overdue DHA dues are paid', 'a new overdue due pauses again');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_dues_waive((select id from w), 'goodwill');
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b2', '14'), '', 'a waived due does not pause');
select is((select count(*) from public.worker_dues where amount not in (500) and job_id not in (select job from running)), 0::bigint, 'no due was changed and no late fee added');
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), 'active', 'nobody was suspended');

-- 4b. False payments (0143): after two rejected ones a waiting payment no longer lifts the pause; a confirmed one does ----------------------------
insert into storage.objects (bucket_id, name) select 'dues-proof', '00000000-0000-0000-0000-0000000000b2/dues/f' || g || '.jpg' from generate_series(1, 4) g;
create function tests.pay_id(p_ref text) returns uuid language sql stable security definer as $$ select id from public.dues_payments where reference = p_ref $$;
create temp table f as select tests.due('00000000-0000-0000-0000-0000000000b2', '10 days') as id;
select tests.act('00000000-0000-0000-0000-0000000000b2');
select public.submit_dues_payment(500, 'jazzcash', 'FALSE001', '00000000-0000-0000-0000-0000000000b2/dues/f1.jpg');
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b2', '20'), '', 'the first waiting payment lifts the pause');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_dues_payment_decide((select tests.pay_id('FALSE001')), false, null, 'not found');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b2');
select public.submit_dues_payment(500, 'jazzcash', 'FALSE002', '00000000-0000-0000-0000-0000000000b2/dues/f2.jpg');
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b2', '21'), '', 'after one rejection the next one still does');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_dues_payment_decide((select tests.pay_id('FALSE002')), false, null, 'not found');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b2');
select public.submit_dues_payment(500, 'jazzcash', 'FALSE003', '00000000-0000-0000-0000-0000000000b2/dues/f3.jpg');
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b2', '22'), 'new quotes are paused until your overdue DHA dues are paid', 'after two rejections a waiting payment no longer lifts it');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(public.my_quote_pause(), true, 'the app is told so');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_dues_payment_decide((select tests.pay_id('FALSE003')), true, null, null);
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b2', '23'), '', 'a confirmed payment lifts it at once');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(public.my_quote_pause(), false, 'and the app is told so');
select tests.back();
update public.dues_payments set decided_at = now() - interval '20 days' where reference in ('FALSE001', 'FALSE002');
create temp table f2 as select tests.due('00000000-0000-0000-0000-0000000000b2', '10 days') as id;
select tests.act('00000000-0000-0000-0000-0000000000b2');
select public.submit_dues_payment(500, 'jazzcash', 'FALSE004', '00000000-0000-0000-0000-0000000000b2/dues/f4.jpg');
select tests.back();
select is(tests.try_quote('00000000-0000-0000-0000-0000000000b2', '24'), '', 'rejections from before this overdue period do not count');
select ok(not has_function_privilege('anon', 'public.my_quote_pause()', 'execute'), 'anon cannot ask');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$ select public.my_quote_pause() $$, '42501', null, 'a resident cannot ask');
select tests.back();

-- 5. Who may see and change the setting -------------------------------------------------------------------------------------------------------------
select ok(not has_function_privilege('anon', 'public.admin_dues_quote_pause_save(boolean, integer, integer)', 'execute'), 'anon cannot call the setting');
select ok(not has_function_privilege(r, f, 'execute'), r || ' cannot run ' || f)
  from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['private.quotes_paused_for_dues(uuid)', 'private.refuse_quote_while_dues_overdue()']) f;
set local role anon;
select throws_ok($$ select public.admin_dues_quote_pause_save(false, 2, 0) $$, '42501', null, 'anon is refused');
reset role;
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$ select public.admin_dues_quote_pause_save(false, 2, 0) $$, '42501', null, 'a resident is refused');
select is(public.get_setting('overdue_dues_pause_quotes'), null, 'a customer cannot read the switch');
select is((select count(*) from public.app_settings where key like 'overdue_dues%' or key like 'dha_fee%'), 0::bigint, 'nor from the table');
select ok((select count(*) from public.app_settings) > 0, '(other settings stay readable)');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$ select public.admin_dues_quote_pause_save(false, 2, 0) $$, '42501', null, 'a worker is refused');
select is(public.get_setting('overdue_dues_pause_quotes'), 'true'::jsonb, 'a worker can read it');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$ select public.admin_dues_quote_pause_save(false, 2, 0) $$, '42501', null, 'an admin without the emailed code is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select throws_ok($$ select public.admin_dues_quote_pause_save(null, 2, 0) $$, 'say on or off', 'on or off is required');
select throws_ok($$ select public.admin_dues_quote_pause_save(true, 31, 0) $$, 'the grace must be between 0 and 30 days', 'the grace has limits');
select throws_ok($$ select public.admin_dues_quote_pause_save(true, 2, -1) $$, 'the smallest amount must be between 0 and 100000', 'so has the amount');
select tests.back();
create temp table au as select count(*) as n from public.audit_log where action = 'dues_quote_pause_saved';
select tests.pause(true);
select is((select count(*) from public.audit_log where action = 'dues_quote_pause_saved'), (select n from au), 'saving the same values writes nothing');
select tests.pause(false);
select is((select new_data ->> 'overdue_dues_pause_quotes' from public.audit_log where action = 'dues_quote_pause_saved' order by id desc limit 1), 'false', 'a change is in the audit log');

select * from finish();
rollback;
