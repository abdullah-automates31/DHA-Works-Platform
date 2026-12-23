-- Migration 0146: waiving a partly paid due, the fee when the cash was never recorded, and "Cash this week".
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
create function tests.staff() returns void language sql as $$
  select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
$$;
grant execute on function tests.act(uuid, uuid), tests.back(), tests.staff() to authenticated;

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
update public.app_settings set value = '20' where key = 'dha_fee_percent';
update public.app_settings set value = '50' where key = 'dha_fee_min';

-- a job accepted by the worker; p_done = finished that long ago (null: still scheduled); p_cash = the worker recorded the cash
create function tests.job(p_n text, p_worker uuid, p_labour integer, p_done interval, p_cash boolean) returns uuid language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, 'Dues job ' || p_n, 'Needs fixing today', 'asap'::public.job_urgency, null, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/d' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.act(p_worker);
  perform public.accept_job(v_job, p_labour);
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  perform public.accept_quote((select id from public.resident_quotes where job_id = v_job));
  if p_done is not null then
    perform tests.act(p_worker);
    perform public.start_job(v_job);
    perform public.complete_job(v_job);
    if p_cash then
      perform public.record_cash_worker(v_job, p_labour);
    end if;
    perform tests.back();
    update public.jobs set started_at = now() - p_done - interval '1 hour', completed_at = now() - p_done where id = v_job;
  end if;
  perform tests.back();
  return v_job;
end $$;
create function tests.due(p_job uuid) returns public.worker_dues language sql stable security definer as $$ select * from public.worker_dues where job_id = p_job $$;
create function tests.sum(p_worker uuid) returns text language sql stable security definer as $$
  select format('owed %s paid %s credit %s', s ->> 'owed', s ->> 'paid_total', s ->> 'credit') from (select private.dues_summary(p_worker) as s) x;
$$;
grant execute on function tests.due(uuid), tests.sum(uuid) to authenticated;

-- 1. Waiving a partly paid due ------------------------------------------------------------------------------------------------------------
create temp table t as select
  tests.job('1', '00000000-0000-0000-0000-0000000000b1', 1000, interval '3 hours', true) as j1,
  tests.job('2', '00000000-0000-0000-0000-0000000000b1', 1500, interval '2 hours', true) as j2;
grant select on t to authenticated;
update public.worker_dues set accrued_at = now() - interval '3 hours' where job_id = (select j1 from t);
update public.worker_dues set accrued_at = now() - interval '2 hours' where job_id = (select j2 from t);
select tests.staff();
create temp table pay as select public.admin_dues_record_payment('00000000-0000-0000-0000-0000000000b1', 250, 'office_cash') as id;
grant select on pay to authenticated;
select is(tests.sum('00000000-0000-0000-0000-0000000000b1'), 'owed 250 paid 250 credit 0', 'dues of Rs 200 and Rs 300, Rs 250 paid: Rs 250 is left on the second');
select lives_ok($$select public.admin_dues_waive((tests.due((select j2 from t))).id, 'the worker had an accident')$$, 'staff waive the second due');
select is((tests.due((select j2 from t))).waived_amount, 250, 'only the unpaid Rs 250 is waived');
select is(tests.sum('00000000-0000-0000-0000-0000000000b1'), 'owed 0 paid 250 credit 0', 'nothing is owed, and the Rs 50 already paid do not become credit');
select is((select format('%s %s %s', d ->> 'paid', d ->> 'remaining', d ->> 'status') from jsonb_array_elements(public.admin_dues_worker('00000000-0000-0000-0000-0000000000b1') -> 'dues') d
            where d ->> 'job_id' = (select j2 from t)::text), '50 0 waived', 'staff see Rs 50 paid and the rest waived');
select is((select format('%s %s', f ->> 'waived', f ->> 'waived_count') from (select public.admin_dashboard('today') -> 'fees' as f) x), '250 1', 'the dashboard counts Rs 250 as waived');
select ok((select (f ->> 'generated')::int - (f ->> 'waived')::int = (f ->> 'collected')::int - (f ->> 'credit')::int + (f ->> 'awaiting')::int + (f ->> 'outstanding')::int
             from (select public.admin_dashboard('today') -> 'fees' as f) x), 'and its sum still works out');
select is(public.admin_analytics('overview', '7d') -> 'now' ->> 'x', null, 'the Analytics overview still answers');
select is((select string_agg(r ->> 'waived_amount', ',') from jsonb_array_elements(public.admin_analytics_export('dues', '7d') -> 'rows') r where r ->> 'waived_amount' is not null), '250', 'the CSV of the dues says how much was waived');
select tests.back();
select is((private.analytics_money(now() - interval '1 day', now() + interval '1 minute') ->> 'fees_waived'), '250', 'and Analytics counts the same');
select is((select sum(waived_amount)::int from public.worker_dues), 250, 'the stored part is the source of all of them');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select string_agg(c ->> 'covered', ',' order by (c ->> 'covered')::int desc) from jsonb_array_elements(public.my_payment_detail((select id from pay)) -> 'covers') c), '200,50', 'the worker sees what the payment paid: Rs 200 and Rs 50');
select is(public.my_due_detail((tests.due((select j2 from t))).id) -> 'money' ->> 'earned', '1450', 'of the waived job the worker kept Rs 1,500 less the Rs 50 paid');
select tests.back();
insert into public.worker_dues (worker_id, job_id, amount, due_at)
values ('00000000-0000-0000-0000-0000000000b1', tests.job('3', '00000000-0000-0000-0000-0000000000b1', 900, null, false), 180, now() + interval '5 days');
select is(tests.sum('00000000-0000-0000-0000-0000000000b1'), 'owed 180 paid 250 credit 0', 'the next due is owed in full (before, Rs 50 of it was free)');
select throws_ok($$update public.worker_dues set waived_at = now(), waived_by = '00000000-0000-0000-0000-0000000000c1', waive_reason = 'x' where amount = 180$$, '23514', null, 'a waiver without its amount cannot be stored');
select throws_ok($$update public.worker_dues set waived_amount = 10 where amount = 180$$, '23514', null, 'nor an amount without a waiver');
select tests.staff();
select throws_ok($$select public.admin_dues_waive((tests.due((select j1 from t))).id, 'kind gesture')$$, 'P0001', 'this due is already paid', 'a paid due still cannot be waived');
select tests.back();

-- 2. The fee when the cash was not recorded -------------------------------------------------------------------------------------------------
create temp table m as select
  tests.job('4', '00000000-0000-0000-0000-0000000000b2', 1000, interval '3 days 1 minute', false) as late,
  tests.job('5', '00000000-0000-0000-0000-0000000000b2', 1000, interval '2 days 23 hours', false) as young,
  tests.job('6', '00000000-0000-0000-0000-0000000000b2', 1000, interval '4 days', false) as reported,
  tests.job('7', '00000000-0000-0000-0000-0000000000b2', 1000, interval '4 days', false) as asked,
  tests.job('8', '00000000-0000-0000-0000-0000000000b2', 1000, interval '4 days', true) as paid;
grant select on m to authenticated;
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text)
values ((select reported from m), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b2', 'resident', 'poor_work', 'Not finished');
insert into public.cancellation_requests (job_id, requester_id, requester_role, reason_code)
values ((select asked from m), '00000000-0000-0000-0000-0000000000a1', 'resident', 'other');
delete from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b2';
create temp table ev as select count(*) as n from public.job_events;
update public.app_settings set value = '0' where key = 'cash_missing_fee_days';
insert into public.app_settings (key, value) values ('cash_missing_fee_days', '0') on conflict (key) do update set value = excluded.value;
select is(private.charge_missing_cash(), 0, '0 days switches the rule off');
update public.app_settings set value = '3' where key = 'cash_missing_fee_days';
select is(private.charge_missing_cash(), 1, 'after 3 days without recorded cash the fee of one job is charged');
select is((tests.due((select late from m))).amount, 200, 'the fee of the accepted quote');
select ok((tests.due((select late from m))).due_at between now() + interval '4 days 23 hours' and now() + interval '5 days 1 hour', 'to be paid within the normal 5 days');
select is((tests.due((select young from m))).id, null, 'not before the 3 days are over');
select is((tests.due((select reported from m))).id, null, 'not while a report waits for staff');
select is((tests.due((select asked from m))).id, null, 'nor while a cancellation request waits');
select is((select string_agg(n.type || ' ' || (n.payload ->> 'message'), ';') from public.notifications n where n.user_id = '00000000-0000-0000-0000-0000000000b2'),
  format('dues_warning You completed job %s but did not record the cash. The DHA fee of Rs 200 is now in My Dues. Please record the cash on the job screen.', (select code from public.jobs where id = (select late from m))),
  'the worker is told once, in plain words');
select is((select count(*) from public.audit_log where action = 'dues_charged_no_cash' and actor_id is null), 1::bigint, 'it is in the audit log');
select is((select count(*) from public.job_events), (select n from ev), 'and not in the events of the job, which the customer can read');
select is(private.charge_missing_cash(), 0, 'a second run charges nothing more');
update public.reports set status = 'resolved', action = 'no_action', resolved_at = now() where job_id = (select reported from m);
select is(private.charge_missing_cash(), 1, 'when the report is resolved, the job''s fee follows');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select count(*) from public.app_settings where key = 'cash_missing_fee_days'), 0::bigint, 'a customer cannot read the setting');
select is(public.get_setting('cash_missing_fee_days'), null::jsonb, 'also not through get_setting');
select is((select count(*) from public.app_settings s where public.is_fee_setting(s.key)), 0::bigint, 'nor any other setting about the fee');
select tests.back();
update public.worker_dues set due_at = due_at - interval '2 days' where job_id = (select late from m);   -- charged two days ago
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select count(*) from public.app_settings where key = 'cash_missing_fee_days'), 1::bigint, 'a worker can');
create temp table before_cash as select (tests.due((select late from m))).due_at as due_at;
select lives_ok($$select public.record_cash_worker((select late from m), 1000)$$, 'the worker can still record the cash later');
select tests.back();
select is((select count(*) from public.worker_dues where job_id = (select late from m)), 1::bigint, 'and is not charged twice');
select is((select format('%s %s', n.payload ->> 'dha_fee', (n.payload ->> 'due_at')::timestamptz = (select due_at from before_cash)) from public.notifications n
            where n.job_id = (select late from m) and n.type = 'cash_collected'), '200 t', 'the notice names the fee and the date it already had');
select is((select status::text from public.jobs where id = (select late from m)), 'cash_collected', 'the job goes on as usual');
select tests.staff();
select lives_ok($$select public.admin_cancel_job((select reported from m), 'The work was never done')$$, 'staff cancel a finished job that was charged');
select is((select format('%s %s %s', d.waived_amount, d.amount, d.waive_reason) from tests.due((select reported from m)) d), '200 200 The job was cancelled by DHA staff', 'its fee is taken away in full');
select tests.back();
select is(has_function_privilege('authenticated', 'private.charge_missing_cash()', 'execute'), false, 'no app role can run the charge');
select is((select schedule from cron.job where jobname = 'dw-missing-cash-fee'), '25 * * * *', 'it runs every hour');
update public.app_settings set value = '0' where key in ('dha_fee_percent', 'dha_fee_min');
create temp table nofee as select tests.job('9', '00000000-0000-0000-0000-0000000000b2', 1000, interval '5 days', false) as id;
select is(private.charge_missing_cash(), 0, 'without a fee there is nothing to charge');

-- 3. Cash this week -------------------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((public.get_my_earnings(now() - interval '1 day') ->> 'cash_total')::int, 800 + 1450, 'the cash less what the fee really cost: Rs 200 on the first job, Rs 50 on the waived one');
select tests.back();
select is((select pg_get_function_arguments('public.get_my_earnings(timestamptz, timestamptz)'::regprocedure) like '%Asia/Karachi%'), true, 'the week starts on Monday in Karachi');
create temp table wk as select date_trunc('week', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi' as monday;
update public.jobs set completed_at = (select monday from wk) + interval '1 second', started_at = (select monday from wk) - interval '1 hour' where id = (select j1 from t);
update public.jobs set completed_at = (select monday from wk) - interval '1 second', started_at = (select monday from wk) - interval '1 hour' where id = (select j2 from t);
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((public.get_my_earnings() ->> 'jobs_count')::int, 1, 'a job of Monday 00:00:01 counts, one of Sunday 23:59:59 does not');
select tests.back();

select * from finish();
rollback;
