-- Migration 0090: my_reviews() gives a worker the stars only, never the customer.
begin;
select no_plan();

create schema tests;
grant usage on schema tests to authenticated, anon;
create function tests.act(p_uid uuid, p_session uuid default null) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated', 'session_id', coalesce(p_session, p_uid))::text, true);
  execute 'set local role authenticated';
end $$;
create function tests.anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'set local role anon';
end $$;
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
grant execute on function tests.act(uuid, uuid), tests.anon(), tests.back() to authenticated, anon;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida Resident', 'res@test.dev', '03001112222', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'w2@test.dev', '03005556666', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '03009990001', 'approved');
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into public.worker_categories (worker_id, category_id) values
  ('00000000-0000-0000-0000-0000000000b1', 1), ('00000000-0000-0000-0000-0000000000b2', 1);
insert into public.worker_areas (worker_id, phase) values
  ('00000000-0000-0000-0000-0000000000b1', 6), ('00000000-0000-0000-0000-0000000000b2', 6);

create function tests.make_job(p_title text, p_n text) returns uuid language plpgsql as $$
declare v_job uuid; v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, p_title, 'Needs fixing today', 'asap'::public.job_urgency, null, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/p' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;

-- Three reviews for worker 1 (one on a plumbing job, two moved to Electrical), none for worker 2. Comments and a resident name are
-- planted so the tests can prove they never come out.
create temp table t as select tests.make_job('Leaking tap', '1') as j1, tests.make_job('Fan noisy', '2') as j2, tests.make_job('Switch broken', '3') as j3;
grant select on t to authenticated;
update public.jobs set category_id = 2 where id in ((select j2 from t), (select j3 from t));
insert into public.reviews (job_id, resident_id, worker_id, behaviour, completeness, quality, hire_again, comment, created_at) values
  ((select j1 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 5, 5, 5, true,  'SECRET-COMMENT-A Rida Resident lives at 12-C', '2026-10-05 12:00+05'),
  ((select j2 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 4, 3, 5, true,  'SECRET-COMMENT-B', '2026-11-10 12:00+05'),
  ((select j3 from t), '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 2, 2, 2, false, 'SECRET-COMMENT-C', '2026-11-20 12:00+05');

-- 1. The worker sees their own stars -----------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
create temp table r1 as select public.my_reviews() as j;
grant select on r1 to authenticated;
select is((select (j -> 'summary' ->> 'count')::int from r1), 3, 'three reviews counted');
select is((select (j -> 'summary' ->> 'hire_again_yes')::int from r1), 2, 'two of three would hire again');
select is((select (j -> 'summary' ->> 'behaviour')::numeric from r1), 3.67, 'behaviour average');
select is((select (j -> 'summary' ->> 'completeness')::numeric from r1), 3.33, 'completeness average');
select is((select (j -> 'summary' ->> 'quality')::numeric from r1), 4.00, 'quality average');
select is((select (j -> 'summary' ->> 'average')::numeric from r1), 3.67, 'overall average (mean of the three category scores)');
select is((select jsonb_array_length(j -> 'rows') from r1), 3, 'three rows');
select is((select j -> 'rows' -> 0 ->> 'month' from r1), '2026-11-01', 'newest first, and only the month (first day) is shown');
select is((select j -> 'rows' -> 2 ->> 'month' from r1), '2026-10-01', 'oldest last');
select is((select j -> 'rows' -> 2 ->> 'category' from r1), 'Plumbing', 'the broad trade of the job');
select is((select j -> 'rows' -> 0 ->> 'category' from r1), 'Electrical', 'another trade');
select is((select j -> 'rows' -> 0 ->> 'hire_again' from r1), 'false', 'the hire-again answer');
select is((select j -> 'rows' -> 0 ->> 'score' from r1), '2.00', 'the review score');
select tests.back();

-- 2. Privacy: not one customer detail comes out -------------------------------------------------------------------------------
select is((select array(select jsonb_object_keys(j -> 'rows' -> 0) order by 1) from r1),
          array['behaviour', 'category', 'completeness', 'hire_again', 'id', 'month', 'quality', 'score'],
          'each row has exactly these keys: no comment, no customer, no job');
select is((select array(select jsonb_object_keys(j -> 'summary') order by 1) from r1),
          array['average', 'behaviour', 'completeness', 'count', 'hire_again_yes', 'quality'], 'and the summary has only totals');
select is((select position('SECRET-COMMENT' in j::text) from r1), 0, 'no comment text anywhere in the answer');
select is((select position('Rida' in j::text) from r1), 0, 'no customer name');
select is((select position('0300' in j::text) from r1), 0, 'no customer phone');
select is((select position('12-C' in j::text) from r1), 0, 'no plot number');
select is((select position('Lane 4' in j::text) from r1), 0, 'no lane');
select is((select position('DW-' in j::text) from r1), 0, 'no job code');
select is((select position('tap' in lower(j::text)) from r1), 0, 'no job title');
select is((select position((select j1::text from t) in j::text) from r1), 0, 'no job id');
select is((select position('00000000-0000-0000-0000-0000000000a1' in j::text) from r1), 0, 'no customer id');

-- 3. The table itself stays closed to the worker (row-level security unchanged) ---------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select count(*) from public.reviews), 0::bigint, 'a worker still cannot read the reviews table directly');
select tests.back();
select is((select count(*) from pg_policies where tablename = 'reviews' and policyname = 'reviews_read'), 1::bigint, 'the reviews policy is still there, untouched');

-- 4. Hidden reviews are never shown, and the totals match the profile -------------------------------------------------------------
select tests.back();
update public.reviews set hidden_at = now(), hidden_by = '00000000-0000-0000-0000-0000000000c1', hidden_reason = 'abusive'
 where comment = 'SECRET-COMMENT-C';
select tests.act('00000000-0000-0000-0000-0000000000b1');
create temp table r2 as select public.my_reviews() as j;
grant select on r2 to authenticated;
select is((select (j -> 'summary' ->> 'count')::int from r2), 2, 'a hidden review is gone from the count');
select is((select jsonb_array_length(j -> 'rows') from r2), 2, 'and from the list');
select is((select (j -> 'summary' ->> 'average')::numeric from r2), (select rating_avg from public.worker_details where profile_id = '00000000-0000-0000-0000-0000000000b1'), 'the summary matches the rating on the profile');
select is((select (j -> 'summary' ->> 'count')::int from r2), (select rating_count from public.worker_details where profile_id = '00000000-0000-0000-0000-0000000000b1'), 'and the count matches too');

-- 5. Paging -------------------------------------------------------------------------------------------------------------------------
select is((select jsonb_array_length(public.my_reviews(1, 0) -> 'rows')), 1, 'a page of one');
select is((select public.my_reviews(1, 1) -> 'rows' -> 0 ->> 'month'), '2026-10-01', 'the second page is the older review');
select is((select jsonb_array_length(public.my_reviews(1, 5) -> 'rows')), 0, 'past the end is empty');
select tests.back();

-- 6. Only your own, and only a worker --------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((public.my_reviews() -> 'summary' ->> 'count')::int, 0, 'another worker sees none of them');
select is(jsonb_array_length(public.my_reviews() -> 'rows'), 0, 'and an empty list');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1');
select throws_ok($$select public.my_reviews()$$, '42501', null, 'a resident cannot call it');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000c1');
select throws_ok($$select public.my_reviews()$$, '42501', null, 'staff cannot call it');
select tests.back();
select tests.anon();
select throws_ok($$select public.my_reviews()$$, '42501', null, 'anon cannot call it');
select tests.back();
select is(has_function_privilege('anon', 'public.my_reviews(integer, integer)', 'execute'), false, 'no execute for anon');
select is(has_function_privilege('public', 'public.my_reviews(integer, integer)', 'execute'), false, 'no execute for PUBLIC');
select is(has_function_privilege('authenticated', 'public.my_reviews(integer, integer)', 'execute'), true, 'authenticated may execute it (it checks the worker role itself)');

-- 7. A suspended worker is locked out of it like everything else ------------------------------------------------------------------------
update public.profiles set account_status = 'suspended', suspended_at = now(), suspension_reason = 'test' where id = '00000000-0000-0000-0000-0000000000b2';
select tests.act('00000000-0000-0000-0000-0000000000b2');
select throws_ok($$select public.my_reviews()$$, '42501', 'your account is suspended', 'a suspended worker cannot read it');
select tests.back();

select * from finish();
rollback;
