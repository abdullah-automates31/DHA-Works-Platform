-- Migration 0129: one-time sign-in tickets and the Custom Access Token hook (docs/ADMIN-SIGNIN-TICKET-PLAN.md).
-- The hook is called here the way Supabase Auth calls it (an event document in, the claims or an error out). The test runner cannot switch to supabase_auth_admin or service_role on the hosted project, so who may call what is proved with has_function_privilege; the behaviour is proved by calling the functions directly.
-- Matrix: who is checked (admin + password only), what lets them through (a live, unused ticket for THEIR address), what never does
-- (no ticket, expired, already used, another address), who is never touched (workers, residents, refresh, recovery, otp, magic link, bad events),
-- and what is stored (only a hash). Run against the hosted TEST project; nothing here is enabled anywhere else.
begin;
select no_plan();

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'Admin1@Test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '03009990002', 'approved');

create function pg_temp.ev(p_uid text, p_method text) returns jsonb language sql as $$
  select jsonb_build_object('user_id', p_uid, 'authentication_method', p_method,
                            'claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated', 'aal', 'aal1'))
$$;
create function pg_temp.is_refused(j jsonb) returns boolean language sql as $$
  select j ? 'error' and (j -> 'error' ->> 'http_code') = '403'
$$;
create function pg_temp.tickets(p_email text) returns integer language sql as $$
  select count(*)::int from public.admin_signin_tickets where email_hash = encode(extensions.digest(convert_to(lower(btrim(p_email)), 'utf8'), 'sha256'), 'hex')
$$;
create function pg_temp.open_tickets(p_email text) returns integer language sql as $$
  select count(*)::int from public.admin_signin_tickets where used_at is null and expires_at > now()
     and email_hash = encode(extensions.digest(convert_to(lower(btrim(p_email)), 'utf8'), 'sha256'), 'hex')
$$;
create function pg_temp.hook(j jsonb) returns jsonb language sql as $$ select public.custom_access_token_hook(j) $$;
create function pg_temp.issue(p_email text) returns text language sql as $$ select public.admin_signin_ticket_issue(p_email) $$;

-- 1. Privileges: only the Edge Function can issue, only Supabase Auth can run the hook, nobody reads the table
select is(has_function_privilege('anon', 'public.admin_signin_ticket_issue(text)', 'execute'), false, 'anon cannot issue a ticket');
select is(has_function_privilege('authenticated', 'public.admin_signin_ticket_issue(text)', 'execute'), false, 'a signed-in user cannot issue a ticket');
select is(has_function_privilege('service_role', 'public.admin_signin_ticket_issue(text)', 'execute'), true, 'the service role (the Edge Function) can');
select is(has_function_privilege('anon', 'public.custom_access_token_hook(jsonb)', 'execute'), false, 'anon cannot run the hook');
select is(has_function_privilege('authenticated', 'public.custom_access_token_hook(jsonb)', 'execute'), false, 'a signed-in user cannot run the hook');
select is(has_function_privilege('supabase_auth_admin', 'public.custom_access_token_hook(jsonb)', 'execute'), true, 'Supabase Auth can run the hook');
select is(has_schema_privilege('supabase_auth_admin', 'public', 'usage'), true, 'Supabase Auth can reach the public schema (0130), or the hook fails every sign-in');
select is(has_schema_privilege('anon', 'public', 'usage') and not has_function_privilege('anon', 'public.custom_access_token_hook(jsonb)', 'execute'), true, 'but anon still cannot run the hook');
select is(has_table_privilege('anon', 'public.admin_signin_tickets', 'select'), false, 'anon cannot read tickets');
select is(has_table_privilege('authenticated', 'public.admin_signin_tickets', 'select'), false, 'a signed-in user cannot read tickets');
select is((select relrowsecurity from pg_class where oid = 'public.admin_signin_tickets'::regclass), true, 'row level security is on');

-- 2. Issuing
select is(pg_temp.issue('admin1@test.dev'), 'ok', 'a ticket is issued');
select is(pg_temp.issue('   '), 'bad', 'an empty address is refused');
select is(pg_temp.issue(repeat('a', 250) || '@x.io'), 'bad', 'an over-long address is refused');
select is(pg_temp.issue('nobody@test.dev'), 'ok', 'an unknown address gets the same answer (it never says who is an admin)');
select is((select count(*)::int from public.admin_signin_tickets where email_hash ~ '@' or email_hash !~ '^[0-9a-f]{64}$'), 0, 'only a 64-character hash is stored, never the address');
select is((select count(*)::int from public.admin_signin_tickets where expires_at - created_at = interval '60 seconds'), 2, 'a ticket lives 60 seconds');
select is(pg_temp.tickets('ADMIN1@test.dev  '), 1, 'the address is matched without case or spaces');

-- 3. The hook, admin password sign-in
create temp table c1 as select pg_temp.ev('00000000-0000-0000-0000-0000000000c1', 'password') as e;
select is(pg_temp.open_tickets('admin1@test.dev'), 1, 'one open ticket for admin one');
select is(pg_temp.hook((select e from c1)), (select e from c1), 'with a live ticket: the sign-in goes through, the event comes back unchanged');
select is(pg_temp.open_tickets('admin1@test.dev'), 0, 'and the ticket is used up');
select ok(pg_temp.is_refused(pg_temp.hook((select e from c1))), 'the SAME ticket cannot be used twice: the next sign-in is refused (403)');
select is(pg_temp.hook((select e from c1)) -> 'error' ->> 'message', 'Sign in through the admin portal, with the security check.', 'the refusal message is plain and does not mention tickets');
select is((select count(*)::int from public.audit_log where action = 'admin_signin_refused_no_ticket' and actor_id = '00000000-0000-0000-0000-0000000000c1'), 2, 'each refusal writes an audit row when the function is called directly (in a real sign-in Supabase Auth rolls that write back: see the plan, section 7)');
select is((select count(*)::int from public.audit_log where action = 'admin_signin_refused_no_ticket' and (record_id ~ '@' or reason is not null or new_data is not null)), 0, 'that audit row holds no address and no text');

-- a ticket for ANOTHER address never works
select is(pg_temp.issue('admin2@test.dev'), 'ok', 'a ticket for admin two');
select ok(pg_temp.is_refused(pg_temp.hook((select e from c1))), 'admin one cannot use admin two''s ticket');
select is(pg_temp.open_tickets('admin2@test.dev'), 1, 'and admin two''s ticket is still unused');

-- expired
select is(pg_temp.issue('admin1@test.dev'), 'ok', 'a new ticket for admin one');
update public.admin_signin_tickets set expires_at = now() - interval '1 second' where email_hash = encode(extensions.digest(convert_to('admin1@test.dev', 'utf8'), 'sha256'), 'hex') and used_at is null;
select ok(pg_temp.is_refused(pg_temp.hook((select e from c1))), 'an expired ticket does not work');

-- (a bare "select pg_temp.issue(...)" would print "ok", which the test runner counts as one more test)
-- one ticket per sign-in: two tickets, two sign-ins, the third is refused
do $$ begin perform pg_temp.issue('admin1@test.dev'); end $$;
do $$ begin perform pg_temp.issue('admin1@test.dev'); end $$;
select is(pg_temp.hook((select e from c1)), (select e from c1), 'two tickets: first sign-in goes through');
select is(pg_temp.hook((select e from c1)), (select e from c1), 'second sign-in goes through');
select ok(pg_temp.is_refused(pg_temp.hook((select e from c1))), 'third sign-in is refused');

-- 4. Nobody else is touched
do $$ begin perform pg_temp.issue('w1@test.dev'); end $$;
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000b1', 'password')), pg_temp.ev('00000000-0000-0000-0000-0000000000b1', 'password'), 'a worker password sign-in is unchanged');
select is(pg_temp.open_tickets('w1@test.dev'), 1, 'and a worker never uses up a ticket');
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000a1', 'password')), pg_temp.ev('00000000-0000-0000-0000-0000000000a1', 'password'), 'a resident password sign-in is unchanged');
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000b1', 'otp')), pg_temp.ev('00000000-0000-0000-0000-0000000000b1', 'otp'), 'a worker phone-code sign-in is unchanged');
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000a1', 'otp')), pg_temp.ev('00000000-0000-0000-0000-0000000000a1', 'otp'), 'a resident phone-code sign-in is unchanged');

-- admin, but not a password sign-in: never checked, never uses a ticket
do $$ begin perform pg_temp.issue('admin2@test.dev'); end $$;
select is(pg_temp.open_tickets('admin2@test.dev'), 2, 'admin two has two open tickets');
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'token_refresh')), pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'token_refresh'), 'admin token refresh is unchanged (a signed-in admin keeps working)');
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'recovery')), pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'recovery'), 'admin recovery is unchanged');
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'otp')), pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'otp'), 'admin otp is unchanged');
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'magiclink')), pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'magiclink'), 'admin magic link is unchanged');
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'totp')), pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'totp'), 'admin totp is unchanged');
select is(pg_temp.open_tickets('admin2@test.dev'), 2, 'none of those used a ticket');

-- 5. Odd events never break anyone (fail open, no exception)
select is(pg_temp.hook('{}'::jsonb), '{}'::jsonb, 'an empty event comes back unchanged');
select is(pg_temp.hook('{"authentication_method":"password"}'::jsonb), '{"authentication_method":"password"}'::jsonb, 'password but no user: unchanged');
select is(pg_temp.hook('{"user_id":"not-a-uuid","authentication_method":"password"}'::jsonb), '{"user_id":"not-a-uuid","authentication_method":"password"}'::jsonb, 'a bad user id: unchanged');
select is(pg_temp.hook('{"user_id":"00000000-0000-0000-0000-00000000ffff","authentication_method":"password"}'::jsonb), '{"user_id":"00000000-0000-0000-0000-00000000ffff","authentication_method":"password"}'::jsonb, 'a user without a profile: unchanged');
select is(pg_temp.hook('{"user_id":null,"authentication_method":"password"}'::jsonb), '{"user_id":null,"authentication_method":"password"}'::jsonb, 'a null user: unchanged');
select is(pg_temp.hook('{"user_id":"00000000-0000-0000-0000-0000000000c2","authentication_method":null}'::jsonb), '{"user_id":"00000000-0000-0000-0000-0000000000c2","authentication_method":null}'::jsonb, 'a null method: unchanged');

-- 6. The claims come back exactly as they were on success
do $$ begin perform pg_temp.issue('admin2@test.dev'); end $$;
select is(pg_temp.hook(pg_temp.ev('00000000-0000-0000-0000-0000000000c2', 'password')) -> 'claims' ->> 'aal', 'aal1', 'on success the claims are returned untouched');

-- 7. Limits and tidy-up
select is((select count(*)::int from generate_series(1, 25) g where pg_temp.issue('burst@test.dev') = 'ok'), 20, 'at most 20 tickets an hour for one address');
select is(pg_temp.issue('burst@test.dev'), 'limit', 'the next one says limit');
insert into public.admin_signin_tickets (email_hash, created_at, expires_at) values (repeat('a', 64), now() - interval '2 days', now() - interval '2 days');
do $$ begin perform pg_temp.issue('tidy@test.dev'); end $$;
select is((select count(*)::int from public.admin_signin_tickets where email_hash = repeat('a', 64)), 0, 'tickets older than a day are deleted when a new one is issued');

select * from finish();
rollback;
