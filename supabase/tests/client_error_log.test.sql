-- Migration 0126: app errors are recorded in our own database. Who may write, the quotas, the limits on each text, and that only a
-- verified admin reads them. Runs as the app roles.
begin;
select plan(20);

create schema tests;
grant usage on schema tests to authenticated, anon;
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
grant execute on function tests.act(uuid, uuid), tests.back() to authenticated, anon;

-- a1 resident; b1 and b2 workers; c1 admin with a code-verified session; c2 admin with a password-only session.
insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'err-res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'err-w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'err-w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'err-admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'err-admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'err-res@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'err-w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'err-w2@test.dev', '03005556666', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'err-admin1@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'err-admin2@test.dev', '03009990002', 'approved');
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

-- 1. Writing
set local role anon;
select throws_ok($$select public.log_client_error('worker', 'js', 'boom')$$, '42501', null, 'a signed-out caller cannot log an error');
reset role;

select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(public.log_client_error('worker', 'render', 'Cannot read property x of undefined', 'at Foo', '/job/123/status', '0.1.0', 'android', 'production'),
  true, 'a signed-in worker logs an error');
select is(public.log_client_error('worker', 'render', 'Cannot read property x of undefined'), false,
  'the same message again within 10 minutes is skipped');
select is(public.log_client_error('worker', 'js', 'Another error'), true, 'a different message is stored');
select throws_ok($$select public.log_client_error('worker', 'nonsense', 'x')$$, 'P0001', 'unknown error kind', 'an unknown kind is refused');
select throws_ok($$select public.log_client_error('admin', 'js', 'x')$$, 'P0001', 'unknown error kind', 'an unknown app is refused');
select is(public.log_client_error('worker', 'js', repeat('m', 900), repeat('s', 9000), repeat('r', 500), repeat('v', 99), repeat('p', 99), repeat('x', 99)),
  true, 'over-long texts are accepted and cut');
select is(public.log_client_error('worker', 'js', '   '), true, 'an empty message is stored as Unknown error');
select throws_ok($$select count(*) from public.client_errors$$, '42501', null, 'a worker cannot read the error table');
select throws_ok($$insert into public.client_errors (app, kind, message) values ('worker', 'js', 'forged')$$, '42501', null,
  'nor write it directly');
select throws_ok($$select public.admin_client_errors()$$, '42501', 'not available', 'nor read it through the staff function');
select tests.back();

select is((select max(length(message)) from public.client_errors where user_id = '00000000-0000-0000-0000-0000000000b1'), 500, 'messages are cut to 500 characters');
select is((select max(length(stack)) from public.client_errors where user_id = '00000000-0000-0000-0000-0000000000b1'), 4000, 'stacks are cut to 4000 characters');
select is((select count(*) from public.client_errors where message = 'Unknown error'), 1::bigint, 'the blank message became Unknown error');

-- 2. Quota: at most 30 rows per user per hour, then skipped quietly
insert into public.client_errors (user_id, app, kind, message)
select '00000000-0000-0000-0000-0000000000b2', 'worker', 'js', 'loop ' || g from generate_series(1, 30) g;
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(public.log_client_error('worker', 'js', 'one more'), false, 'after 30 in an hour the next is skipped, not an error');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is(public.log_client_error('customer', 'fatal', 'resident app error'), true, 'the quota is per user: a resident still logs (customer app)');
select tests.back();

-- 3. Reading: only a code-verified admin
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_client_errors()$$, '42501', 'not available', 'an admin without the emailed code cannot read errors');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((public.admin_client_errors(7, 'worker', 100, 0) ->> 'total')::integer, 34, 'a verified admin sees the worker errors (4 + 30)');
select is((public.admin_client_errors(7, 'customer') -> 'rows' -> 0 ->> 'user_role'), 'resident', 'with the person''s role');
select ok((public.admin_client_errors(7, 'worker', 1, 0) -> 'rows' -> 0) ? 'user_code' and not ((public.admin_client_errors(7, 'worker', 1, 0) -> 'rows' -> 0) ? 'phone'),
  'and their code, never a phone number');
select tests.back();

select * from finish();
rollback;
