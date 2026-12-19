-- Migration 0128: admin_signin_code_watch() reports failed sign-in codes for the dashboard.
-- Seeded audit rows (the names admin_issue_challenge and admin_verify_code write): for staff two: 3 wrong and 1 locked in the last hour,
-- 1 wrong 3 hours ago, 1 wrong 30 hours ago (outside 24 h), 2 codes issued in the last hour; for staff one: 1 wrong 2 hours ago.
-- Other admin audit rows (signed in, step up) and a resident's row must never be counted.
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

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '03009990002', 'approved');
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

-- seeded as the table owner; the log is append-only, inserts are allowed
insert into public.audit_log (actor_id, action, table_name, record_id, created_at) values
  ('00000000-0000-0000-0000-0000000000c2', 'admin_code_wrong',  'admin_factor_challenges', 'x1', now() - interval '10 minutes'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin_code_wrong',  'admin_factor_challenges', 'x2', now() - interval '9 minutes'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin_code_wrong',  'admin_factor_challenges', 'x3', now() - interval '8 minutes'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin_code_locked', 'admin_factor_challenges', 'x3', now() - interval '7 minutes'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin_code_wrong',  'admin_factor_challenges', 'x4', now() - interval '3 hours'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin_code_wrong',  'admin_factor_challenges', 'x5', now() - interval '30 hours'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin_code_issued', 'admin_factor_challenges', 'x6', now() - interval '20 minutes'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin_code_issued', 'admin_factor_challenges', 'x7', now() - interval '15 minutes'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin_code_wrong',  'admin_factor_challenges', 'x8', now() - interval '2 hours'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin_signed_in',   'admin_verified_sessions', 'x9', now() - interval '5 minutes'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin_step_up',     'admin_verified_sessions', 'xa', now() - interval '5 minutes'),
  ('00000000-0000-0000-0000-0000000000a1', 'job_posted',        'jobs', 'xb', now() - interval '5 minutes');

-- 1. Wrong callers are refused; no anonymous access
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_signin_code_watch()$$, '42501', 'not available', 'a password-only admin (no verified code yet) is refused');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.admin_signin_code_watch()$$, '42501', 'not available', 'a resident is refused');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_signin_code_watch()$$, '42501', 'not available', 'a worker is refused');
select tests.back();
select is(has_function_privilege('anon', 'public.admin_signin_code_watch()', 'execute'), false, 'anon cannot run it');
select is(has_function_privilege('authenticated', 'public.admin_signin_code_watch()', 'execute'), true, 'authenticated can call it (the function itself checks is_admin)');

-- 2. The counts
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select (public.admin_signin_code_watch() ->> 'wrong_1h')::int), 3, 'last hour: 3 wrong codes (the ones 2 and 3 hours ago are outside)');
select is((select (public.admin_signin_code_watch() ->> 'locked_1h')::int), 1, 'last hour: 1 lock');
select is((select (public.admin_signin_code_watch() ->> 'issued_1h')::int), 2, 'last hour: 2 codes issued');
select is((select (public.admin_signin_code_watch() ->> 'wrong_24h')::int), 5, '24 hours: 5 wrong codes (the one 30 hours ago is outside)');
select is((select (public.admin_signin_code_watch() ->> 'locked_24h')::int), 1, '24 hours: 1 lock');
select is((select (public.admin_signin_code_watch() ->> 'issued_24h')::int), 2, '24 hours: 2 codes issued');
select is((select (public.admin_signin_code_watch() ->> 'accounts_hit_24h')::int), 2, 'two staff accounts were hit in 24 hours');

-- 3. The recent list: newest first, only wrong or locked, names, nothing sensitive
select is((select jsonb_array_length(public.admin_signin_code_watch() -> 'recent')), 6, 'recent: 6 events inside 24 h (5 of staff two, 1 of staff one; the 30 h one is outside)');
select is((select public.admin_signin_code_watch() -> 'recent' -> 0 ->> 'kind'), 'admin_code_locked', 'recent: the newest event is the lock');
select is((select public.admin_signin_code_watch() -> 'recent' -> 0 ->> 'who'), 'Staff Two', 'recent: shows the staff name');
select is((select count(*)::int from jsonb_array_elements(public.admin_signin_code_watch() -> 'recent') r where r ->> 'kind' not in ('admin_code_wrong', 'admin_code_locked')), 0, 'recent: only wrong or locked events');
select is((select count(*)::int from jsonb_array_elements(public.admin_signin_code_watch() -> 'recent') e, jsonb_object_keys(e) k where k not in ('at', 'kind', 'who')), 0, 'recent: only when, what and who (no id, email, phone, ip, session, guess)');
select is((select count(*)::int from jsonb_object_keys(public.admin_signin_code_watch()) k where k not in ('wrong_1h','locked_1h','issued_1h','wrong_24h','locked_24h','issued_24h','accounts_hit_24h','recent')), 0, 'only the documented keys are returned');
select is((select public.admin_signin_code_watch()::text ~* '(@|03[0-9]{9}|record_id|x[0-9])'), false, 'no email, phone or record id appears anywhere in the reply');

-- 4. The list is capped at ten, newest first
select tests.back();
insert into public.audit_log (actor_id, action, table_name, record_id, created_at)
  select '00000000-0000-0000-0000-0000000000c2', 'admin_code_wrong', 'admin_factor_challenges', 'm' || g, now() - (g || ' seconds')::interval from generate_series(1, 14) g;
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select jsonb_array_length(public.admin_signin_code_watch() -> 'recent')), 10, 'recent: never more than ten');
select is((select (public.admin_signin_code_watch() ->> 'wrong_1h')::int), 17, 'the counts keep counting past the ten shown');
select ok((select (public.admin_signin_code_watch() -> 'recent' -> 0 ->> 'at')::timestamptz >= (public.admin_signin_code_watch() -> 'recent' -> 9 ->> 'at')::timestamptz), 'recent: newest first');

-- 5. It reads only: no audit row, no change
select is((select count(*)::int from public.audit_log where action ilike '%watch%'), 0, 'reading it writes nothing to the audit log');
select tests.back();

select * from finish();
rollback;
