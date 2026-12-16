-- Migration 0118 (16 Dec 2026): the customer sees the worker's phone while the quote is waiting, so they can call about the
-- price (Shariq: no counter-offer button; the worker changes the quote). Run as the app role through the real RPCs.
-- Must stay hidden: rejected quotes, quotes on a cancelled job, other residents; and the worker still sees nothing of the
-- customer before acceptance.
begin;
select no_plan();

create schema tests;
grant usage on schema tests to authenticated;
create function tests.act(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $$;
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
grant execute on function tests.act(uuid), tests.back() to authenticated;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res1@test.dev'),
  ('00000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'res2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida One', 'res1@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Sana Two', 'res2@test.dev', '03001110002', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334441', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'w2@test.dev', '03003334442', 'approved');
insert into public.worker_details (profile_id) values
  ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into public.worker_categories (worker_id, category_id) values
  ('00000000-0000-0000-0000-0000000000b1', 1), ('00000000-0000-0000-0000-0000000000b2', 1);
insert into public.worker_areas (worker_id, phase) values
  ('00000000-0000-0000-0000-0000000000b1', 6), ('00000000-0000-0000-0000-0000000000b2', 6);

select tests.act('00000000-0000-0000-0000-0000000000a1');
create temp table t as select
  public.upsert_address(null, 'Home', 6::smallint, 'Lane 4', '12-C', '2nd', false) as addr;
grant select on t to authenticated;
alter table t add column job uuid;
update t set job = public.save_job_draft(null, 1::smallint, addr, 'Phone at quote job', 'Needs fixing', 'asap', null, null, null, null,
                                         array['00000000-0000-0000-0000-0000000000a1/p1.jpg']);
select public.post_job((select job from t));

-- 1. A waiting quote: the customer sees the worker's phone ------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$select public.accept_job((select job from t), 3000, 0)$$, 'worker 1 quotes');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select worker_phone from public.resident_quotes where job_id = (select job from t) and status = 'sent'), '03003334441',
  'the customer sees the worker''s phone while the quote waits');

-- 2. ...but the worker still sees nothing of the customer -----------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select resident_phone from public.worker_jobs where id = (select job from t)), null, 'the quoting worker does not see the customer''s phone');
select is((select plot_no from public.worker_jobs where id = (select job from t)), null, 'nor the plot');
select is((select count(*)::int from public.job_private where job_id = (select job from t)), 0, 'nor the private job details');

-- 3. Another resident sees nothing -----------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a2');
select is((select count(*)::int from public.resident_quotes where job_id = (select job from t)), 0, 'another resident sees no quote at all');

-- 4. A rejected quote hides the phone again --------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$select public.reject_quote((select id from public.resident_quotes where job_id = (select job from t) and status = 'sent'), 'too expensive')$$,
  'the customer replaces worker 1');
select is((select worker_phone from public.resident_quotes where job_id = (select job from t) and worker_id = '00000000-0000-0000-0000-0000000000b1'), null,
  'a rejected worker''s phone is hidden');

-- 5. A new waiting quote, then the customer cancels the job: hidden ---------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b2');
select lives_ok($$select public.accept_job((select job from t), 2800, 0)$$, 'worker 2 quotes');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select worker_phone from public.resident_quotes where job_id = (select job from t) and status = 'sent'), '03003334442',
  'worker 2''s phone shows while their quote waits');
select lives_ok($$select public.cancel_job((select job from t), 'changed my mind')$$, 'the customer cancels the job');
select is((select count(*)::int from public.resident_quotes where job_id = (select job from t) and worker_phone is not null), 0,
  'no phone is shown on a cancelled job');

select tests.back();
select * from finish();
rollback;
