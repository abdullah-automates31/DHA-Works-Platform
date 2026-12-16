-- Proposal 0122/0123 (17 Dec 2026): admin_avatar_paths returns only picture paths; profiles rows are their owner's only.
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
insert into public.profiles (id, role, full_name, email, phone, verification_status, cnic, avatar_path) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '+923001112222', 'approved', '90001-1234567-1', null),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '+923003334444', 'approved', '90002-7654321-3',
   '00000000-0000-0000-0000-0000000000b1/avatar-1.jpg'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '+923009990001', 'approved', null, null),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '+923009990002', 'approved', null, null);
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

-- 1. admin_avatar_paths
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_avatar_paths(array['00000000-0000-0000-0000-0000000000b1']::uuid[])$$, '42501', 'not available', 'a password-only admin is refused');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.admin_avatar_paths(array['00000000-0000-0000-0000-0000000000b1']::uuid[])$$, '42501', 'not available', 'a resident is refused');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_avatar_paths(array['00000000-0000-0000-0000-0000000000b1']::uuid[])$$, '42501', 'not available', 'a worker is refused');
select tests.back();
select is(has_function_privilege('anon', 'public.admin_avatar_paths(uuid[])', 'execute'), false, 'anon cannot run it');

select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is(public.admin_avatar_paths(array['00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1']::uuid[]),
          '{"00000000-0000-0000-0000-0000000000b1": "00000000-0000-0000-0000-0000000000b1/avatar-1.jpg"}'::jsonb,
          'a verified admin gets exactly the picture paths, nothing else');
select is(public.admin_avatar_paths('{}'::uuid[]), '{}'::jsonb, 'no ids, no paths');
select is(public.admin_avatar_paths(null), '{}'::jsonb, 'null, no paths');
select throws_ok($$select public.admin_avatar_paths(array_fill('00000000-0000-0000-0000-0000000000b1'::uuid, array[201]))$$,
                 '22023', 'too many people at once', 'more than 200 ids at once is refused');

-- 2. profiles rows: their owner's only (0123)
select is((select count(*)::int from public.profiles), 1, 'a verified admin reads only their own row directly');
select is((select count(*)::int from public.profiles where cnic is not null), 0, 'and so no CNIC at all');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select cnic from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'), '90001-1234567-1',
          'a resident still reads their own CNIC (the customer app pre-fills onboarding with it)');
select is((select count(*)::int from public.profiles), 1, 'and no other row');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select cnic from public.profiles where id = '00000000-0000-0000-0000-0000000000b1'), '90002-7654321-3',
          'a worker still reads their own CNIC (the worker app reads its own profile row)');
select tests.back();

select * from finish();
rollback;
