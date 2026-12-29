-- 29 Dec 2026 audit: no job for a past day and a daily posting limit; rating days count from the cash record; the same office
-- cash is not recorded twice; an old page cannot overwrite a newer document result. The calls are made as the app role.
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
  ('00000000-0000-0000-0000-0000000149a1', 'authenticated', 'authenticated', 'fx-admin@test.dev'),
  ('00000000-0000-0000-0000-0000000149b1', 'authenticated', 'authenticated', 'fx-w1@test.dev'),
  ('00000000-0000-0000-0000-0000000149b2', 'authenticated', 'authenticated', 'fx-w2@test.dev'),
  ('00000000-0000-0000-0000-0000000149c1', 'authenticated', 'authenticated', 'fx-res@test.dev');
insert into public.profiles (id, role, full_name, email, phone, cnic, verification_status, verification_updated_at) values
  ('00000000-0000-0000-0000-0000000149a1', 'admin', 'Staff Fix', 'fx-admin@test.dev', '+923009991491', null, 'approved', null),
  ('00000000-0000-0000-0000-0000000149b1', 'worker', 'Working Worker', 'fx-w1@test.dev', '+923217771491', '42101-9991491-1', 'approved', now()),
  ('00000000-0000-0000-0000-0000000149b2', 'worker', 'Pending Worker', 'fx-w2@test.dev', '+923217771492', '42101-9991492-1', 'pending', now() - interval '2 hours'),
  ('00000000-0000-0000-0000-0000000149c1', 'resident', 'Fix Resident', 'fx-res@test.dev', '+923337771493', '42101-9991493-1', 'approved', now());
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000149b1'), ('00000000-0000-0000-0000-0000000149b2');
insert into public.worker_categories (worker_id, category_id) values ('00000000-0000-0000-0000-0000000149b1', 1), ('00000000-0000-0000-0000-0000000149b2', 1);
insert into public.worker_areas (worker_id, phase) values ('00000000-0000-0000-0000-0000000149b1', 6), ('00000000-0000-0000-0000-0000000149b2', 6);
insert into public.addresses (id, resident_id, label, phase, lane, plot_no, floor, is_default)
  values ('00000000-0000-0000-0000-0000000149d1', '00000000-0000-0000-0000-0000000149c1', 'Home', 6, 'Lane 7', '118-C', 'Ground', true);
insert into public.verification_documents (profile_id, doc_type, storage_path, uploaded_at)
  values ('00000000-0000-0000-0000-0000000149b2', 'cnic_front', '00000000-0000-0000-0000-0000000149b2/cnic_front.jpg', now() - interval '3 hours');
insert into auth.sessions (id, user_id) values ('00000000-0000-0000-0000-000001490a11', '00000000-0000-0000-0000-0000000149a1');
insert into public.admin_verified_sessions (session_id, user_id) values ('00000000-0000-0000-0000-000001490a11', '00000000-0000-0000-0000-0000000149a1');
create function tests.staff() returns void language sql as $$ select tests.act('00000000-0000-0000-0000-0000000149a1', '00000000-0000-0000-0000-000001490a11') $$;
create function tests.resident() returns void language sql as $$ select tests.act('00000000-0000-0000-0000-0000000149c1') $$;
grant execute on function tests.staff(), tests.resident() to authenticated;

-- Drafts ready to post, each with one photo.
create function tests.draft(p_n int, p_day date) returns uuid language plpgsql as $$
declare v uuid := ('00000000-0000-0000-0000-0000014900' || lpad(p_n::text, 2, '0'))::uuid;
begin
  insert into public.jobs (id, resident_id, category_id, address_id, phase, lane, title, description, urgency, preferred_date, status)
  values (v, '00000000-0000-0000-0000-0000000149c1', 1, '00000000-0000-0000-0000-0000000149d1', 6, 'Lane 7', 'FX job ' || p_n,
          'the tap in the kitchen is leaking', 'scheduled', p_day, 'draft');
  insert into public.job_photos (job_id, storage_path, sort) values (v, '00000000-0000-0000-0000-0000000149c1/' || p_n || '.jpg', 0);
  return v;
end $$;
create temp table today as select (now() at time zone 'Asia/Karachi')::date as d;
select tests.draft(1, d - 1), tests.draft(2, d), tests.draft(3, d + 1), tests.draft(4, d + 1) from today;
insert into public.app_settings (key, value) values ('post_job_daily_limit', '2') on conflict (key) do update set value = excluded.value;

-- 1. Posting -----------------------------------------------------------------------------------------------------------------
select tests.resident();
select throws_ok($$select public.post_job('00000000-0000-0000-0000-000001490001')$$, 'P0001', 'choose today or a later day', 'yesterday is refused');
select lives_ok($$select public.post_job('00000000-0000-0000-0000-000001490002')$$, 'today is accepted');
select lives_ok($$select public.post_job('00000000-0000-0000-0000-000001490003')$$, 'a second post within the limit');
select throws_ok($$select public.post_job('00000000-0000-0000-0000-000001490004')$$, 'P0001',
  'you have posted 2 jobs in the last 24 hours: please try again tomorrow', 'the daily limit stops the next one');
select tests.back();
update public.app_settings set value = '0' where key = 'post_job_daily_limit';
select tests.resident();
select lives_ok($$select public.post_job('00000000-0000-0000-0000-000001490004')$$, 'a limit of 0 means no limit');
select tests.back();

-- 2. Rating days ---------------------------------------------------------------------------------------------------------------
insert into public.jobs (id, resident_id, category_id, address_id, phase, lane, title, description, urgency, status, posted_at, accepted_worker_id, completed_at)
  select ('00000000-0000-0000-0000-00000149e00' || n)::uuid, '00000000-0000-0000-0000-0000000149c1', 1, '00000000-0000-0000-0000-0000000149d1', 6, 'Lane 7',
         'FX paid ' || n, 'a finished job', 'asap', 'cash_collected', now() - interval '30 days', '00000000-0000-0000-0000-0000000149b1', now() - interval '20 days'
    from generate_series(1, 2) n;
insert into public.cash_records (job_id, agreed_amount, worker_amount, worker_recorded_at) values
  ('00000000-0000-0000-0000-00000149e001', 1000, 1000, now() - interval '1 day'),
  ('00000000-0000-0000-0000-00000149e002', 1000, 1000, now() - interval '10 days');
select tests.resident();
select lives_ok($$select public.submit_review('00000000-0000-0000-0000-00000149e001', 5::smallint, 5::smallint, 5::smallint, true)$$,
  'completed 20 days ago but cash recorded yesterday: can still be rated');
select throws_ok($$select public.submit_review('00000000-0000-0000-0000-00000149e002', 5::smallint, 5::smallint, 5::smallint, true)$$, 'P0001',
  'the rating period for this job has ended', 'cash recorded 10 days ago: the period is over');
select tests.back();

-- 3. Office cash ---------------------------------------------------------------------------------------------------------------
select tests.staff();
select lives_ok($$select public.admin_dues_record_payment('00000000-0000-0000-0000-0000000149b1', 500, 'office_cash')$$, 'first office cash');
select throws_ok($$select public.admin_dues_record_payment('00000000-0000-0000-0000-0000000149b1', 500, 'office_cash')$$, 'P0001',
  'the same cash amount was already recorded today: enter a receipt number to record it again', 'the same again is refused');
select lives_ok($$select public.admin_dues_record_payment('00000000-0000-0000-0000-0000000149b1', 500, 'office_cash', 'R-149')$$, 'with a receipt number it is accepted');
select lives_ok($$select public.admin_dues_record_payment('00000000-0000-0000-0000-0000000149b1', 600, 'office_cash')$$, 'another amount is accepted');

-- 4. Document result --------------------------------------------------------------------------------------------------------------
select lives_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-0000000149b2', 'cnic_front', 'invalid', 'blurred picture', null, 'none')$$,
  'a page that showed no result saves');
select throws_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-0000000149b2', 'cnic_front', 'verified', null, null, 'none')$$, 'P0001',
  'someone else checked this document while this page was open: reload the page', 'a page that still shows no result is refused');
select lives_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-0000000149b2', 'cnic_front', 'verified', null, null, 'invalid')$$,
  'a page that shows the current result can change it');
select lives_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-0000000149b2', 'cnic_front', 'invalid', 'wrong card')$$,
  'an older page that sends nothing still works');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000149b1');
select throws_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-0000000149b2', 'cnic_front', 'verified', null, null, 'none')$$,
  '42501', 'not available', 'a worker cannot check documents');
select tests.back();
select ok(not has_function_privilege('anon', 'public.admin_verification_review_document(uuid,public.document_type,text,text,timestamptz,text)', 'execute'), 'anon cannot run it');

select * from finish();
rollback;
