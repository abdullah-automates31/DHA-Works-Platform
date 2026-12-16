-- Migration 0089: W- and R- codes for workers and residents.
begin;
select no_plan();

create schema tests;
grant usage on schema tests to authenticated;
create function tests.act(p_uid uuid, p_session uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated', 'session_id', p_session)::text, true);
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
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'admin@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'r1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'r2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status, account_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin', 'Staff A', 'admin@test.dev', '03009990001', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman', 'w1@test.dev', '03003334444', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal', 'w2@test.dev', '03003335555', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000000c1', 'resident', 'Sana', 'r1@test.dev', '03003336666', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000000c2', 'resident', 'Hira', 'r2@test.dev', '03003337777', 'approved', 'active');
insert into auth.sessions (id, user_id) values ('00000000-0000-0000-0000-00000000a101', '00000000-0000-0000-0000-0000000000a1');
insert into public.admin_verified_sessions (session_id, user_id) values ('00000000-0000-0000-0000-00000000a101', '00000000-0000-0000-0000-0000000000a1');

-- 1. Codes are assigned automatically, by role -------------------------------------------------------------------
select matches((select code from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), '^W-[0-9]{4,}$', 'a worker gets a W- code');
select matches((select code from public.profiles where id = '00000000-0000-0000-0000-0000000000c1'), '^R-[0-9]{4,}$', 'a resident gets an R- code');
select is((select code from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'), null, 'an admin gets no code');
select ok((select count(distinct code) from public.profiles where role in ('worker', 'resident')) = (select count(*) from public.profiles where role in ('worker', 'resident')), 'every code is unique');
select ok((select (substr(code, 3))::int from public.profiles where id = '00000000-0000-0000-0000-0000000000b2')
        > (select (substr(code, 3))::int from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), 'the second worker gets a higher number');

-- 2. A code is permanent -------------------------------------------------------------------------------------------
select throws_ok($$update public.profiles set code = 'W-9999' where id = '00000000-0000-0000-0000-0000000000b1'$$, '42501', 'a person code cannot be changed', 'even the owner role cannot change a code');
select throws_ok($$update public.profiles set code = null where id = '00000000-0000-0000-0000-0000000000b1'$$, '42501', 'a person code cannot be changed', 'or clear it');
select throws_ok($$update public.profiles set code = 'R-2001' where id = '00000000-0000-0000-0000-0000000000b1'$$, null, null, 'a worker cannot hold an R- code (or a duplicate)');

select tests.act('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-00000000b101');
select throws_ok($$update public.profiles set code = 'W-9999' where id = '00000000-0000-0000-0000-0000000000b1'$$, '42501', null, 'the app role has no update grant on the code');
select matches((select code from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), '^W-[0-9]{4,}$', 'a worker can read their own code (row-level security)');
select throws_ok($$select public.admin_person_code('00000000-0000-0000-0000-0000000000b1')$$, '42501', 'not available', 'a worker cannot call admin_person_code');
select tests.back();

-- 3. Staff search and read ------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a101');
select is(public.admin_person_code('00000000-0000-0000-0000-0000000000b1'), (select code from (select code from tests.prof() where id = '00000000-0000-0000-0000-0000000000b1') s), 'staff read one person''s code');
select is(((public.admin_users_list('worker', 'all', null, (select 'x'::text), 25, 0))->>'total')::int, 0, 'sanity: a search with no match returns nothing');
select tests.back();
create temp table t_code as select code from public.profiles where id = '00000000-0000-0000-0000-0000000000b1';
grant select on t_code to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a101');
select is((public.admin_users_list('worker', 'all', null, (select code from t_code), 25, 0)->'rows'->0->>'full_name'), 'Usman', 'searching the exact code finds the worker');
select is((public.admin_users_list('worker', 'all', null, (select code from t_code), 25, 0)->'rows'->0->>'code'), (select code from t_code), 'and the row carries the code');
select is((public.admin_users_list('worker', 'all', null, 'W-', 25, 0)->>'total')::int, 2, 'searching "W-" finds both workers');
select is((public.admin_users_list('resident', 'all', null, 'W-', 25, 0)->>'total')::int, 0, 'a W- code does not match residents');
select is((public.admin_users_list('resident', 'all', null, 'R-', 25, 0)->>'total')::int, 2, 'searching "R-" finds both residents');
select is((public.admin_users_list('worker', 'all', null, 'Usm', 25, 0)->>'total')::int, 1, 'name search still works');
select is((public.admin_users_list('worker', 'all', null, '0300333555', 25, 0)->>'total')::int, 1, 'phone search still works');
select tests.back();

select * from finish();
rollback;
