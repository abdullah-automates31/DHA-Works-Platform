-- Migration 0135: the Jobs list by person (admin_jobs_list(p_person)), by dashboard period (p_posted), and admin_dues_counts().pending_workers.
-- a1 and a2 are two residents with the SAME name; a3 has a longer name that contains it; a4 has no job. b1 and b2 are workers.
-- Every period is compared with the dashboard card itself and with a count worked out a second way (Karachi calendar dates).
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

insert into auth.users (id, aud, role, email)
select ('00000000-0000-0000-0000-0000000000' || x)::uuid, 'authenticated', 'authenticated', x || '@test.dev'
  from unnest(array['a1', 'a2', 'a3', 'a4', 'b1', 'b2', 'c1', 'c2']) x;
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Ali Khan', 'a1@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Ali Khan', 'a2@test.dev', '03001110002', 'approved'),
  ('00000000-0000-0000-0000-0000000000a3', 'resident', 'Ali Khan Durrani', 'a3@test.dev', '03001110003', 'approved'),
  ('00000000-0000-0000-0000-0000000000a4', 'resident', 'Ali', 'a4@test.dev', '03001110004', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'b1@test.dev', '03003330001', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Usman One', 'b2@test.dev', '03003330002', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'c1@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'c2@test.dev', '03009990002', 'approved');
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

-- Karachi midnight today, and the start of this month
create temp table b as select
  (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi' as k0,
  (date_trunc('month', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi' as m0;
grant select on b to authenticated;

create function tests.job(p_n int, p_resident text, p_worker text, p_posted timestamptz, p_title text default 'Tap') returns void language plpgsql as $$
declare
  v_res uuid := ('00000000-0000-0000-0000-0000000000' || p_resident)::uuid;
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act(v_res);
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title || ' ' || p_n, 'Needs fixing', 'scheduled'::public.job_urgency,
                                 (now() at time zone 'Asia/Karachi')::date + 1, null, null, null, array[v_res || '/p' || p_n || '.jpg']);
  if p_posted is not null then perform public.post_job(v_job); end if;
  perform tests.back();
  if p_posted is not null then
    update public.jobs set posted_at = p_posted, created_at = p_posted,
           accepted_worker_id = case when p_worker is null then null else ('00000000-0000-0000-0000-0000000000' || p_worker)::uuid end
     where id = v_job;
  end if;
end $$;

select tests.job(1, 'a1', 'b1', (select k0 from b));                                            -- the first instant of today
select tests.job(2, 'a1', null, (select k0 - interval '1 second' from b));                      -- the last second of yesterday
select tests.job(3, 'a1', 'b2', (select k0 - interval '1 day' from b));                         -- the first instant of yesterday
select tests.job(4, 'a2', 'b1', (select k0 - interval '1 day' - interval '1 second' from b));   -- the day before yesterday, last second
select tests.job(5, 'a2', null, (select m0 from b));                                            -- the first instant of this month
select tests.job(6, 'a3', null, (select m0 - interval '1 second' from b), 'Ali Khan gate');     -- the last second of last month
select tests.job(7, 'a3', 'b1', now() - interval '8 days');
select tests.job(8, 'a3', null, now() - interval '40 days');
select tests.job(9, 'a3', null, now() - interval '100 days');
select tests.job(10, 'a1', null, null);                                                         -- a draft: never listed, never counted

-- 1. Who may call --------------------------------------------------------------------------------------------------------------
create function tests.refused(p_who text) returns setof text language plpgsql as $$
begin
  return next throws_ok($q$select public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a1')$q$, '42501', 'not available', p_who || ': jobs of a person');
  return next throws_ok($q$select public.admin_jobs_list(p_posted => '30d')$q$, '42501', 'not available', p_who || ': jobs of a period');
  return next throws_ok($q$select public.admin_jobs_list(p_posted => 'nonsense')$q$, '42501', 'not available', p_who || ': refused before the period is read');
  return next throws_ok($q$select public.admin_dashboard('30d')$q$, '42501', 'not available', p_who || ': dashboard');
  return next throws_ok($q$select public.admin_dues_counts()$q$, '42501', 'not available', p_who || ': dues counts');
  return next throws_ok($q$select * from private.dashboard_window('30d')$q$, '42501', null, p_who || ': the period helper is private');
end $$;
grant execute on function tests.refused(text) to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000a1');
select tests.refused('a resident');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select tests.refused('a worker');
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select tests.refused('an admin without the emailed code');
select tests.back();

set local role anon;
select throws_ok($$select public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a1')$$, '42501', null, 'anon: jobs of a person');
select throws_ok($$select public.admin_jobs_list(p_posted => '30d')$$, '42501', null, 'anon: jobs of a period');
select throws_ok($$select public.admin_dashboard('30d')$$, '42501', null, 'anon: dashboard');
select throws_ok($$select public.admin_dues_counts()$$, '42501', null, 'anon: dues counts');
reset role;

select is(has_function_privilege(r.role, f.sig, 'execute'), r.role = 'authenticated' and f.sig not like 'private.%', r.role || ' on ' || f.sig)
  from (values ('anon'), ('authenticated')) r (role)
 cross join (values ('public.admin_jobs_list(public.job_status, smallint, smallint, boolean, text, integer, integer, text, uuid, text)'),
                    ('public.admin_dashboard(text)'), ('public.admin_dues_counts()'), ('private.dashboard_window(text)')) f (sig);
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where (n.nspname, p.proname) in (('public', 'admin_jobs_list'), ('public', 'admin_dashboard'), ('public', 'admin_dues_counts'), ('private', 'dashboard_window'))
              and exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where a.grantee = 0 and a.privilege_type = 'EXECUTE')),
          0, 'nobody can run any of them through PUBLIC');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'admin_jobs_list'), 1,
          'one version of admin_jobs_list, so a call by name is never ambiguous');

-- 2. One person ----------------------------------------------------------------------------------------------------------------
create function tests.titles(p_list jsonb) returns text language sql as $$
  select coalesce(string_agg(split_part(r ->> 'title', ' ', -1), ',' order by split_part(r ->> 'title', ' ', -1)::int), '') from jsonb_array_elements(p_list -> 'rows') r;
$$;
grant execute on function tests.titles(jsonb) to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is(tests.titles(public.admin_jobs_list(p_search => 'Ali Khan')), '1,2,3,4,5,6,7,8,9', 'a search by name mixes three residents (why the link had to change)');
select is(tests.titles(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a1')), '1,2,3', 'the first Ali Khan: only their own jobs, no draft');
select is(tests.titles(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a2')), '4,5', 'the second Ali Khan, same name: only theirs');
select is(tests.titles(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a3')), '6,7,8,9', 'the longer name: only theirs');
select is(tests.titles(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000b1')), '1,4,7', 'a worker: the jobs given to them');
select is(tests.titles(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000b2')), '3', 'another worker with the same name');
select is(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a1') -> 'person',
          '{"id": "00000000-0000-0000-0000-0000000000a1", "name": "Ali Khan", "role": "resident"}'::jsonb, 'the name for the filter chip, and nothing private (no phone, no CNIC)');
select is((public.admin_jobs_list(p_person => p.id) ->> 'total')::int, (public.admin_user_detail(p.id) ->> 'jobs_count')::int, 'the total is the "Jobs posted" number of the page ' || p.id)
  from (values ('00000000-0000-0000-0000-0000000000a1'::uuid), ('00000000-0000-0000-0000-0000000000a2'), ('00000000-0000-0000-0000-0000000000a4')) p (id);

select is(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a4') - 'person', '{"total": 0, "rows": []}'::jsonb, 'a known person without jobs: an empty list');
select is(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a4') -> 'person' ->> 'name', 'Ali', 'and still a name');
select is(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-00000000ffff'), '{"total": 0, "rows": [], "person": null}'::jsonb, 'nobody with that ID: empty, no name, no error');
select is(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000c2') -> 'person', 'null'::jsonb, 'a staff member is not a person of this list');
select is((public.admin_jobs_list(p_person => null) ->> 'total')::int, 9, 'no person: every job, as before');
select is(public.admin_jobs_list() -> 'person', 'null'::jsonb, 'and no name');

-- 3. A period: the list is exactly what the dashboard card counts ------------------------------------------------------------------
create temp table periods as
select r.key
  from unnest(array['today', 'yesterday', '7d', '30d', '90d', 'this_month', 'prev_month',
                    'custom:' || to_char((now() at time zone 'Asia/Karachi')::date - 1, 'YYYY-MM-DD') || ':' || to_char((now() at time zone 'Asia/Karachi')::date - 1, 'YYYY-MM-DD'),
                    'custom:' || to_char((now() at time zone 'Asia/Karachi')::date - 45, 'YYYY-MM-DD') || ':' || to_char((now() at time zone 'Asia/Karachi')::date - 2, 'YYYY-MM-DD'),
                    'custom:2020-01-01:2020-01-31']) as r (key);
select is((public.admin_jobs_list(p_posted => p.key) ->> 'total')::int, (public.admin_dashboard(p.key) -> 'period' ->> 'jobs_posted')::int, p.key || ': the list is as long as the card says') from periods p;
select tests.back();

create function tests.expected(p_from date, p_to date) returns int language sql as $$
  select count(*)::int from public.jobs where status <> 'draft' and (posted_at at time zone 'Asia/Karachi')::date between p_from and p_to;
$$;
create temp table e as
select d as today, tests.expected(d - 1, d - 1) as yesterday, tests.expected(date_trunc('month', d)::date, d) as this_month,
       tests.expected((date_trunc('month', d) - interval '1 month')::date, (date_trunc('month', d) - interval '1 day')::date) as prev_month,
       tests.expected(d - 45, d - 2) as custom_45
  from (select (now() at time zone 'Asia/Karachi')::date as d) x;
grant select on e to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((public.admin_jobs_list(p_posted => 'yesterday') ->> 'total')::int, (select yesterday from e), 'yesterday, worked out from calendar dates');
select ok(tests.titles(public.admin_jobs_list(p_posted => 'yesterday')) like '2,3%', 'yesterday has its first instant (3) and its last second (2)');
select ok((',' || tests.titles(public.admin_jobs_list(p_posted => 'yesterday')) || ',') !~ ',(1|4),', 'but not midnight today (1) nor the second before yesterday (4)');
select is((public.admin_jobs_list(p_posted => 'this_month') ->> 'total')::int, (select this_month from e), 'this month');
select ok((',' || tests.titles(public.admin_jobs_list(p_posted => 'this_month')) || ',') ~ ',5,' and (',' || tests.titles(public.admin_jobs_list(p_posted => 'this_month')) || ',') !~ ',6,', 'the first instant of the month is in, the second before is out');
select is((public.admin_jobs_list(p_posted => 'prev_month') ->> 'total')::int, (select prev_month from e), 'last month');
select ok((',' || tests.titles(public.admin_jobs_list(p_posted => 'prev_month')) || ',') ~ ',6,' and (',' || tests.titles(public.admin_jobs_list(p_posted => 'prev_month')) || ',') !~ ',5,', 'the other way round');
select is((public.admin_jobs_list(p_posted => 'custom:' || to_char((select today from e) - 45, 'YYYY-MM-DD') || ':' || to_char((select today from e) - 2, 'YYYY-MM-DD')) ->> 'total')::int, (select custom_45 from e), 'a custom range, both days included');
select is((public.admin_jobs_list(p_posted => 'custom:2020-01-01:2020-01-31') ->> 'total')::int, 0, 'an empty period');
select is((public.admin_jobs_list(p_today => true) ->> 'total')::int, (public.admin_dashboard('today') -> 'period' ->> 'jobs_posted')::int, 'the "Posted today" tick box also matches its card');

select throws_ok($$select public.admin_jobs_list(p_posted => 'nonsense')$$, '22023', 'unknown period', 'an unknown period is refused, never "all jobs"');
select throws_ok($$select public.admin_jobs_list(p_posted => '')$$, '22023', 'unknown period', 'an empty one too');
select throws_ok($$select public.admin_jobs_list(p_posted => 'custom:2026-02-30:2026-03-01')$$, '22023', 'unknown period', 'a date that does not exist');
select throws_ok($$select public.admin_jobs_list(p_posted => 'custom:2026-03-02:2026-03-01')$$, '22023', 'the start date is after the end date', 'the wrong way round');
select throws_ok($$select public.admin_jobs_list(p_posted => 'custom:2024-01-01:2026-03-01')$$, '22023', 'choose at most one year, from 2020', 'too long');

-- 4. Together with the other filters and paging
select is(tests.titles(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a1', p_posted => 'yesterday')), '2,3', 'a person and a period');
select is((public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a1', p_phase => 5::smallint) ->> 'total')::int, 0, 'a person and another phase');
select is(jsonb_array_length(public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a3', p_limit => 2, p_offset => 2) -> 'rows'), 2, 'the second page of a person');
select is((public.admin_jobs_list(p_person => '00000000-0000-0000-0000-0000000000a3', p_limit => 2, p_offset => 2) ->> 'total')::int, 4, 'with the full total');
select tests.back();

-- 5. Dues: the tab counts the workers its list shows ------------------------------------------------------------------------------
insert into public.dues_payments (worker_id, amount, method, reference, status, created_by) values
  ('00000000-0000-0000-0000-0000000000b1', 50, 'jazzcash', 'TX-1', 'pending', '00000000-0000-0000-0000-0000000000b1'),
  ('00000000-0000-0000-0000-0000000000b1', 60, 'jazzcash', 'TX-2', 'pending', '00000000-0000-0000-0000-0000000000b1'),
  ('00000000-0000-0000-0000-0000000000b2', 70, 'jazzcash', 'TX-3', 'pending', '00000000-0000-0000-0000-0000000000b2');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is(public.admin_dues_counts() ->> 'pending', '3', 'three payments wait (the card and the sidebar badge)');
select is(public.admin_dues_counts() ->> 'pending_workers', '2', 'from two workers (the tab)');
select is(public.admin_dues_counts() ->> 'pending_workers', public.admin_dues_list('pending') ->> 'total', 'as many as the list below the tab');
select tests.back();

select * from finish();
rollback;
