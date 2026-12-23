-- Migration 0145: who may read a job's files, events, flags and the customer's contact details. Every check runs as the app role.
begin;
select no_plan();

create schema tests;
grant usage on schema tests to authenticated;
create function tests.act(p_uid uuid, p_session uuid default null) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated', 'session_id', coalesce(p_session, p_uid))::text, true);
  execute 'set local role authenticated';
end $$;
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
create function tests.sees(p_name text) returns boolean language sql as $$
  select exists (select 1 from storage.objects o where o.bucket_id = 'job-media' and o.name = p_name);
$$;
create function tests.events(p_job uuid) returns text language sql as $$
  select coalesce(string_agg(distinct e.event_type, ',' order by e.event_type), '') from public.job_events e where e.job_id = p_job;
$$;
grant execute on function tests.act(uuid, uuid), tests.back(), tests.sees(text), tests.events(uuid) to authenticated;

-- a1, a2 residents; b1, b2 approved workers; b3 a worker of another trade; c1 staff with a verified session
insert into auth.users (id, aud, role, email)
select ('00000000-0000-0000-0000-0000000000' || n)::uuid, 'authenticated', 'authenticated', n || '@test.dev' from unnest(array['a1', 'a2', 'b1', 'b2', 'b3', 'c1']) n;
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida One', 'a1@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Rida Two', 'a2@test.dev', '03001110002', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'b1@test.dev', '03003330001', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Bilal Two', 'b2@test.dev', '03003330002', 'approved'),
  ('00000000-0000-0000-0000-0000000000b3', 'worker', 'Kamran Three', 'b3@test.dev', '03003330003', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff A', 'c1@test.dev', '03009990009', 'approved');
insert into public.worker_details (profile_id) select id from public.profiles where role = 'worker';
insert into public.worker_categories (worker_id, category_id) select id, case when full_name like 'Kamran%' then 2 else 1 end from public.profiles where role = 'worker';
insert into public.worker_areas (worker_id, phase) select id, 6 from public.profiles where role = 'worker';
insert into auth.sessions (id, user_id) values ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');
insert into public.admin_verified_sessions (session_id, user_id) values ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

create function tests.job(p_n text, p_accept boolean) returns uuid language plpgsql as $$
declare
  v_job uuid;
  v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home' || p_n, 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, 'Privacy job ' || p_n, 'Needs fixing today', 'asap'::public.job_urgency, null, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/photo' || p_n || '.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  if p_accept then
    perform tests.act('00000000-0000-0000-0000-0000000000b1');
    perform public.accept_job(v_job, 3000, p_visit_start => now() + interval '3 days');
    perform tests.act('00000000-0000-0000-0000-0000000000a1');
    perform public.accept_quote((select id from public.resident_quotes where job_id = v_job));
    perform tests.back();
  end if;
  return v_job;
end $$;
create temp table t as select tests.job('1', true) as j1, tests.job('2', true) as j2, tests.job('3', false) as j3;
grant select on t to authenticated;
insert into storage.objects (bucket_id, name, owner_id) values
  ('job-media', '00000000-0000-0000-0000-0000000000a1/photo1.jpg', '00000000-0000-0000-0000-0000000000a1'),
  ('job-media', '00000000-0000-0000-0000-0000000000a1/photo3.jpg', '00000000-0000-0000-0000-0000000000a1'),
  ('job-media', '00000000-0000-0000-0000-0000000000a1/voice1.m4a', '00000000-0000-0000-0000-0000000000a1'),
  ('job-media', '00000000-0000-0000-0000-0000000000a1/loose.jpg', '00000000-0000-0000-0000-0000000000a1'),
  ('job-media', '00000000-0000-0000-0000-0000000000b1/bill1.jpg', '00000000-0000-0000-0000-0000000000b1'),
  ('job-media', '00000000-0000-0000-0000-0000000000b1/quotebill.jpg', '00000000-0000-0000-0000-0000000000b1');
update public.jobs set voice_note_path = '00000000-0000-0000-0000-0000000000a1/voice1.m4a',
                       material_bill_path = '00000000-0000-0000-0000-0000000000b1/bill1.jpg' where id = (select j1 from t);
update public.quotes set material_bill_path = '00000000-0000-0000-0000-0000000000b1/quotebill.jpg' where job_id = (select j1 from t);

-- 1. Files --------------------------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.sees('00000000-0000-0000-0000-0000000000a1/photo1.jpg'), true, 'the worker on the job sees its photo');
select is(tests.sees('00000000-0000-0000-0000-0000000000a1/voice1.m4a'), true, 'and its voice note');
select is(tests.sees('00000000-0000-0000-0000-0000000000b1/bill1.jpg'), true, 'and the bill in the own folder');
select is(tests.sees('00000000-0000-0000-0000-0000000000a1/photo3.jpg'), true, 'and the photo of an open job of the own trade and phase');
select is(tests.sees('00000000-0000-0000-0000-0000000000a1/loose.jpg'), false, 'but not a file no job points at');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.sees('00000000-0000-0000-0000-0000000000a1/photo1.jpg'), false, 'another worker does not see the photo of a job that is taken');
select is(tests.sees('00000000-0000-0000-0000-0000000000a1/voice1.m4a'), false, 'nor its voice note');
select is(tests.sees('00000000-0000-0000-0000-0000000000b1/bill1.jpg'), false, 'nor a colleague''s bill');
select is(tests.sees('00000000-0000-0000-0000-0000000000a1/photo3.jpg'), true, 'but the photo of an open job, yes');
select tests.act('00000000-0000-0000-0000-0000000000b3');
select is(tests.sees('00000000-0000-0000-0000-0000000000a1/photo3.jpg'), false, 'a worker of another trade does not see the open job''s photo');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is(tests.sees('00000000-0000-0000-0000-0000000000a1/loose.jpg'), true, 'the customer sees the own folder');
select is(tests.sees('00000000-0000-0000-0000-0000000000b1/bill1.jpg'), true, 'and the bill of the own job');
select is(tests.sees('00000000-0000-0000-0000-0000000000b1/quotebill.jpg'), true, 'and the bill of a quote on the own job');
select tests.act('00000000-0000-0000-0000-0000000000a2');
select is((select count(*) from storage.objects where bucket_id = 'job-media'), 0::bigint, 'another customer sees none of these files');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is((select count(*) from storage.objects where bucket_id = 'job-media' and name like '00000000-0000-0000-0000-0000000000%'), 6::bigint, 'staff see all of them');
select tests.back();
select is((select count(*)::int from pg_indexes where schemaname = 'public' and indexname in ('job_photos_storage_path_idx', 'jobs_voice_note_path_idx')), 2, 'the path has an index on both tables');
select ok((select pg_get_expr(polqual, polrelid) !~ 'job_photos|quotes' from pg_policy where polname = 'job_media_read'), 'the rule itself reads no whole table: it asks can_read_job_media for one path');
select is(has_function_privilege('anon', 'public.can_read_job_media(text)', 'execute'), false, 'a signed-out caller cannot ask');

-- 2. Reports, flags and reasons -----------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.file_report((select j1 from t), 'unsafe', 'The worker shouted at me');
select ok(tests.events((select j1 from t)) like '%report_filed%', 'the customer sees the event of the own report');
select is((select under_review_reason from public.resident_jobs where id = (select j1 from t)), null, 'the staff flag is not in the customer''s list');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select ok(tests.events((select j1 from t)) not like '%report%', 'the worker does not see that a report was filed');
select ok(tests.events((select j1 from t)) like '%scheduled%', 'but still sees the normal events');
select is((select under_review_reason from public.worker_jobs where id = (select j1 from t)), null, 'the flag is not in the worker''s list');
select throws_ok($$select under_review_reason from public.jobs$$, '42501', null, 'nor readable on the table');
select throws_ok($$select cancel_reason from public.jobs$$, '42501', null, 'nor the staff''s cancellation text');
select lives_ok($$select id, status, scheduled_start from public.jobs$$, 'the other columns of the own jobs stay readable');
select public.file_report((select j1 from t), 'other', 'The customer was rude to me');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select count(*) from public.job_events where job_id = (select j1 from t) and event_type = 'report_filed'), 1::bigint, 'the customer does not see the worker''s report either');
select public.request_cancellation((select j1 from t), 'safety_concern', 'I am afraid of this worker');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select ok(tests.events((select j1 from t)) not like '%cancellation_requested%', 'the event with the reason of the request is hidden from the other person');
select is((select cancellation_pending from public.worker_jobs where id = (select j1 from t)), true, 'the worker still sees that a request waits');
select is((select requester_role::text || ' ' || status::text from public.cancellation_requests where job_id = (select j1 from t)), 'resident pending', 'and who asked');
select throws_ok($$select reason_code from public.cancellation_requests$$, '42501', null, 'but not why');
select throws_ok($$select details from public.cancellation_requests$$, '42501', null, 'nor the customer''s own words');
select throws_ok($$select reject_reason from public.quotes$$, '42501', null, 'nor why a customer rejected a quote');
select tests.back();
insert into public.job_events (job_id, event_type) values ((select j1 from t), 'zz_new_kind');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select ok(tests.events((select j1 from t)) not like '%zz_new_kind%', 'an event type nobody decided about is hidden from the worker');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select ok(tests.events((select j1 from t)) not like '%zz_new_kind%', 'and from the customer');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select ok(tests.events((select j1 from t)) like '%report_filed%' and tests.events((select j1 from t)) like '%zz_new_kind%', 'staff see every event');
select is(public.admin_job_detail((select j1 from t)) -> 'job' ->> 'under_review_reason', 'report_unsafe', 'and the flag on the job page');
select tests.back();
update public.jobs set under_review_reason = 'worker_suspended' where id = (select j2 from t);
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select under_review_reason from public.resident_jobs where id = (select j2 from t)), 'worker_suspended', 'a flag that is not a report is shown as before');
select tests.back();

-- 3. The customer's phone, plot and floor ---------------------------------------------------------------------------------------------------
create function tests.contact(p_job uuid) returns text language sql as $$
  select concat_ws('|', w.resident_name, w.resident_phone, w.plot_no, w.floor, (select count(*) from public.job_private jp where jp.job_id = p_job))
    from public.worker_jobs w where w.id = p_job;
$$;
grant execute on function tests.contact(uuid) to authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.contact((select j2 from t)), 'Rida One|03001110001|12-C|2nd|1', 'a worker with an accepted job sees name, phone, plot and floor');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select count(*) from public.job_private), 0::bigint, 'another worker sees no contact details');
select tests.back();
update public.jobs set status = 'completed', started_at = now() - interval '7 days', completed_at = now() - interval '6 days 23 hours' where id = (select j2 from t);
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.contact((select j2 from t)), 'Rida One|03001110001|12-C|2nd|1', 'still there on the last of the 7 days');
select tests.back();
update public.jobs set completed_at = now() - interval '7 days 1 minute' where id = (select j2 from t);
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.contact((select j2 from t)), 'Rida One|0', 'after 7 days only the name is left, in the list and on the table');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select count(*) from public.job_private where job_id = (select j2 from t)), 1::bigint, 'the customer keeps reading the own details');
select tests.back();
insert into public.app_settings (key, value) values ('worker_contact_days', '30');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.contact((select j2 from t)), 'Rida One|03001110001|12-C|2nd|1', 'the number of days is a setting');
select tests.back();
update public.app_settings set value = '-5' where key = 'worker_contact_days';
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.contact((select j2 from t)), 'Rida One|0', 'a wrong setting hides, it never shows more');
select tests.back();
delete from public.app_settings where key = 'worker_contact_days';
select tests.act('00000000-0000-0000-0000-0000000000b1');
select ok(tests.contact((select j1 from t)) like '%03001110001%', 'the running job shows the phone');
select tests.back();
update public.profiles set account_status = 'suspended', suspension_reason = 'test' where id = '00000000-0000-0000-0000-0000000000b1';
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.contact((select j1 from t)), 'Rida One|0', 'a suspended worker sees no contact details, also of a running job');
select tests.back();
update public.profiles set account_status = 'active', suspension_reason = null where id = '00000000-0000-0000-0000-0000000000b1';
select tests.act('00000000-0000-0000-0000-0000000000b1');
select ok(tests.contact((select j1 from t)) like '%03001110001%', 'and sees them again when active');
select tests.back();
update public.jobs set status = 'expired' where id = (select j1 from t);
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.contact((select j1 from t)), 'Rida One|0', 'a job closed without a visit shows none');
select tests.back();

select * from finish();
rollback;
