-- Migration 0115: staff send an approved worker back to Visit HQ (refused while the worker has live work), and an HQ
-- visit time is sent to the worker as a notice (time only, never the staff note), even with job updates switched off.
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
-- 0123: profiles rows are their owner's only, so a check made while acting as staff reads through this test-only helper
create function tests.prof() returns setof public.profiles language sql stable security definer set search_path = '' as 'select * from public.profiles';
grant execute on function tests.prof() to authenticated;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-00000000e0a1', 'authenticated', 'authenticated', 'ra-admin@test.dev'),
  ('00000000-0000-0000-0000-00000000e0c1', 'authenticated', 'authenticated', 'ra-res@test.dev'),
  ('00000000-0000-0000-0000-00000000e0b1', 'authenticated', 'authenticated', 'ra-free@test.dev'),
  ('00000000-0000-0000-0000-00000000e0b2', 'authenticated', 'authenticated', 'ra-busy@test.dev'),
  ('00000000-0000-0000-0000-00000000e0b3', 'authenticated', 'authenticated', 'ra-quoting@test.dev'),
  ('00000000-0000-0000-0000-00000000e0b4', 'authenticated', 'authenticated', 'ra-pending@test.dev');
insert into public.profiles (id, role, full_name, email, phone, cnic, verification_status) values
  ('00000000-0000-0000-0000-00000000e0a1', 'admin', 'Staff RA', 'ra-admin@test.dev', '03009990801', null, 'approved'),
  ('00000000-0000-0000-0000-00000000e0c1', 'resident', 'Resident RA', 'ra-res@test.dev', '03001110801', '42101-9990801-1', 'approved'),
  ('00000000-0000-0000-0000-00000000e0b1', 'worker', 'Free Worker', 'ra-free@test.dev', '03213330801', '42101-9990802-3', 'approved'),
  ('00000000-0000-0000-0000-00000000e0b2', 'worker', 'Busy Worker', 'ra-busy@test.dev', '03213330802', '42101-9990803-5', 'approved'),
  ('00000000-0000-0000-0000-00000000e0b3', 'worker', 'Quoting Worker', 'ra-quoting@test.dev', '03213330803', '42101-9990804-7', 'approved'),
  ('00000000-0000-0000-0000-00000000e0b4', 'worker', 'Pending Worker', 'ra-pending@test.dev', '03213330804', '42101-9990805-9', 'pending');
insert into public.worker_details (profile_id, notify_job_updates) values
  ('00000000-0000-0000-0000-00000000e0b1', false), ('00000000-0000-0000-0000-00000000e0b2', true),
  ('00000000-0000-0000-0000-00000000e0b3', true), ('00000000-0000-0000-0000-00000000e0b4', true);
insert into public.addresses (id, resident_id, phase, lane, plot_no, is_default)
values ('00000000-0000-0000-0000-00000000e0d1', '00000000-0000-0000-0000-00000000e0c1', 6, 'Lane 7', '118-C', true);
insert into public.jobs (id, resident_id, category_id, address_id, phase, lane, title, description, urgency, status, posted_at) values
  ('00000000-0000-0000-0000-00000000e001', '00000000-0000-0000-0000-00000000e0c1', 1, '00000000-0000-0000-0000-00000000e0d1', 6, 'Lane 7', 'RA scheduled', 'x', 'asap', 'scheduled', now() - interval '1 hour'),
  ('00000000-0000-0000-0000-00000000e002', '00000000-0000-0000-0000-00000000e0c1', 1, '00000000-0000-0000-0000-00000000e0d1', 6, 'Lane 7', 'RA quoted', 'x', 'asap', 'quoted', now() - interval '1 hour');
insert into public.quotes (job_id, worker_id, labour, visit_start, visit_end, status) values
  ('00000000-0000-0000-0000-00000000e001', '00000000-0000-0000-0000-00000000e0b2', 1000, now() + interval '1 day', now() + interval '1 day 1 hour', 'accepted'),
  ('00000000-0000-0000-0000-00000000e002', '00000000-0000-0000-0000-00000000e0b3', 1000, now() + interval '1 day', now() + interval '1 day 1 hour', 'sent');

insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-0000000e0a11', '00000000-0000-0000-0000-00000000e0a1'),
  ('00000000-0000-0000-0000-0000000e0a12', '00000000-0000-0000-0000-00000000e0a1');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-0000000e0a11', '00000000-0000-0000-0000-00000000e0a1');

-- 1. The wrong people -----------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-00000000e0a1', '00000000-0000-0000-0000-0000000e0a12');   -- password only
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0b1', 'CNIC looks altered')$$, '42501', 'not available', 'password-only admin: refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-00000000e0b1');
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0b2', 'CNIC looks altered')$$, '42501', 'not available', 'a worker: refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-00000000e0c1');
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0b1', 'CNIC looks altered')$$, '42501', 'not available', 'a resident: refused');
select tests.back();
select is(has_function_privilege('anon', 'public.admin_reopen_approved(uuid, text)', 'execute'), false, 'anon cannot reopen');

-- 2. Refusals for a verified admin ----------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-00000000e0a1', '00000000-0000-0000-0000-0000000e0a11');
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0b1', ' ')$$, 'P0001', 'write a reason the worker will see', 'a reason is required');
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0b4', 'CNIC looks altered')$$, 'P0001', 'only an approved worker can be sent back to verification', 'a pending worker is not reopened here');
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0c1', 'CNIC looks altered')$$, 'P0001', 'no such application', 'a resident is not reopened here');
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0b2', 'CNIC looks altered')$$, 'P0001', 'this worker has 1 live job(s); finish, replace or cancel them first', 'a worker with a scheduled job is refused');
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0b3', 'CNIC looks altered')$$, 'P0001', 'this worker has 1 quote(s) waiting for a customer; wait for them or replace the worker first', 'a worker with a waiting quote is refused');
select is((select verification_status::text from tests.prof() where id = '00000000-0000-0000-0000-00000000e0b2'), 'approved', 'the busy worker stays approved');

-- 3. The free worker goes to Visit HQ ---------------------------------------------------------------------------------
select lives_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0b1', '  Please bring your original CNIC to HQ.  ')$$, 'an approved worker with no live work is sent back');
select is((select verification_status::text from tests.prof() where id = '00000000-0000-0000-0000-00000000e0b1'), 'visit_hq', 'now in Visit HQ');
select is((select verification_reason from tests.prof() where id = '00000000-0000-0000-0000-00000000e0b1'), 'Please bring your original CNIC to HQ.', 'with the trimmed reason');
select is(public.admin_verification_detail('00000000-0000-0000-0000-00000000e0b1') -> 'history' -> 0 ->> 'decision', 'visit_hq', 'kept in the history as a Send to HQ decision');
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-00000000e0b1', 'again')$$, 'P0001', 'only an approved worker can be sent back to verification', 'a second reopen is refused');

-- 4. The HQ visit time reaches the worker, without the staff note -------------------------------------------------------
select lives_ok($$select public.admin_hq_visit_schedule('00000000-0000-0000-0000-00000000e0b1', now() + interval '1 day', 'internal: check the photo')$$, 'a visit is scheduled');
select lives_ok($$select public.admin_hq_visit_schedule('00000000-0000-0000-0000-00000000e0b1', now() + interval '2 days', null)$$, 'and moved');
select tests.back();

select is((select count(*)::int from public.audit_log where action = 'verification_reopened_approved' and record_id = '00000000-0000-0000-0000-00000000e0b1'), 1, 'the reopen is audited');
select is((select payload ->> 'decision' from public.notifications where user_id = '00000000-0000-0000-0000-00000000e0b1' and type = 'verification_decided'), 'visit_hq', 'the worker is told to visit HQ');
select is((select count(*)::int from public.notifications where user_id = '00000000-0000-0000-0000-00000000e0b1' and type = 'hq_visit_scheduled'), 2,
          'the worker gets a notice for the visit and for the move, even with job updates switched off');
select is((select count(*)::int from public.notifications where user_id = '00000000-0000-0000-0000-00000000e0b1' and type = 'hq_visit_scheduled' and (payload ->> 'moved')::boolean), 1, 'one notice says the visit moved');
select is((select count(*)::int from public.notifications where user_id = '00000000-0000-0000-0000-00000000e0b1' and type = 'hq_visit_scheduled' and payload::text like '%internal%'), 0, 'the staff note never reaches the worker');
select ok((select bool_and(payload ? 'start') from public.notifications where user_id = '00000000-0000-0000-0000-00000000e0b1' and type = 'hq_visit_scheduled'), 'each notice carries the visit time');

select * from finish();
rollback;
