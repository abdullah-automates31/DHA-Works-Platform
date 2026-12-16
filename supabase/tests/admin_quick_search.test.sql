-- Migration 0121: admin_quick_search(q) for the Ctrl+K palette.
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
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '+923001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman Plumber', 'w1@test.dev', '+923323524004', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal 50%_off', 'w2@test.dev', '+923339998888', 'pending'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '+923009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '+923009990002', 'approved');
-- seven more residents called "Rida ..." to check the limit of 5
insert into auth.users (id, aud, role, email)
  select ('00000000-0000-0000-0000-0000000001' || lpad(g::text, 2, '0'))::uuid, 'authenticated', 'authenticated', 'r' || g || '@test.dev'
    from generate_series(1, 7) g;
insert into public.profiles (id, role, full_name, email, phone, verification_status)
  select ('00000000-0000-0000-0000-0000000001' || lpad(g::text, 2, '0'))::uuid, 'resident', 'Rida Extra ' || g, 'r' || g || '@test.dev',
         '+92301000000' || g, 'pending'
    from generate_series(1, 7) g;
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000000b1');
insert into public.worker_categories (worker_id, category_id) values ('00000000-0000-0000-0000-0000000000b1', 1);
insert into public.worker_areas (worker_id, phase) values ('00000000-0000-0000-0000-0000000000b1', 6);
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

create function tests.make_job(p_title text, p_n text) returns uuid language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing', 'scheduled'::public.job_urgency,
                                 (now() at time zone 'Asia/Karachi')::date + 1, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;
create temp table t as select tests.make_job('Kitchen sink leaking', '1') as j1, tests.make_job('Ceiling fan noise', '2') as j2;
grant select on t to authenticated;
create temp table codes as select (select code from public.jobs where id = (select j1 from t)) as c1,
  (select code from public.profiles where id = '00000000-0000-0000-0000-0000000000b1') as w1,
  (select code from public.profiles where id = '00000000-0000-0000-0000-0000000000a1') as r1;
grant select on codes to authenticated;

-- 1. Only a verified admin may search
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select throws_ok($$select public.admin_quick_search('Usman')$$, '42501', 'not available', 'a password-only admin is refused');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.admin_quick_search('Usman')$$, '42501', 'not available', 'a resident is refused');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_quick_search('Usman')$$, '42501', 'not available', 'a worker is refused');
select tests.back();
select is(has_function_privilege('anon', 'public.admin_quick_search(text)', 'execute'), false, 'anon cannot run it');
select is(has_function_privilege('authenticated', 'private.national_phone(text)', 'execute'), false, 'the phone helper is not callable by an app role');

select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');

-- 2. Jobs by code and title
select is((select public.admin_quick_search((select c1 from codes)) -> 'jobs' -> 0 ->> 'id'), (select j1::text from t), 'the exact job code finds that job first');
select is((select public.admin_quick_search(lower((select c1 from codes))) -> 'jobs' -> 0 ->> 'id'), (select j1::text from t), 'in lower case too');
select is((select public.admin_quick_search(substr((select c1 from codes), 4)) -> 'jobs' -> 0 ->> 'id'), (select j1::text from t), 'the number alone (2870 for DW-2870) finds it');
select is((select public.admin_quick_search('sink') -> 'jobs' -> 0 ->> 'id'), (select j1::text from t), 'a word of the title finds it');
select is(jsonb_array_length(public.admin_quick_search('sink') -> 'jobs'), 1, 'and only it');

-- 3. People by name and by phone in all three forms
select is((select public.admin_quick_search('usman') -> 'workers' -> 0 ->> 'name'), 'Usman Plumber', 'a worker by name, any case');
select is(jsonb_array_length(public.admin_quick_search('usman') -> 'residents'), 0, 'a worker is not listed as a resident');
select is((select public.admin_quick_search('03323524004') -> 'workers' -> 0 ->> 'name'), 'Usman Plumber', 'phone as 03323524004');
select is((select public.admin_quick_search('+923323524004') -> 'workers' -> 0 ->> 'name'), 'Usman Plumber', 'phone as +923323524004');
select is((select public.admin_quick_search('923323524004') -> 'workers' -> 0 ->> 'name'), 'Usman Plumber', 'phone as 923323524004');
select is((select public.admin_quick_search('0332-3524004') -> 'workers' -> 0 ->> 'name'), 'Usman Plumber', 'phone with a dash');
select is((select public.admin_quick_search('3524004') -> 'workers' -> 0 ->> 'name'), 'Usman Plumber', 'the last digits of a phone');
select is(jsonb_array_length(public.admin_quick_search('03001112222') -> 'workers'), 0, 'a resident''s phone does not list a worker');
select is((select public.admin_quick_search('03001112222') -> 'residents' -> 0 ->> 'name'), 'Rida Resident', 'a resident by phone');

select ok((select w1 from codes) ~ '^W-[0-9]{4,}$', 'the worker has a W- code (0089)');
select is((select public.admin_quick_search((select w1 from codes)) -> 'workers' -> 0 ->> 'name'), 'Usman Plumber', 'a worker by W- code');
select is((select public.admin_quick_search(lower((select w1 from codes))) -> 'workers' -> 0 ->> 'name'), 'Usman Plumber', 'a worker by w- code in lower case');
select is((select public.admin_quick_search((select r1 from codes)) -> 'residents' -> 0 ->> 'name'), 'Rida Resident', 'a resident by R- code');
select is((select public.admin_quick_search((select r1 from codes)) -> 'residents' -> 0 ->> 'exact'), 'true', 'and it is marked as the exact match');

-- 4. At most 5 per group; short or empty text returns nothing; wildcards are plain text
select is(jsonb_array_length(public.admin_quick_search('Rida') -> 'residents'), 5, 'at most 5 residents (8 match)');
select is(public.admin_quick_search('R'), '{"jobs": [], "workers": [], "residents": []}'::jsonb, 'one character returns nothing');
select is(public.admin_quick_search('   '), '{"jobs": [], "workers": [], "residents": []}'::jsonb, 'spaces return nothing');
select is(public.admin_quick_search(null), '{"jobs": [], "workers": [], "residents": []}'::jsonb, 'null returns nothing');
select is(jsonb_array_length(public.admin_quick_search('%%') -> 'workers'), 0, '%% is not a wildcard');
select is((select public.admin_quick_search('50%_') -> 'workers' -> 0 ->> 'name'), 'Bilal 50%_off', 'a name with % and _ is found as typed');
select lives_ok($$select public.admin_quick_search(''');drop table public.jobs;--')$$, 'quotes and SQL in the text are only text');
select ok(to_regclass('public.jobs') is not null, 'and the jobs table is still there');

-- 5. No CNIC, address, plot or email in any result
select is((select count(*)::int from jsonb_object_keys(public.admin_quick_search('usman') -> 'workers' -> 0) k
            where k ilike '%cnic%' or k ilike '%email%' or k ilike '%address%' or k ilike '%plot%'), 0, 'a worker result has no CNIC, email or address');
select set_eq($$select jsonb_object_keys(public.admin_quick_search('usman') -> 'workers' -> 0)$$,
              array['id', 'code', 'name', 'phone', 'verification', 'account', 'exact'],'a person result has exactly these fields');
select set_eq($$select jsonb_object_keys(public.admin_quick_search('sink') -> 'jobs' -> 0)$$,
              array['id', 'code', 'title', 'status', 'phase', 'exact', 'updated_at'], 'a job result has exactly these fields');
select tests.back();

select * from finish();
rollback;
