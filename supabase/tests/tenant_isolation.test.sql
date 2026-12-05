-- Tenant isolation: a signed-in user can reach only their own data (owner request, 5 Dec 2026: "close all the doors").
--
-- Two residents (A owns the data, B is a stranger), three workers (W1 won A's jobs, W2 is an approved worker in the same
-- category and phase who is NOT on the jobs, W3 is approved but works in another phase). A's two jobs are taken through the
-- real RPCs: job 1 is in progress, job 2 is finished with cash recorded and has a report from A.
--
-- Then every stranger:
--   1. reads every table, view, notification and storage file that holds A's or W1's data: must see nothing;
--   2. calls every RPC that takes an id (a job, a quote, a notification, an address) with A's ids: nothing may change.
-- The owners are checked too (the positive control), so a broken fixture cannot make the strangers' zeros look good.
-- Run as the app roles (authenticated), never as postgres: a test as postgres proves nothing about RLS.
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

-- ---------------------------------------------------------------- fixture
insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'ra@test.dev'),
  ('00000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'rb@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b3', 'authenticated', 'authenticated', 'w3@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Owner Resident', 'ra@test.dev', '+923215550101', 'approved'),
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Stranger Resident', 'rb@test.dev', '+923215550102', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Winner Worker', 'w1@test.dev', '+923001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Stranger Worker', 'w2@test.dev', '+923001110002', 'approved'),
  ('00000000-0000-0000-0000-0000000000b3', 'worker', 'Far Worker', 'w3@test.dev', '+923001110003', 'approved');
insert into public.worker_details (profile_id) select id from public.profiles where role = 'worker' and id::text like '00000000-0000-0000-0000-0000000000b%';
insert into public.worker_categories (worker_id, category_id) select id, 1 from public.profiles where role = 'worker' and id::text like '00000000-0000-0000-0000-0000000000b%';
insert into public.worker_areas (worker_id, phase) values
  ('00000000-0000-0000-0000-0000000000b1', 6), ('00000000-0000-0000-0000-0000000000b2', 6), ('00000000-0000-0000-0000-0000000000b3', 3);
insert into public.addresses (id, resident_id, label, phase, lane, plot_no, floor, is_default)
values ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000a1', 'Home', 6, 'Lane 7', '118-C', 'Ground', true);
insert into public.jobs (id, resident_id, category_id, address_id, phase, lane, title, description, urgency, status, posted_at) values
  ('00000000-0000-0000-0000-00000000c001', '00000000-0000-0000-0000-0000000000a1', 1, '00000000-0000-0000-0000-0000000000d1', 6, 'Lane 7', 'TI in progress', 'private words one', 'asap', 'open', now() - interval '1 hour'),
  ('00000000-0000-0000-0000-00000000c002', '00000000-0000-0000-0000-0000000000a1', 1, '00000000-0000-0000-0000-0000000000d1', 6, 'Lane 7', 'TI finished', 'private words two', 'asap', 'open', now() - interval '1 hour');
insert into public.job_private (job_id, plot_no, floor, resident_phone) select id, '118-C', 'Ground', '+923215550101' from public.jobs where title like 'TI %';
insert into public.job_photos (job_id, storage_path, sort) values
  ('00000000-0000-0000-0000-00000000c001', '00000000-0000-0000-0000-0000000000a1/p1.jpg', 0);
insert into storage.objects (bucket_id, name, owner) values
  ('job-media', '00000000-0000-0000-0000-0000000000a1/p1.jpg', '00000000-0000-0000-0000-0000000000a1'),
  ('identity', '00000000-0000-0000-0000-0000000000b1/cnic.jpg', '00000000-0000-0000-0000-0000000000b1'),
  ('report-media', '00000000-0000-0000-0000-0000000000a1/r1.jpg', '00000000-0000-0000-0000-0000000000a1'),
  ('worker-media', '00000000-0000-0000-0000-0000000000b1/avatar.jpg', '00000000-0000-0000-0000-0000000000b1');

-- W1 wins both jobs through the real RPCs, A accepts
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.express_interest('00000000-0000-0000-0000-00000000c001');
select public.submit_quote('00000000-0000-0000-0000-00000000c001', 3200, now() + interval '2 hours', now() + interval '4 hours');
select public.express_interest('00000000-0000-0000-0000-00000000c002');
select public.submit_quote('00000000-0000-0000-0000-00000000c002', 1000, now() + interval '2 hours', now() + interval '4 hours');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.accept_quote((select id from public.quotes where worker_id = '00000000-0000-0000-0000-0000000000b1' and job_id = '00000000-0000-0000-0000-00000000c001'));
select public.accept_quote((select id from public.quotes where worker_id = '00000000-0000-0000-0000-0000000000b1' and job_id = '00000000-0000-0000-0000-00000000c002'));
-- job 1 starts; job 2 is done and its cash recorded; A reports on job 2
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.start_job('00000000-0000-0000-0000-00000000c002');
select public.complete_job('00000000-0000-0000-0000-00000000c002');
select public.record_cash_worker('00000000-0000-0000-0000-00000000c002', 1000);
select public.start_job('00000000-0000-0000-0000-00000000c001');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.file_report('00000000-0000-0000-0000-00000000c002', 'other', 'private report text');
select tests.back();

create temp table fx as select
  (select id from public.quotes where job_id = '00000000-0000-0000-0000-00000000c001') as q1,
  (select id from public.quotes where job_id = '00000000-0000-0000-0000-00000000c002') as q2,
  array(select id from public.notifications where user_id in ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1')) as notes;
grant select on fx to authenticated;

-- ---------------------------------------------------------------- helpers (run as whoever is acting)
-- A comma list of every place where this user can see A's or W1's data. Empty for a stranger.
create function tests.visible() returns text language plpgsql as $$
declare
  j text := $j$('00000000-0000-0000-0000-00000000c001','00000000-0000-0000-0000-00000000c002')$j$;
  u text := $u$('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1')$u$;
  q record; n bigint; found text[] := '{}';
begin
  for q in select * from (values
    ('jobs', 'select count(*) from public.jobs where id in ' || j),
    ('resident_jobs', 'select count(*) from public.resident_jobs where id in ' || j),
    ('worker_jobs', 'select count(*) from public.worker_jobs where id in ' || j),
    ('worker_feed', 'select count(*) from public.worker_feed where id in ' || j),
    ('job_private', 'select count(*) from public.job_private where job_id in ' || j),
    ('job_photos', 'select count(*) from public.job_photos where job_id in ' || j),
    ('job_events', 'select count(*) from public.job_events where job_id in ' || j),
    ('job_views', 'select count(*) from public.job_views where job_id in ' || j),
    ('job_interests', 'select count(*) from public.job_interests where job_id in ' || j),
    ('quotes', 'select count(*) from public.quotes where job_id in ' || j),
    ('resident_quotes', 'select count(*) from public.resident_quotes where job_id in ' || j),
    ('cash_records', 'select count(*) from public.cash_records where job_id in ' || j),
    ('cancellation_requests', 'select count(*) from public.cancellation_requests where job_id in ' || j),
    ('reports', 'select count(*) from public.reports where job_id in ' || j),
    ('report_photos', 'select count(*) from public.report_photos'),
    ('report_notes', 'select count(*) from public.report_notes'),
    ('report_calls', 'select count(*) from public.report_calls'),
    ('reviews', 'select count(*) from public.reviews where job_id in ' || j),
    ('notifications', 'select count(*) from public.notifications where user_id in ' || u),
    ('profiles', 'select count(*) from public.profiles where id in ' || u),
    ('addresses', 'select count(*) from public.addresses where resident_id = ''00000000-0000-0000-0000-0000000000a1'''),
    ('worker_details', 'select count(*) from public.worker_details where profile_id = ''00000000-0000-0000-0000-0000000000b1'''),
    ('worker_categories', 'select count(*) from public.worker_categories where worker_id = ''00000000-0000-0000-0000-0000000000b1'''),
    ('worker_areas', 'select count(*) from public.worker_areas where worker_id = ''00000000-0000-0000-0000-0000000000b1'''),
    ('worker_references', 'select count(*) from public.worker_references where worker_id = ''00000000-0000-0000-0000-0000000000b1'''),
    ('verification_documents', 'select count(*) from public.verification_documents where profile_id in ' || u),
    ('verification_decisions', 'select count(*) from public.verification_decisions where profile_id in ' || u),
    ('audit_log', 'select count(*) from public.audit_log'),
    ('staff_invites', 'select count(*) from public.staff_invites'),
    ('storage job-media', 'select count(*) from storage.objects where bucket_id = ''job-media'' and name like ''00000000-0000-0000-0000-0000000000a1/%'''),
    ('storage identity', 'select count(*) from storage.objects where bucket_id = ''identity'''),
    ('storage report-media', 'select count(*) from storage.objects where bucket_id = ''report-media'''),
    ('storage worker-media', 'select count(*) from storage.objects where bucket_id = ''worker-media'' and name like ''00000000-0000-0000-0000-0000000000b1/%''')
  ) as t(name, sql) loop
    execute q.sql into n;
    if n > 0 then found := found || q.name; end if;
  end loop;
  return array_to_string(found, ',');
end $$;
grant execute on function tests.visible() to authenticated;

-- Runs one statement and swallows any refusal: the test then checks that nothing changed.
-- Every outcome is written down: an attack that failed because it was MALFORMED (wrong column, wrong signature, missing
-- required column) proves nothing, so the test fails on those instead of counting them as refusals.
create temp table attempts (who text, sql text, outcome text);
grant insert, select on attempts to authenticated;
create function tests.try(p_sql text) returns void language plpgsql as $$
begin
  execute p_sql;
  insert into attempts values (current_setting('request.jwt.claims', true)::json ->> 'sub', p_sql, 'ran');
exception when others then
  insert into attempts values (current_setting('request.jwt.claims', true)::json ->> 'sub', p_sql, sqlstate);
end $$;
grant execute on function tests.try(text) to authenticated;

-- Every RPC that takes an id, called with A's ids by a stranger.
create function tests.attack(p_worker boolean) returns void language plpgsql as $$
declare
  a record;
  c1 text := '''00000000-0000-0000-0000-00000000c001''';
  c2 text := '''00000000-0000-0000-0000-00000000c002''';
  d1 text := '''00000000-0000-0000-0000-0000000000d1''';
  s text;
begin
  select * into a from fx;
  foreach s in array array[
    -- direct table writes (the API allows them unless a grant or policy stops them)
    'update public.jobs set title = ''hacked'', status = ''completed''',
    'update public.jobs set accepted_worker_id = auth.uid()',
    'update public.quotes set total = 1, labour = 1',
    'update public.addresses set label = ''hacked''',
    'update public.job_private set resident_phone = ''hacked''',
    'update public.notifications set read_at = now()',
    'update public.cash_records set worker_amount = 1',
    'update public.reviews set comment = ''hacked''',
    'update public.reports set status = ''resolved''',
    'update public.worker_details set rating_avg = 5, jobs_done = 999, available_today = false',
    'update public.worker_categories set category_id = 2',
    'update public.worker_areas set phase = 1',
    'update public.profiles set full_name = ''hacked''',
    'update public.profiles set verification_status = ''approved'', account_status = ''active''',
    'update public.profiles set role = ''worker''',
    'update public.profiles set role = ''resident''',
    'update public.app_settings set value = ''0''::jsonb',
    'update public.categories set name = ''hacked''',
    'update public.service_areas set active = false',
    'delete from public.jobs', 'delete from public.quotes', 'delete from public.addresses', 'delete from public.notifications',
    'delete from public.cash_records', 'delete from public.reviews', 'delete from public.reports', 'delete from public.audit_log',
    'delete from public.profiles', 'delete from public.job_photos',
    'insert into public.audit_log (action) values (''hacked'')',
    'insert into public.app_settings (key, value) values (''hacked'', ''1''::jsonb)',
    'insert into public.cash_records (job_id, worker_amount) values (''00000000-0000-0000-0000-00000000c001'', 1)',
    'insert into public.notifications (user_id, type) values (''00000000-0000-0000-0000-0000000000a1'', ''hacked'')',
    'update storage.objects set name = name || ''x'' where bucket_id in (''job-media'', ''identity'', ''report-media'', ''worker-media'')',
    'delete from storage.objects where bucket_id in (''job-media'', ''identity'', ''report-media'', ''worker-media'')',
    format('select public.update_job(%s, ''hacked'', ''hacked'', ''asap'')', c1),
    format('select public.cancel_job(%s, ''hacked'')', c1),
    format('select public.cancel_job(%s, ''hacked'')', c2),
    format('select public.post_job(%s)', c1),
    format('select public.delete_draft(%s)', c1),
    format('select public.replace_worker(%s, ''hacked'')', c1),
    format('select public.accept_quote(%L)', a.q1),
    format('select public.reject_quote(%L, ''hacked'')', a.q1),
    format('select public.withdraw_quote(%L)', a.q1),
    format('select public.revise_quote(%L, 1)', a.q1),
    format('select public.set_busy_eta(%L, 30)', a.q1),
    format('select public.request_another_time(%L, now() + interval ''1 day'', now() + interval ''2 days'')', a.q1),
    format('select public.start_job(%s)', c1),
    format('select public.complete_job(%s)', c1),
    format('select public.record_cash_worker(%s, 1)', c1),
    format('select public.record_cash_worker(%s, 1)', c2),
    format('select public.confirm_cash_resident(%s, 1)', c2),
    format('select public.attach_material_bill(%s, ''00000000-0000-0000-0000-0000000000a1/p1.jpg'')', c1),
    format('select public.request_cancellation(%s, ''other'', ''hacked'')', c1),
    format('select public.file_report(%s, ''other'', ''hacked'')', c1),
    format('select public.file_report(%s, ''other'', ''hacked'')', c2),
    format('select public.submit_review(%s, 1::smallint, 1::smallint, 1::smallint, false, ''hacked'')', c2),
    format('select public.express_interest(%s)', c1),
    format('select public.withdraw_interest(%s)', c1),
    format('select public.accept_job(%s, 1, 0)', c1),
    format('select public.submit_quote(%s, 1, now() + interval ''1 hour'', now() + interval ''2 hours'')', c1),
    format('select public.record_job_view(%s)', c1),
    format('select public.mark_notifications_read(%L::uuid[])', a.notes),
    format('select public.upsert_address(%s, ''hacked'', 6::smallint, ''hacked'', ''hacked'', ''hacked'', false)', d1)
  ] loop
    perform tests.try(s);
  end loop;
end $$;
grant execute on function tests.attack(boolean) to authenticated;

-- A fingerprint of everything an attack could touch (taken as postgres).
create function tests.fingerprint() returns text language sql security definer as $$
  select md5(concat_ws('|',
    (select jsonb_agg(to_jsonb(j) order by j.id)::text from public.jobs j where j.title like 'TI %'),
    (select jsonb_agg(to_jsonb(q) order by q.id)::text from public.quotes q),
    (select jsonb_agg(to_jsonb(p) order by p.job_id)::text from public.job_private p),
    (select jsonb_agg(to_jsonb(a) order by a.id)::text from public.addresses a),
    (select jsonb_agg(to_jsonb(n) order by n.id)::text from public.notifications n),
    (select count(*)::text from public.job_events), (select count(*)::text from public.job_views),
    (select count(*)::text from public.job_interests), (select count(*)::text from public.reports),
    (select count(*)::text from public.cash_records), (select count(*)::text from public.cancellation_requests),
    (select count(*)::text from public.reviews), (select count(*)::text from public.audit_log),
    (select jsonb_agg(to_jsonb(r) order by r.id)::text from public.reports r),
    (select jsonb_agg(to_jsonb(p) order by p.id)::text from public.profiles p),
    (select jsonb_agg(to_jsonb(w) order by w.profile_id)::text from public.worker_details w),
    (select jsonb_agg(to_jsonb(c) order by c.worker_id, c.category_id)::text from public.worker_categories c),
    (select jsonb_agg(to_jsonb(a) order by a.worker_id, a.phase)::text from public.worker_areas a),
    (select jsonb_agg(to_jsonb(s) order by s.key)::text from public.app_settings s),
    (select jsonb_agg(to_jsonb(c) order by c.id)::text from public.categories c),
    (select jsonb_agg(to_jsonb(a) order by a.phase)::text from public.service_areas a),
    (select jsonb_agg(to_jsonb(c) order by c.job_id)::text from public.cash_records c),
    (select jsonb_agg(to_jsonb(r) order by r.id)::text from public.reviews r),
    (select jsonb_agg(o.bucket_id || '/' || o.name order by o.bucket_id, o.name)::text from storage.objects o where o.bucket_id in ('job-media', 'identity', 'report-media', 'worker-media'))
  ))
$$;

-- ---------------------------------------------------------------- 1. the owners see their data (positive control)
select tests.act('00000000-0000-0000-0000-0000000000a1');
select ok(tests.visible() like '%jobs%' and tests.visible() like '%job_private%' and tests.visible() like '%addresses%' and tests.visible() like '%quotes%',
  'control: resident A sees their own jobs, private details, address and quotes');
select ok(tests.visible() like '%storage job-media%', 'control: resident A sees their own job photo file');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select ok(tests.visible() like '%worker_jobs%' and tests.visible() like '%job_private%' and tests.visible() like '%quotes%',
  'control: the winning worker sees the jobs and the private details of the jobs they won');
select ok(tests.visible() like '%worker_details%', 'control: a worker sees their own details');
select tests.back();
select ok((select count(*) from public.jobs where status = 'in_progress') = 1 and (select count(*) from public.jobs where status = 'cash_collected') = 1,
  'control: job 1 is in progress and job 2 is closed with cash recorded');

-- ---------------------------------------------------------------- 2. strangers read nothing
select tests.act('00000000-0000-0000-0000-0000000000a2');
select is(tests.visible(), '', 'resident B (a stranger) sees no row, view or file of A or of the winning worker');
select is((select count(*) from public.app_settings where key in ('dha_fee_percent', 'dha_fee_min', 'dues_due_days', 'dues_pay_to')), 0::bigint,
  'resident B cannot read the DHA fee settings');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.visible(), '', 'worker W2 (approved, same category and phase, not on the jobs) sees nothing of A or W1');
select tests.act('00000000-0000-0000-0000-0000000000b3');
select is(tests.visible(), '', 'worker W3 (another phase) sees nothing of A or W1');
select tests.back();

-- ---------------------------------------------------------------- 3. read helpers refuse strangers
select tests.act('00000000-0000-0000-0000-0000000000a2');
select is(public.can_view_job('00000000-0000-0000-0000-00000000c001'), false, 'can_view_job: resident B no');
select is(public.is_job_owner('00000000-0000-0000-0000-00000000c001'), false, 'is_job_owner: resident B no');
select throws_ok($$select public.my_job_fee('00000000-0000-0000-0000-00000000c001')$$, '42501', null, 'my_job_fee: a resident is refused');
select throws_ok($$select public.worker_public_profile('00000000-0000-0000-0000-0000000000b1')$$, null, 'worker not found', 'worker_public_profile: only a worker who quoted MY job');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(public.can_view_job('00000000-0000-0000-0000-00000000c001'), false, 'can_view_job: worker W2 no');
select is(public.is_accepted_worker('00000000-0000-0000-0000-00000000c001'), false, 'is_accepted_worker: worker W2 no');
select is(public.my_job_fee('00000000-0000-0000-0000-00000000c001'), null, 'my_job_fee: worker W2 gets nothing for a job that is not theirs');
select throws_ok($$select public.worker_public_profile('00000000-0000-0000-0000-0000000000b1')$$, null, null, 'worker_public_profile: a worker is refused');
select tests.back();

-- ---------------------------------------------------------------- 4. strangers try every write with A's ids: nothing changes
create temp table fp as select tests.fingerprint() as before;
select tests.act('00000000-0000-0000-0000-0000000000a2');
select tests.attack(false);
select tests.act('00000000-0000-0000-0000-0000000000b2');
select tests.attack(true);
select tests.act('00000000-0000-0000-0000-0000000000b3');
select tests.attack(true);
select tests.back();
select is((select count(*) from attempts), 3 * 64::bigint, 'every stranger tried every attack');
select is((select string_agg(distinct left(sql, 70) || ' => ' || outcome, E'\n') from attempts where outcome in ('42703', '42P01', '42883', '42601', '22P02', '42804', '23502', '42702', '42725')),
  null, 'no attack was malformed (a wrong column or signature would make it prove nothing)');
select ok((select count(*) from attempts where outcome = '42501') > 30, 'most direct writes are refused by privilege (42501), not by luck');
select is(tests.fingerprint(), (select before from fp),
  'after every id-taking RPC was tried by resident B, worker W2 and worker W3, no job, quote, address, notification, event, report, cash or review row has changed');
select is((select status::text from public.jobs where id = '00000000-0000-0000-0000-00000000c001'), 'in_progress', 'job 1 is still in progress');
select is((select accepted_worker_id from public.jobs where id = '00000000-0000-0000-0000-00000000c001'), '00000000-0000-0000-0000-0000000000b1'::uuid, 'and still locked to W1');
select is((select title from public.jobs where id = '00000000-0000-0000-0000-00000000c001'), 'TI in progress', 'and its title was not edited');
select is((select label from public.addresses where id = '00000000-0000-0000-0000-0000000000d1'), 'Home', 'A''s address was not edited');

-- ---------------------------------------------------------------- 5. every admin_* function refuses a resident and a worker
-- Calls each one with typed NULLs. Only 42501 ("not available") counts as a refusal; the two sign-in helpers answer
-- 'not_admin' to anyone and are checked on their own. A new admin function that forgets is_admin() shows up here by name.
create function tests.admin_doors() returns text language plpgsql as $$
declare f record; n int := 0; open_ text[] := '{}'; v text;
begin
  for f in
    select p.proname, p.proargtypes::oid[] as types
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and p.proname like 'admin\_%' and p.prokind = 'f'
      and has_function_privilege('authenticated', p.oid, 'execute')
      and p.proname not in ('admin_session_status', 'admin_step_up_status')
  loop
    n := n + 1;
    begin
      execute format('select public.%I(%s)', f.proname,
        coalesce((select string_agg('null::' || format_type(t, null), ', ') from unnest(f.types) t), ''));
      open_ := open_ || f.proname;
    exception when others then
      if sqlstate <> '42501' then open_ := open_ || (f.proname || ':' || sqlstate); end if;
    end;
  end loop;
  return n || '|' || array_to_string(open_, ',');
end $$;
grant execute on function tests.admin_doors() to authenticated;

select tests.act('00000000-0000-0000-0000-0000000000a2');
select is((select split_part(tests.admin_doors(), '|', 2)), '', 'every admin_* function refuses resident B');
select ok((select split_part(tests.admin_doors(), '|', 1)::int) > 50, 'and the sweep really covered the admin functions (more than 50)');
select is(public.admin_session_status()::text, 'not_admin', 'admin_session_status tells a resident only "not_admin"');
select is(public.admin_step_up_status()::text, 'not_admin', 'admin_step_up_status tells a resident only "not_admin"');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select split_part(tests.admin_doors(), '|', 2)), '', 'every admin_* function refuses worker W2');
select is(public.admin_session_status()::text, 'not_admin', 'admin_session_status tells a worker only "not_admin"');
select tests.back();

-- the owners still work after the attack (it did not lock the real users out)
select tests.act('00000000-0000-0000-0000-0000000000a1');
select ok(tests.visible() like '%jobs%', 'control: resident A still sees their jobs after the attack');
select tests.back();

select * from finish();
rollback;
