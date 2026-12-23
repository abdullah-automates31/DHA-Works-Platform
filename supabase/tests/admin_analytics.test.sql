-- Migrations 0111 and 0112: Analytics (docs/ANALYTICS.md). Known answers on a fixture dated in 2021, so no other data on the
-- TEST project and no clock can change them. Every public call runs as the app role (verified admin, password-only admin,
-- admin verified 49 hours ago, resident, worker, anon), never as the database owner.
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
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
grant execute on function tests.act(uuid, uuid), tests.back() to authenticated, anon;

-- People ----------------------------------------------------------------------------------------------------------------
insert into auth.users (id, aud, role, email)
select ('a7a7a7a7-0000-0000-0000-0000000000' || x)::uuid, 'authenticated', 'authenticated', x || '@analytics.test'
  from unnest(array['a1', 'a2', 'c1', 'c2', 'b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'b7', 'b8', 'b9']) x;
insert into public.profiles (id, role, full_name, verification_status, account_status, created_at) values
  ('a7a7a7a7-0000-0000-0000-0000000000a1', 'admin', 'Staff A', 'approved', 'active', now()),
  ('a7a7a7a7-0000-0000-0000-0000000000a2', 'admin', 'Staff B', 'approved', 'active', now()),
  ('a7a7a7a7-0000-0000-0000-0000000000c1', 'resident', 'Rida Resident', 'approved', 'active', '2021-01-10 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000c2', 'resident', 'Sana Resident', 'approved', 'active', '2021-03-10 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b1', 'worker', 'Ali Raza', 'approved', 'active', '2021-01-05 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b2', 'worker', 'Bilal Khan', 'approved', 'active', '2021-01-05 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b3', 'worker', 'Danish New', 'rejected', 'suspended', '2021-03-02 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b4', 'worker', 'Top Jobs Twelve', 'approved', 'active', '2020-05-01 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b5', 'worker', 'Nine Jobs Only', 'approved', 'active', '2020-05-01 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b6', 'worker', 'Five Perfect', 'approved', 'active', '2020-05-01 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b7', 'worker', 'Hundred Good', 'approved', 'active', '2020-05-01 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b8', 'worker', 'Two Perfect', 'approved', 'active', '2020-05-01 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b9', 'worker', 'Suspended Star', 'approved', 'suspended', '2020-05-01 10:00+05');
insert into public.worker_details (profile_id)
select ('a7a7a7a7-0000-0000-0000-0000000000' || x)::uuid from unnest(array['b1', 'b2', 'b3', 'b4', 'b5', 'b6', 'b7', 'b8', 'b9']) x;
insert into auth.sessions (id, user_id) values
  ('a7a7a7a7-0000-0000-0000-00000000a101', 'a7a7a7a7-0000-0000-0000-0000000000a1'),
  ('a7a7a7a7-0000-0000-0000-00000000a102', 'a7a7a7a7-0000-0000-0000-0000000000a1'),
  ('a7a7a7a7-0000-0000-0000-00000000a103', 'a7a7a7a7-0000-0000-0000-0000000000a1'),
  ('a7a7a7a7-0000-0000-0000-00000000a104', 'a7a7a7a7-0000-0000-0000-0000000000a1'),
  ('a7a7a7a7-0000-0000-0000-00000000a201', 'a7a7a7a7-0000-0000-0000-0000000000a2');
insert into public.admin_verified_sessions (session_id, user_id, verified_at) values
  ('a7a7a7a7-0000-0000-0000-00000000a101', 'a7a7a7a7-0000-0000-0000-0000000000a1', now()),
  ('a7a7a7a7-0000-0000-0000-00000000a103', 'a7a7a7a7-0000-0000-0000-0000000000a1', now() - interval '49 hours'),
  ('a7a7a7a7-0000-0000-0000-00000000a104', 'a7a7a7a7-0000-0000-0000-0000000000a1', now() - interval '47 hours'),
  ('a7a7a7a7-0000-0000-0000-00000000a201', 'a7a7a7a7-0000-0000-0000-0000000000a2', now());
-- a102 is a password-only session (no verification row)

-- Jobs (inserted as the owner with explicit dates; the lifecycle rules are tested elsewhere) ------------------------------
create temp table jx (n text primary key, id uuid);
create function tests.job(p_n text, p_resident text, p_posted timestamptz, p_status public.job_status) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (resident_id, category_id, phase, lane, title, description, status, posted_at, created_at)
  values (('a7a7a7a7-0000-0000-0000-0000000000' || p_resident)::uuid, 1, 6, 'Lane 4', 'Analytics ' || p_n, 'Fixture', p_status, p_posted, p_posted)
  returning id into v;
  insert into jx values (p_n, v);
  return v;
end $$;
create function tests.quote(p_job text, p_worker text, p_labour int, p_created timestamptz, p_status public.quote_status, p_decided timestamptz)
returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.quotes (job_id, worker_id, labour, materials, other_amount, visit_start, visit_end, status, created_at, decided_at)
  values ((select id from jx where n = p_job), ('a7a7a7a7-0000-0000-0000-0000000000' || p_worker)::uuid, p_labour, 0, 0,
          p_created + interval '1 day', p_created + interval '1 day 1 hour', p_status, p_created, p_decided)
  returning id into v;
  if p_status = 'accepted' then
    update public.jobs set accepted_quote_id = v, accepted_worker_id = ('a7a7a7a7-0000-0000-0000-0000000000' || p_worker)::uuid
     where id = (select id from jx where n = p_job);
  end if;
  return v;
end $$;

-- March 2021 (Karachi). Ten jobs are posted in March; J13 is posted at exactly 00:00 on 1 March and J14 one second earlier.
select tests.job('J1', 'c1', '2021-03-02 10:00+05', 'cash_collected');
select tests.job('J2', 'c1', '2021-03-02 11:00+05', 'completed');
select tests.job('J3', 'c1', '2021-03-02 12:00+05', 'completed');
select tests.job('J4', 'c1', '2021-03-03 09:00+05', 'cancelled');
select tests.job('J5', 'c1', '2021-03-03 10:00+05', 'expired');
select tests.job('J6', 'c1', '2021-03-04 10:00+05', 'expired');
select tests.job('J7', 'c1', '2021-03-05 10:00+05', 'disputed');
select tests.job('J8', 'c1', '2021-03-06 10:00+05', 'open');
select tests.job('J9', 'c1', '2021-03-06 11:00+05', 'draft');
select tests.job('J10', 'c1', '2021-03-15 10:00+05', 'in_progress');
select tests.job('J11', 'c1', '2021-02-25 10:00+05', 'completed');
select tests.job('J13', 'c2', '2021-02-28 19:00:00+00', 'open');
select tests.job('J14', 'c1', '2021-02-28 18:59:59+00', 'cancelled');

-- Quotes: first quote 1, 2, 3, 4 and 10 hours after posting for J1 to J5. Accepted job value = 1500+2000+3000+4000+600+700.
select tests.quote('J1', 'b1', 1500, '2021-03-02 11:00+05', 'accepted', '2021-03-02 13:00+05');
select tests.quote('J1', 'b2', 9999, '2021-03-02 12:00+05', 'not_selected', '2021-03-02 13:00+05');
select tests.quote('J2', 'b1', 2000, '2021-03-02 13:00+05', 'accepted', '2021-03-02 15:00+05');
select tests.quote('J3', 'b1', 3000, '2021-03-02 15:00+05', 'accepted', '2021-03-02 17:00+05');
select tests.quote('J4', 'b2', 4000, '2021-03-03 13:00+05', 'accepted', '2021-03-03 15:00+05');
select tests.quote('J5', 'b2', 5000, '2021-03-03 20:00+05', 'expired', null);
select tests.quote('J6', 'b2', 600, '2021-03-04 11:00+05', 'accepted', '2021-03-04 12:00+05');
select tests.quote('J10', 'b2', 700, '2021-03-15 11:00+05', 'accepted', '2021-03-15 12:00+05');
select tests.quote('J11', 'b1', 800, '2021-02-25 11:00+05', 'accepted', '2021-02-25 12:00+05');

-- Visits: J1 on time, J10 three hours late, J6 never started (closed without a visit), J4 cancelled before its visit (not late).
update public.jobs set scheduled_start = '2021-03-05 10:00+05', started_at = '2021-03-05 10:00+05', completed_at = '2021-03-05 12:00+05' where id = (select id from jx where n = 'J1');
update public.jobs set started_at = '2021-03-06 10:00+05', completed_at = '2021-03-06 12:00+05' where id = (select id from jx where n = 'J2');
update public.jobs set started_at = '2021-03-07 10:00+05', completed_at = '2021-03-07 12:00+05' where id = (select id from jx where n = 'J3');
update public.jobs set scheduled_start = '2021-03-12 10:00+05' where id = (select id from jx where n = 'J4');
update public.jobs set scheduled_start = '2021-03-10 10:00+05' where id = (select id from jx where n = 'J6');
update public.jobs set scheduled_start = '2021-03-20 10:00+05', started_at = '2021-03-20 13:00+05' where id = (select id from jx where n = 'J10');
update public.jobs set started_at = '2021-03-03 09:00+05', completed_at = '2021-03-03 11:00+05' where id = (select id from jx where n = 'J11');
-- Only the closing events exist; J1 to J3 and J11 have NO job_events at all (the columns, not the events, are read).
insert into public.job_events (job_id, event_type, created_at) values
  ((select id from jx where n = 'J4'), 'cancelled', '2021-03-04 10:00+05'),
  ((select id from jx where n = 'J5'), 'expired', '2021-03-04 10:00+05'),
  ((select id from jx where n = 'J6'), 'closed_no_visit', '2021-03-14 10:00+05'),
  ((select id from jx where n = 'J14'), 'cancelled_by_staff', '2021-03-15 10:00+05');
insert into public.cash_records (job_id, agreed_amount, worker_amount, worker_recorded_at)
values ((select id from jx where n = 'J1'), 1500, 1500, '2021-03-05 13:00+05');

-- Reviews: J1 5.0 (would hire again), J2 hidden (1.0), J3 (3+4+5)/3 = 4.0 -> average 4.50 over 2 visible reviews.
insert into public.reviews (job_id, resident_id, worker_id, behaviour, completeness, quality, hire_again, created_at, hidden_at, hidden_by, hidden_reason) values
  ((select id from jx where n = 'J1'), 'a7a7a7a7-0000-0000-0000-0000000000c1', 'a7a7a7a7-0000-0000-0000-0000000000b1', 5, 5, 5, true, '2021-03-06 10:00+05', null, null, null),
  ((select id from jx where n = 'J2'), 'a7a7a7a7-0000-0000-0000-0000000000c1', 'a7a7a7a7-0000-0000-0000-0000000000b1', 1, 1, 1, false, '2021-03-07 10:00+05',
   '2021-03-08 10:00+05', 'a7a7a7a7-0000-0000-0000-0000000000a1', 'test'),
  ((select id from jx where n = 'J3'), 'a7a7a7a7-0000-0000-0000-0000000000c1', 'a7a7a7a7-0000-0000-0000-0000000000b1', 3, 4, 5, false, '2021-03-08 10:00+05', null, null, null);

-- Reports: R1 unsafe, filed 8 March, resolved a day later by Staff A; R2 no-show, open; R3 filed in February, resolved 2 March by Staff B.
create temp table rx (n text primary key, id uuid);
with ins as (
  insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text, status, action, created_at, resolved_at) values
    ((select id from jx where n = 'J1'), 'a7a7a7a7-0000-0000-0000-0000000000c1', 'a7a7a7a7-0000-0000-0000-0000000000b1', 'resident', 'unsafe', 'x', 'resolved', 'warning', '2021-03-08 10:00+05', '2021-03-09 10:00+05'),
    ((select id from jx where n = 'J6'), 'a7a7a7a7-0000-0000-0000-0000000000c1', 'a7a7a7a7-0000-0000-0000-0000000000b2', 'resident', 'no_show', 'x', 'new', null, '2021-03-11 10:00+05', null),
    ((select id from jx where n = 'J11'), 'a7a7a7a7-0000-0000-0000-0000000000c1', 'a7a7a7a7-0000-0000-0000-0000000000b1', 'resident', 'other', 'x', 'resolved', 'no_action', '2021-02-20 10:00+05', '2021-03-02 10:00+05')
  returning id, kind)
insert into rx select kind::text, id from ins;
insert into public.audit_log (actor_id, action, table_name, record_id, created_at) values
  ('a7a7a7a7-0000-0000-0000-0000000000a1', 'report_resolved', 'reports', (select id::text from rx where n = 'unsafe'), '2021-03-09 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000a2', 'report_resolved', 'reports', (select id::text from rx where n = 'other'), '2021-03-02 10:00+05');

-- DHA fee: D1 Rs 1,000 accrued 10 March and waived 2 April; D2 Rs 300 accrued 20 March.
insert into public.worker_dues (worker_id, job_id, quote_id, amount, accrued_at, due_at, waived_at, waived_by, waive_reason, waived_amount) values
  ('a7a7a7a7-0000-0000-0000-0000000000b1', (select id from jx where n = 'J1'), null, 1000, '2021-03-10 10:00+05', '2021-03-17 10:00+05',
   '2021-04-02 10:00+05', 'a7a7a7a7-0000-0000-0000-0000000000a1', 'test', 1000),
  ('a7a7a7a7-0000-0000-0000-0000000000b1', (select id from jx where n = 'J2'), null, 300, '2021-03-20 10:00+05', '2021-03-27 10:00+05', null, null, null, null);
-- Payments: P1 sent 31 March 23:00 Karachi, confirmed 1 April (counts in April); P2 pending; P3 rejected 6 March; P4 office cash 7 March.
insert into public.dues_payments (worker_id, amount, method, reference, status, created_by, created_at, decided_by, decided_at) values
  ('a7a7a7a7-0000-0000-0000-0000000000b1', 300, 'jazzcash', 'TX001', 'confirmed', 'a7a7a7a7-0000-0000-0000-0000000000b1', '2021-03-31 23:00+05', 'a7a7a7a7-0000-0000-0000-0000000000a1', '2021-04-01 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b1', 200, 'jazzcash', 'TX002', 'pending', 'a7a7a7a7-0000-0000-0000-0000000000b1', '2021-03-05 10:00+05', null, null),
  ('a7a7a7a7-0000-0000-0000-0000000000b1', 150, 'easypaisa', 'TX003', 'rejected', 'a7a7a7a7-0000-0000-0000-0000000000b1', '2021-03-05 10:00+05', 'a7a7a7a7-0000-0000-0000-0000000000a1', '2021-03-06 10:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b1', 400, 'office_cash', null, 'confirmed', 'a7a7a7a7-0000-0000-0000-0000000000a1', '2021-03-07 10:00+05', 'a7a7a7a7-0000-0000-0000-0000000000a1', '2021-03-07 10:00+05');

-- Verification: b3 submitted 2 March, approved 3 March, rejected 20 March after a reopen, approved again 5 April (first approval
-- counts once, in March, even though b3 is now rejected and suspended). Resident c1 approved 4 March.
insert into public.audit_log (actor_id, action, table_name, record_id, created_at)
values ('a7a7a7a7-0000-0000-0000-0000000000b3', 'submit_for_review', 'profiles', 'a7a7a7a7-0000-0000-0000-0000000000b3', '2021-03-02 12:00+05');
insert into public.verification_decisions (profile_id, decision, reason, checklist, decided_by, decided_at) values
  ('a7a7a7a7-0000-0000-0000-0000000000b3', 'approve', null, '{}', 'a7a7a7a7-0000-0000-0000-0000000000a1', '2021-03-03 12:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b3', 'reject', 'test', '{}', 'a7a7a7a7-0000-0000-0000-0000000000a1', '2021-03-20 12:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000b3', 'approve', null, '{}', 'a7a7a7a7-0000-0000-0000-0000000000a1', '2021-04-05 12:00+05'),
  ('a7a7a7a7-0000-0000-0000-0000000000c1', 'approve', null, '{}', 'a7a7a7a7-0000-0000-0000-0000000000a1', '2021-03-04 12:00+05');
insert into public.cancellation_requests (job_id, requester_id, requester_role, reason_code, status, decided_by, decided_at, created_at)
values ((select id from jx where n = 'J4'), 'a7a7a7a7-0000-0000-0000-0000000000c1', 'resident', 'no_longer_needed', 'approved',
        'a7a7a7a7-0000-0000-0000-0000000000a1', '2021-03-04 10:00+05', '2021-03-03 10:00+05');

-- Rankings, in April 2021: b4 completes 12 jobs, b5 9, b9 (suspended) 12. Ratings (all time, jobs from 2020): b6 5 x 5.0,
-- b7 80 x 5.0 + 20 x 4.0 = 4.8 over 100, b8 2 x 5.0, b9 20 x 5.0.
create function tests.done_jobs(p_worker text, p_n int, p_completed timestamptz) returns void language plpgsql as $$
begin
  insert into public.jobs (resident_id, category_id, phase, lane, title, description, status, posted_at, created_at, accepted_worker_id, started_at, completed_at)
  select 'a7a7a7a7-0000-0000-0000-0000000000c1', 1, 6, 'Lane 4', 'Rank ' || p_worker || ' ' || g, 'Fixture', 'completed', p_completed - interval '1 day',
         p_completed - interval '1 day', ('a7a7a7a7-0000-0000-0000-0000000000' || p_worker)::uuid, p_completed - interval '1 hour', p_completed
    from generate_series(1, p_n) g;
end $$;
create function tests.rated(p_worker text, p_n int, p_score int) returns void language plpgsql as $$
begin
  with j as (
    insert into public.jobs (resident_id, category_id, phase, lane, title, description, status, posted_at, created_at, accepted_worker_id, started_at, completed_at)
    select 'a7a7a7a7-0000-0000-0000-0000000000c1', 1, 6, 'Lane 4', 'Rated ' || p_worker || ' ' || p_score || ' ' || g, 'Fixture', 'reviewed',
           '2020-06-01 10:00+05', '2020-06-01 10:00+05', ('a7a7a7a7-0000-0000-0000-0000000000' || p_worker)::uuid, '2020-06-02 10:00+05', '2020-06-02 12:00+05'
      from generate_series(1, p_n) g
    returning id)
  insert into public.reviews (job_id, resident_id, worker_id, behaviour, completeness, quality, hire_again, created_at)
  select j.id, 'a7a7a7a7-0000-0000-0000-0000000000c1', ('a7a7a7a7-0000-0000-0000-0000000000' || p_worker)::uuid, p_score, p_score, p_score, true, '2020-06-03 10:00+05'
    from j;
end $$;
select tests.done_jobs('b4', 12, '2021-04-10 10:00+05');
select tests.done_jobs('b5', 9, '2021-04-10 10:00+05');
select tests.done_jobs('b9', 12, '2021-04-10 10:00+05');
select tests.rated('b6', 5, 5);
select tests.rated('b7', 80, 5);
select tests.rated('b7', 20, 4);
select tests.rated('b8', 2, 5);
select tests.rated('b9', 20, 5);

-- 1. Who may call --------------------------------------------------------------------------------------------------------
select tests.act('a7a7a7a7-0000-0000-0000-0000000000c1');
select throws_ok($$ select public.admin_analytics('jobs', '30d') $$, '42501', null, 'a resident is refused');
select throws_ok($$ select public.admin_analytics_monthly('2021-03') $$, '42501', null, 'a resident cannot open the monthly report');
select throws_ok($$ select public.admin_analytics_export('jobs', '30d') $$, '42501', null, 'a resident cannot export');
select tests.back();
select tests.act('a7a7a7a7-0000-0000-0000-0000000000b1');
select throws_ok($$ select public.admin_analytics('overview', '30d') $$, '42501', null, 'a worker is refused');
select tests.back();
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a102');
select throws_ok($$ select public.admin_analytics('overview', '30d') $$, '42501', null, 'a password-only admin session is refused');
select tests.back();
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a103');
select throws_ok($$ select public.admin_analytics('overview', '30d') $$, '42501', null, 'an admin verified 49 hours ago is refused (0110)');
select tests.back();
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a104');
select lives_ok($$ select public.admin_analytics('overview', '30d') $$, 'an admin verified 47 hours ago is answered');
select tests.back();
set local role anon;
select throws_ok($$ select public.admin_analytics('overview', '30d') $$, '42501', null, 'anon cannot call it');
reset role;
select ok(not has_function_privilege('authenticated', p.oid, 'execute'), 'helper not callable by app users: ' || p.proname)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'private' and p.proname like 'analytics%';
select ok(p.prosecdef and p.provolatile in ('s', 'v') and array_to_string(p.proconfig, ',') like '%search_path=%', 'definer, fixed search path: ' || p.proname)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname like 'admin_analytics%';

-- 2. The window (Karachi) -------------------------------------------------------------------------------------------------
select is((select day_to from private.analytics_window('today', '2021-03-14 18:59:59+00')), '2021-03-14'::date, '18:59:59 UTC is still 14 March in Karachi');
select is((select day_to from private.analytics_window('today', '2021-03-14 19:00:00+00')), '2021-03-15'::date, '19:00:00 UTC is 15 March in Karachi');
select is((select w_from from private.analytics_window('custom:2021-03-01:2021-03-31', now())), '2021-02-28 19:00:00+00'::timestamptz, 'March starts at Karachi midnight');
select is((select w_to from private.analytics_window('custom:2021-03-01:2021-03-31', now())), '2021-03-31 19:00:00+00'::timestamptz, 'March ends at Karachi midnight (exclusive)');
select is((select array[day_from, day_to] from private.analytics_window('7d', '2021-03-15 05:00+00')), array['2021-03-09', '2021-03-15']::date[], '7 days = today and the 6 days before');
select is((select array[p_from, p_to] from private.analytics_window('7d', '2021-03-15 05:00+00')),
          array['2021-03-02 00:00+05', '2021-03-09 00:00+05']::timestamptz[], 'the previous period has the same length and ends where this one starts');
select is((select array[p_from, p_to] from private.analytics_window('this_month', '2021-03-09 05:00+00')),
          array['2021-02-01 00:00+05', '2021-02-10 00:00+05']::timestamptz[], 'this month (1-9 March) is compared with 1-9 February');
select is((select array[w_from, w_to, p_from, p_to] from private.analytics_window('prev_month', '2021-03-09 05:00+00')),
          array['2021-02-01 00:00+05', '2021-03-01 00:00+05', '2021-01-01 00:00+05', '2021-02-01 00:00+05']::timestamptz[], 'last month is compared with the calendar month before it');
select is((select grain from private.analytics_window('custom:2021-03-01:2021-03-31', now())), 'day', '31 days are shown by day');
select is((select grain from private.analytics_window('custom:2021-03-01:2021-04-01', now())), 'week', '32 days are shown by week');
select is((select grain from private.analytics_window('6m', now())), 'week', '6 months are shown by week');
select is((select grain from private.analytics_window('12m', now())), 'month', '12 months are shown by month');
select is((select grain from private.analytics_window('custom:2020-01-01:2021-12-31', now())), 'month', 'two years (731 days) are allowed, by month');
select throws_ok($$ select * from private.analytics_window('custom:2020-01-01:2022-01-01', now()) $$, '22023', null, 'more than 731 days is refused');
select throws_ok($$ select * from private.analytics_window('custom:2019-12-31:2020-01-10', now()) $$, '22023', null, 'before 2020 is refused');
select throws_ok($$ select * from private.analytics_window('custom:2021-03-10:2021-03-01', now()) $$, '22023', null, 'a start after the end is refused');
select throws_ok($$ select * from private.analytics_window('custom:2021-02-30:2021-03-01', now()) $$, '22023', null, 'an impossible date is refused');
select throws_ok($$ select * from private.analytics_window('forever', now()) $$, '22023', null, 'an unknown period is refused');
select is((select count(*)::int from private.analytics_buckets('2021-03-01 00:00+05', '2021-04-01 00:00+05', 'week')), 5, 'March 2021 touches 5 Monday weeks');
select is((select min(b) from private.analytics_buckets('2021-03-01 00:00+05', '2021-04-01 00:00+05', 'week')), '2021-03-01 00:00'::timestamp, 'weeks start on Monday (1 March 2021 was a Monday)');

-- 3. Medians and percentiles ---------------------------------------------------------------------------------------------
select is(private.analytics_stats(array[3600, 7200, 10800, 14400, 36000]::numeric[]),
          '{"n": 5, "avg": 14400, "p90": 27360, "median": 10800}'::jsonb, '1, 2, 3, 4, 10 hours: median 3 h, 90th percentile 7.6 h, average 4 h');
select is(private.analytics_stats(array[3600, 7200, 10800, 14400]::numeric[]),
          '{"n": 4, "avg": null, "p90": null, "median": null}'::jsonb, 'fewer than 5 values: too few to measure');

-- 4. Jobs, March 2021 ----------------------------------------------------------------------------------------------------
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a101');
create temp table aj as select public.admin_analytics('jobs', 'custom:2021-03-01:2021-03-31') as j;
create temp table af as select public.admin_analytics('jobs', 'custom:2021-02-01:2021-02-28') as j;
select tests.back();
select is((select (j -> 'current' ->> 'posted')::int from aj), 10, 'posted in March = 10 (no draft, J13 at 00:00 counted, J14 one second earlier not)');
select is((select (j -> 'current' ->> 'completed')::int from aj), 4, 'completed in March = 4: the February job completed in March counts, by completed_at, with no events');
select is((select (j -> 'current' ->> 'booked')::int from aj), 6, 'booked in March = 6 accepted quotes decided in March');
select is((select (j -> 'current' ->> 'paid')::int from aj), 1, 'one job paid (cash recorded) in March');
select is((select (j -> 'current' ->> 'cancelled_resident')::int from aj), 1, 'one cancelled by the resident');
select is((select (j -> 'current' ->> 'cancelled_staff')::int from aj), 1, 'one cancelled by staff (a February job, dated by the cancellation)');
select is((select (j -> 'current' ->> 'expired_unbooked')::int from aj), 1, 'expired without a booking is its own number');
select is((select (j -> 'current' ->> 'closed_no_visit')::int from aj), 1, 'closed without a visit is its own number');
select is((select j -> 'current' -> 'cohort' from aj),
          '{"active": 3, "cancelled": 1, "completed": 3, "disputed": 1, "closed_no_visit": 1, "expired_unbooked": 1}'::jsonb,
          'outcome of the March jobs: one bucket each, adding up to 10');
select is((select j -> 'current' -> 'funnel' from aj),
          '{"paid": 1, "booked": 6, "posted": 10, "quoted": 7, "started": 4, "reviewed": 2, "completed": 3}'::jsonb,
          'funnel: a booked job cancelled later still counts as booked; the hidden review on J2 does not count (J1 and J3 do)');
select is((select (j -> 'current' -> 'speed' -> 'first_quote' ->> 'n')::int from aj), 7, 'time to first quote is measured on the 7 quoted jobs');
select is((select (j -> 'previous' ->> 'posted')::int from aj), 2, 'the previous period is the 31 days before 1 March (J11 and J14)');
select is((select (j -> 'current' ->> 'posted')::int from af), 2, 'February: J11 and J14 (one second before March)');
select is((select jsonb_array_length(j -> 'series') from aj), 31, 'every day of March is in the series');
select is((select (j -> 'series' -> 0) from aj), '{"b": "2021-03-01", "posted": 1, "completed": 0, "cancelled": 0}'::jsonb, '1 March: J13 posted at Karachi midnight');
select is((select sum((x ->> 'posted')::int)::int from aj, jsonb_array_elements(j -> 'series') x), 10, 'the series adds up to the posted total');
select is((select (x ->> 'posted')::int from aj, jsonb_array_elements(j -> 'current' -> 'by_phase') x where x ->> 'phase' = '6'), 10, 'all ten are in phase 6');

-- 5. Money ---------------------------------------------------------------------------------------------------------------
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a101');
create temp table mm as select public.admin_analytics('money', 'custom:2021-03-01:2021-03-31') as j;
create temp table ma as select public.admin_analytics('money', 'custom:2021-04-01:2021-04-30') as j;
select tests.back();
select is((select (j -> 'current' ->> 'accepted_value')::int from mm), 11800, 'accepted job value = the accepted quotes only (the not-selected Rs 9,999 is left out)');
select is((select (j -> 'current' ->> 'accepted_value_cancelled')::int from mm), 4000, 'of which later cancelled');
select is((select (j -> 'current' ->> 'completed_value')::int from mm), 7300, 'completed job value, dated by completion');
select is((select array[(j -> 'current' ->> 'fees_accrued')::int, (j -> 'current' ->> 'fees_waived')::int] from mm), array[1300, 0], 'March: Rs 1,300 accrued, nothing waived yet');
select is((select array[(j -> 'current' ->> 'fees_accrued')::int, (j -> 'current' ->> 'fees_waived')::int] from ma), array[0, 1000], 'April: the waiver is counted on its own day; March is not rewritten');
select is((select (j -> 'current' ->> 'fees_collected')::int from mm), 400, 'March collected = office cash only; the pending and the rejected payments are not money');
select is((select (j -> 'current' ->> 'fees_collected')::int from ma), 300, 'sent 31 March 23:00, confirmed 1 April: collected in April');
select is((select j -> 'current' -> 'collected_by_method' from mm), '{"office_cash": 400}'::jsonb, 'collected by method');
select is((select array[(j -> 'current' ->> 'payments_rejected')::int, (j -> 'current' ->> 'payments_rejected_sum')::int] from mm), array[1, 150], 'the rejected payment is its own line');
select ok((select not (j -> 'current' ? 'total') and not (j -> 'current' ? 'fees_total') from mm), 'no reply field adds the fee figures into one number');
select ok((select j -> 'extra' -> 'fees_now' ? 'outstanding' from mm), 'outstanding is shown as of now only, from the dashboard rule');

-- 6. Quality -------------------------------------------------------------------------------------------------------------
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a101');
create temp table qm as select public.admin_analytics('quality', 'custom:2021-03-01:2021-03-31') as j;
select tests.back();
select is((select array[(j -> 'current' ->> 'reviews')::numeric, (j -> 'current' ->> 'rating_avg')::numeric] from qm), array[2, 4.50]::numeric[], 'the hidden review is left out: 2 reviews, average 4.50');
select is((select j -> 'current' -> 'spread' from qm), '{"1": 0, "2": 0, "3": 0, "4": 1, "5": 1}'::jsonb, 'rating spread');
select is((select (j -> 'current' ->> 'hire_again')::int from qm), 1, 'one would hire again');
select is((select array[(j -> 'current' ->> 'reports_filed')::int, (j -> 'current' ->> 'unsafe')::int, (j -> 'current' ->> 'no_show_reports')::int] from qm),
          array[2, 1, 1], 'two reports filed in March: one unsafe, one no-show');
select is((select (j -> 'current' ->> 'reports_resolved')::int from qm), 2, 'resolved in March includes the one filed in February');
select is((select array[(j -> 'current' ->> 'late_started')::int, (j -> 'current' ->> 'never_started')::int] from qm), array[1, 1],
          'late visits: started 3 hours late, and never started; on time and cancelled-before-the-visit are not late');

-- 7. Workers, residents and rankings ---------------------------------------------------------------------------------------
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a101');
create temp table wm as select public.admin_analytics('workers', 'custom:2021-03-01:2021-03-31') as j;
create temp table wa as select public.admin_analytics('workers', 'custom:2021-04-01:2021-04-30') as j;
create temp table rm as select public.admin_analytics('residents', 'custom:2021-03-01:2021-03-31') as j;
select tests.back();
select is((select (j -> 'current' ->> 'workers_approved')::int from wm), 1, 'the first approval counts in March although the worker is now rejected and suspended');
select is((select (j -> 'current' ->> 'workers_approved')::int from wa), 0, 'the re-approval in April is not a new approved worker');
select is((select j -> 'current' -> 'worker_decisions' from wm), '{"reject": 1, "approve": 1, "visit_hq": 0, "ask_for_changes": 0}'::jsonb, 'each decision is counted on its own day');
select is((select (j -> 'current' ->> 'workers_registered')::int from wm), 1, 'one worker registered in March');
select is((select (j -> 'current' ->> 'workers_submitted')::int from wm), 1, 'one application submitted in March');
select is((select array[(j -> 'current' ->> 'posting_residents')::int, (j -> 'current' ->> 'returning_residents')::int] from rm), array[2, 1],
          'two residents posted in March; one of them had posted before (returning)');
select is((select (j -> 'current' ->> 'residents_approved')::int from rm), 1, 'one resident approved in March');
select is((select jsonb_agg(x ->> 'name' order by ord) from wa, jsonb_array_elements(j -> 'extra' -> 'top' -> 'by_jobs') with ordinality as e(x, ord)),
          '["Top Jobs Twelve"]'::jsonb, 'by jobs: 12 is listed, 9 is not (fewer than 10 in all time), the suspended worker is not');
select ok((select not exists (select 1 from jsonb_array_elements(j -> 'extra' -> 'top' -> 'by_rating') x where x ->> 'name' in ('Two Perfect', 'Suspended Star')) from wa),
          'by rating: 2 reviews are too few, and a suspended worker is never listed');
select ok((select (select ord from jsonb_array_elements(j -> 'extra' -> 'top' -> 'by_rating') with ordinality e(x, ord) where x ->> 'name' = 'Hundred Good')
                < (select ord from jsonb_array_elements(j -> 'extra' -> 'top' -> 'by_rating') with ordinality e(x, ord) where x ->> 'name' = 'Five Perfect') from wa),
          '100 reviews at 4.8 rank above 5 reviews at 5.0');
select is((select x ->> 'score' from wa, jsonb_array_elements(j -> 'extra' -> 'top' -> 'by_rating') x where x ->> 'name' = 'Five Perfect'), '4.000', 'weighted score (5 x 5.0 + 10 x 3.5) / 15 = 4.00');
select is((select x ->> 'score' from wa, jsonb_array_elements(j -> 'extra' -> 'top' -> 'by_rating') x where x ->> 'name' = 'Hundred Good'), '4.682', 'weighted score (100 x 4.8 + 35) / 110 = 4.68');
select ok((select jsonb_array_length(j -> 'extra' -> 'coverage') = (select count(*) from public.categories) * (select count(*) from public.service_areas) from wm),
          'coverage has every category and phase');

-- 8. Staff workload ------------------------------------------------------------------------------------------------------
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a101');
create temp table sm as select public.admin_analytics('staff', 'custom:2021-03-01:2021-03-31') as j;
select tests.back();
select is((select jsonb_agg(x ->> 'name' order by ord) from sm, jsonb_array_elements(j -> 'current' -> 'staff') with ordinality as e(x, ord)),
          '["Staff A", "Staff B"]'::jsonb, 'staff are listed by name, never ranked');
select is((select x -> 'counts' from sm, jsonb_array_elements(j -> 'current' -> 'staff') x where x ->> 'name' = 'Staff A'),
          '{"office_cash": 1, "report_resolved": 1, "payment_rejected": 1, "verification_reject": 1, "verification_approve": 2, "cancellation_approved": 1}'::jsonb,
          'Staff A: two approvals, one rejection, one cancellation request, one report, one payment, one office cash');
select is((select x -> 'counts' from sm, jsonb_array_elements(j -> 'current' -> 'staff') x where x ->> 'name' = 'Staff B'), '{"report_resolved": 1}'::jsonb, 'Staff B: one report');
select is((select (j -> 'current' -> 'times' -> 'verification' ->> 'n')::int from sm), 2, 'verification time is measured from the submission (the resident had none)');
select ok((select j -> 'extra' -> 'pending' ? 'payments' from sm), 'pending workload now is included');

-- 9. Monthly report -------------------------------------------------------------------------------------------------------
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a101');
create temp table mr as select public.admin_analytics_monthly('2021-03') as j;
select throws_ok($$ select public.admin_analytics_monthly('2021-13') $$, '22023', null, 'a wrong month is refused');
select throws_ok($$ select public.admin_analytics_monthly('2099-01') $$, '22023', null, 'a future month is refused');
select tests.back();
select is((select j -> 'current' -> 'jobs_posted' from mr), (select j -> 'current' -> 'posted' from aj), 'the report takes jobs posted from the same rule as the Jobs page');
select is((select (j -> 'current' ->> 'completion_rate')::numeric from mr), 30.0, 'completion rate = 3 of the 10 March jobs completed so far');
select is((select (j -> 'current' ->> 'cancellation_rate')::numeric from mr), 10.0, 'cancellation rate = 1 of the 10');
select is((select array[(j -> 'current' ->> 'fees_accrued')::int, (j -> 'current' ->> 'fees_collected')::int] from mr), array[1300, 400], 'fees accrued and collected, apart');
select is((select (j -> 'current' ->> 'rating_avg')::numeric from mr), 4.50, 'average rating');
select is((select (j -> 'previous' ->> 'jobs_posted')::int from mr), 2, 'compared with February');

-- 10. Exports --------------------------------------------------------------------------------------------------------------
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a101');
create temp table ex as
  select k, public.admin_analytics_export(k, 'custom:2021-03-01:2021-03-31') as j
    from unnest(array['jobs', 'workers', 'residents', 'dues', 'payments', 'audit']) k;
select tests.back();
select is((select (j ->> 'count')::int from ex where k = 'jobs'), 10, 'the jobs export holds the 10 March jobs');
select ok(not exists (select 1 from ex, jsonb_array_elements(j -> 'rows') r, jsonb_object_keys(r) key
                       where key ~ '(phone|cnic|email|plot|lane|address|old_data|new_data|otp|token|path|reference|reason|note|text)'),
          'no export has a phone, CNIC, email, plot, lane, address, audit payload, OTP, token, file path, payment reference or free-text (reason, note) column');
select is((select count(*)::int from ex where jsonb_array_length(j -> 'rows') > 0
             and (select array_agg(c order by c) from jsonb_array_elements_text(j -> 'columns') c)
              <> (select array_agg(key order by key) from jsonb_object_keys(j -> 'rows' -> 0) key)), 0,
          'every export names exactly the columns its rows have (the CSV header order)');
select is((select count(*)::int from ex where jsonb_array_length(j -> 'rows') > 0), 6, 'all six exports have rows to compare');
select is((select count(*)::int from public.audit_log where action = 'analytics_exported' and actor_id = 'a7a7a7a7-0000-0000-0000-0000000000a1'), 6,
          'each export wrote exactly one audit row');
select is((select new_data ->> 'rows' from public.audit_log where action = 'analytics_exported' and record_id = 'jobs'
             and actor_id = 'a7a7a7a7-0000-0000-0000-0000000000a1'), '10', 'the audit row has the row count');
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a101');
select lives_ok($$ select public.admin_analytics_export('dues', '30d'), public.admin_analytics_export('dues', '30d'),
                          public.admin_analytics_export('dues', '30d'), public.admin_analytics_export('dues', '30d') $$, 'exports 7 to 10 in the hour are allowed');
select throws_ok($$ select public.admin_analytics_export('dues', '30d') $$, '54000', null, 'the 11th export in an hour is refused');
select throws_ok($$ select public.admin_analytics_export('phones', '30d') $$, '22023', null, 'an unknown export is refused');
select tests.back();
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a2', 'a7a7a7a7-0000-0000-0000-00000000a201');
select lives_ok($$ select public.admin_analytics_export('dues', '30d') $$, 'another admin is not affected by that limit');
select tests.back();
-- 10,001 residents in January 2020: the export stops at 10,000 and says so.
insert into auth.users (id, aud, role) select gen_random_uuid(), 'authenticated', 'authenticated' from generate_series(1, 10001);
insert into public.profiles (id, role, full_name, verification_status, created_at)
select u.id, 'resident', 'Bulk ' || row_number() over (), 'approved', '2020-01-15 10:00+05'
  from auth.users u where u.id not in (select id from public.profiles) and u.email is null and u.phone is null
 limit 10001;
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a2', 'a7a7a7a7-0000-0000-0000-00000000a201');
create temp table big as select public.admin_analytics_export('residents', 'custom:2020-01-01:2020-01-31') as j;
select tests.back();
select is((select array[(j ->> 'count')::int, jsonb_array_length(j -> 'rows')] from big), array[10000, 10000], 'at most 10,000 rows');
select is((select j ->> 'truncated' from big), 'true', 'and the reply says the list was cut');

-- 11. The dashboard counts completion the same way (0112) ------------------------------------------------------------------
select tests.act('a7a7a7a7-0000-0000-0000-0000000000a1', 'a7a7a7a7-0000-0000-0000-00000000a101');
select is((select (public.admin_dashboard('custom:2021-03-01:2021-03-31') -> 'period' ->> 'jobs_completed')::int), 4,
          'the dashboard says 4 completed in March, the same as Analytics, although J1 to J3 have no completed event');
select tests.back();

select * from finish();
rollback;
