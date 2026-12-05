-- Migration 0102: admin_job_money (every quote on a job, the DHA fee and the due) and admin_worker_live_jobs (what suspending a worker flags).
-- Wrong callers first, then the content on a small known data set, then proof that the DHA fee is still unreadable for customers.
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
create function tests.refused(p_sql text) returns boolean language plpgsql as $$
begin
  execute p_sql;
  return false;
exception when others then
  return sqlstate = '42501';
end $$;
grant execute on function tests.act(uuid, uuid), tests.back(), tests.refused(text) to authenticated;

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
update public.app_settings set value = '20'::jsonb where key = 'dha_fee_percent';
update public.app_settings set value = '50'::jsonb where key = 'dha_fee_min';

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
create function tests.quote_as(p_job uuid, p_worker uuid, p_labour integer, p_materials integer) returns void language plpgsql as $$
begin
  perform tests.act(p_worker);
  perform public.accept_job(p_job, p_labour, p_materials);
  perform tests.back();
end $$;
create function tests.resident_accepts(p_job uuid) returns void language plpgsql as $$
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  perform public.accept_quote((select id from public.quotes where job_id = p_job and status = 'sent'));
  perform tests.back();
end $$;
create function tests.to_cash(p_job uuid, p_worker uuid, p_amount integer, p_bill text default null) returns void language plpgsql as $$
begin
  perform tests.act(p_worker);
  perform public.start_job(p_job);
  if p_bill is not null then
    insert into storage.objects (bucket_id, name, owner) values ('job-media', p_bill, p_worker);
  end if;
  perform public.complete_job(p_job, p_bill);
  perform public.record_cash_worker(p_job, p_amount);
  perform tests.back();
end $$;

-- Job 1: b1 quotes Rs 600 and is turned down; b2 quotes Rs 1,000 + 300 materials and is accepted; cash recorded (a Rs 200 due).
create temp table t as select tests.make_job('Money job', '1') as j1;
grant select on t to authenticated;
select tests.quote_as((select j1 from t), '00000000-0000-0000-0000-0000000000b1', 600, 0);
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.reject_quote((select id from public.quotes where job_id = (select j1 from t) and status = 'sent'), 'too dear');
select tests.back();
select tests.quote_as((select j1 from t), '00000000-0000-0000-0000-0000000000b2', 1000, 300);
select tests.resident_accepts((select j1 from t));
select tests.to_cash((select j1 from t), '00000000-0000-0000-0000-0000000000b2', 1300, '00000000-0000-0000-0000-0000000000b2/bill1.jpg');

-- Job 2: accepted by b1 and scheduled (a live job for the suspend preview). Job 3: b1 starts it (in progress).
alter table t add column j2 uuid, add column j3 uuid;
update t set j2 = tests.make_job('Live scheduled', '2'), j3 = tests.make_job('Live started', '3');
select tests.quote_as((select j2 from t), '00000000-0000-0000-0000-0000000000b1', 500, 0);
select tests.resident_accepts((select j2 from t));
select tests.quote_as((select j3 from t), '00000000-0000-0000-0000-0000000000b1', 700, 0);
select tests.resident_accepts((select j3 from t));
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.start_job((select j3 from t));
select tests.back();

-- 1. Wrong callers: every caller except a code-verified admin is refused ---------------------------------------------------
create temp table calls (sql text);
insert into calls values
  ('select public.admin_job_money(gen_random_uuid())'),
  ('select public.admin_worker_live_jobs(gen_random_uuid())'),
  ('select public.admin_job_money(null::uuid)'),
  ('select public.admin_worker_live_jobs(null::uuid)');
grant select on calls to authenticated;
select is((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('admin_job_money', 'admin_worker_live_jobs')
              and has_function_privilege('anon', p.oid, 'execute')), 0::bigint, 'anon can run neither function');
select is((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('admin_job_money', 'admin_worker_live_jobs')
              and has_function_privilege('authenticated', p.oid, 'execute')), 2::bigint, 'signed-in callers reach both (and are then checked inside)');

select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select is((select count(*) from calls where not tests.refused(sql)), 0::bigint, 'a password-only admin session is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select count(*) from calls where not tests.refused(sql)), 0::bigint, 'a resident is refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select count(*) from calls where not tests.refused(sql)), 0::bigint, 'a worker is refused');
select tests.back();

-- 2. The DHA fee is still unreadable for customers and workers ---------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select dha_fee from public.quotes$$, '42501', null, 'a resident cannot read quotes.dha_fee');
select throws_ok($$select * from public.worker_dues$$, '42501', null, 'a resident cannot read the dues table');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b2');
select throws_ok($$select dha_fee from public.quotes$$, '42501', null, 'a worker cannot read quotes.dha_fee directly either');
select tests.back();

-- 3. admin_job_money: every quote, the fee snapshot and the due --------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
create temp table m as select public.admin_job_money((select j1 from t)) as r;
select tests.back();
select is((select jsonb_array_length(r -> 'quotes') from m), 2, 'both quotes on the job are listed (the rejected one too)');
select is((select r -> 'quotes' -> 0 ->> 'accepted' from m), 'true', 'the accepted quote comes first');
select is((select r -> 'quotes' -> 0 ->> 'worker_name' from m), 'Bilal Two', 'with the worker''s name');
select is((select r -> 'quotes' -> 0 ->> 'labour' from m), '1000', 'labour of the accepted quote');
select is((select r -> 'quotes' -> 0 ->> 'materials' from m), '300', 'materials of the accepted quote');
select is((select r -> 'quotes' -> 0 ->> 'total' from m), '1300', 'total of the accepted quote');
select is((select r -> 'quotes' -> 0 ->> 'dha_fee' from m), '200', 'the DHA fee is 20% of the LABOUR (Rs 200), not of the total');
select is((select r -> 'quotes' -> 1 ->> 'status' from m), 'rejected', 'the other quote shows it was rejected');
select is((select r -> 'quotes' -> 1 ->> 'reject_reason' from m), 'too dear', 'and why');
select is((select r -> 'quotes' -> 1 ->> 'dha_fee' from m), '120', 'a quote that was not taken still shows the fee it carried (20% of Rs 600)');
select is((select r -> 'due' ->> 'amount' from m), '200', 'the due is Rs 200 once the cash is recorded');
select is((select r -> 'due' ->> 'remaining' from m), '200', 'nothing paid yet');
select is((select r -> 'due' ->> 'status' from m), 'due', 'status: due');

-- paid, overdue and waived
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_dues_record_payment('00000000-0000-0000-0000-0000000000b2', 200, 'office_cash', null, 'paid at the office');
select is((public.admin_job_money((select j1 from t)) -> 'due' ->> 'status'), 'paid', 'after the worker pays the Rs 200 the due is paid');
select is((public.admin_job_money((select j1 from t)) -> 'due' ->> 'paid'), '200', 'with Rs 200 paid');
select tests.back();
update public.worker_dues set due_at = now() - interval '2 days', waived_at = null where job_id = (select j1 from t);
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((public.admin_job_money((select j1 from t)) -> 'due' ->> 'status'), 'paid', 'a paid due stays paid when its date has passed');
select tests.back();
-- an unpaid, late due: remove the payment so only the date decides
delete from public.dues_payments where worker_id = '00000000-0000-0000-0000-0000000000b2';
create temp table due1 as select id from public.worker_dues where job_id = (select j1 from t);
grant select on due1 to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((public.admin_job_money((select j1 from t)) -> 'due' ->> 'status'), 'overdue', 'an unpaid due past its date is overdue');
select public.admin_dues_waive((select id from due1), 'worker had a problem with the customer');
select is((public.admin_job_money((select j1 from t)) -> 'due' ->> 'status'), 'waived', 'a waived due shows as waived');
select is((public.admin_job_money((select j1 from t)) -> 'due' ->> 'waive_reason'), 'worker had a problem with the customer', 'with the reason');
-- a job with no cash yet has quotes and no due
select is((public.admin_job_money((select j2 from t)) -> 'due'), 'null'::jsonb, 'a job without recorded cash has no due');
select is((public.admin_job_money((select j2 from t)) -> 'quotes' -> 0 ->> 'dha_fee'), '100', 'but its accepted quote shows the fee it will owe (20% of Rs 500)');
select throws_ok($$select public.admin_job_money(gen_random_uuid())$$, 'P0001', 'no such job', 'an unknown job is refused');
select tests.back();

-- 4. admin_worker_live_jobs: the jobs a suspension flags --------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select jsonb_array_length(public.admin_worker_live_jobs('00000000-0000-0000-0000-0000000000b1'))), 2, 'b1 has two live jobs (scheduled and in progress)');
select is((select string_agg(x ->> 'status', ',' order by x ->> 'status') from jsonb_array_elements(public.admin_worker_live_jobs('00000000-0000-0000-0000-0000000000b1')) x), 'in_progress,scheduled', 'one scheduled and one in progress');
select is((select count(*) from jsonb_array_elements(public.admin_worker_live_jobs('00000000-0000-0000-0000-0000000000b1')) x where x ->> 'resident_name' = 'Rida Resident'), 2::bigint, 'each shows the resident');
select is((select jsonb_array_length(public.admin_worker_live_jobs('00000000-0000-0000-0000-0000000000b2'))), 0, 'b2 has none (their only job is finished)');
select throws_ok($$select public.admin_worker_live_jobs('00000000-0000-0000-0000-0000000000a1')$$, 'P0001', 'no such user', 'a resident id is not a worker');
select throws_ok($$select public.admin_worker_live_jobs(gen_random_uuid())$$, 'P0001', 'no such user', 'an unknown id is refused');
select tests.back();

-- the preview matches what the suspension really flags
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', true, 'test suspension', null);
select tests.back();
select is((select count(*) from public.jobs where under_review_reason = 'worker_suspended'
             and id in ((select j2 from t), (select j3 from t))), 2::bigint, 'suspending flags exactly those two jobs');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select count(*) from jsonb_array_elements(public.admin_worker_live_jobs('00000000-0000-0000-0000-0000000000b1')) x where (x ->> 'already_flagged')::boolean), 2::bigint, 'afterwards the list says they are already flagged');
select tests.back();

select * from finish();
rollback;
