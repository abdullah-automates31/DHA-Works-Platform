-- Migrations 0140 and 0144: deleting unused files. OFF by default; never a file in use, one that was unused for less than 48 hours, an evidence bucket or a
-- replaced bill; at most 50 a run; every deletion in the audit log. The Storage API is played by a delete with storage.allow_delete_query (what the API itself uses).
begin;
select no_plan();

create schema tests;
insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000140a1', 'authenticated', 'authenticated', 'clean-r@test.dev'),
  ('00000000-0000-0000-0000-0000000140b1', 'authenticated', 'authenticated', 'clean-w@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status, avatar_path) values
  ('00000000-0000-0000-0000-0000000140a1', 'resident', 'Clean Resident', 'clean-r@test.dev', '03009140001', 'approved', '00000000-0000-0000-0000-0000000140a1/avatar-1.jpg'),
  ('00000000-0000-0000-0000-0000000140b1', 'worker', 'Clean Worker', 'clean-w@test.dev', '03009140002', 'approved', '00000000-0000-0000-0000-0000000140b1/avatar-1.jpg');

-- 1. Access: the three public functions are for the Edge Function (service_role) only, the rest for nobody
select ok(not has_function_privilege(r, f, 'execute'), r || ' cannot run ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['public.storage_cleanup_claim(integer)', 'public.storage_cleanup_settle()', 'public.storage_cleanup_secret_matches(text)',
                    'private.storage_cleanup_enabled()', 'private.storage_cleanup_candidates()', 'private.storage_cleanup_kick()', 'private.storage_note_unused()']) f;
select ok(has_function_privilege('service_role', f, 'execute'), 'service_role can run ' || f)
  from unnest(array['public.storage_cleanup_claim(integer)', 'public.storage_cleanup_settle()', 'public.storage_cleanup_secret_matches(text)']) f;
select ok(not has_table_privilege(r, t, 'SELECT, INSERT, UPDATE, DELETE'), r || ' cannot touch ' || t)
  from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['private.storage_cleanup_claims', 'private.storage_kept_files', 'private.storage_unused_files']) t;
select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) from (values ('00000000-0000-0000-0000-0000000140a1')) v(u);
set local role authenticated;
select throws_ok('select * from public.storage_cleanup_claim(50)', '42501', null, 'a resident is refused');
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000140b1', 'role', 'authenticated')::text, true);
select throws_ok('select * from public.storage_cleanup_claim(50)', '42501', null, 'a worker is refused');
select throws_ok('select public.storage_cleanup_settle()', '42501', null, 'also for the second step');
reset role;
set local role anon;
select throws_ok('select * from public.storage_cleanup_claim(50)', '42501', null, 'anon is refused');
reset role;
select set_config('request.jwt.claims', '', true);

-- 2. The files
create function tests.put(p_bucket text, p_name text, p_ago interval) returns void language sql as $$
  insert into storage.objects (bucket_id, name, created_at, updated_at, metadata) values (p_bucket, p_name, now() - p_ago, now() - p_ago, '{"size": 1000}');
$$;
-- the Edge Function: claim, delete through the "API", settle
create function tests.run() returns jsonb language plpgsql as $$
begin
  create temp table if not exists claimed (bucket_id text, name text);
  truncate claimed;
  insert into claimed select * from public.storage_cleanup_claim(50);
  perform set_config('storage.allow_delete_query', 'true', true);
  delete from storage.objects o using claimed c where o.bucket_id = c.bucket_id and o.name = c.name;
  perform set_config('storage.allow_delete_query', 'false', true);
  return public.storage_cleanup_settle();
end $$;
-- n days pass, with the nightly note each day (now() stands still in a test, so the notes move back instead)
create function tests.days(n integer) returns void language plpgsql as $$
begin
  for i in 1..n loop
    perform private.storage_note_unused();
    update private.storage_unused_files set first_seen = first_seen - interval '24 hours', last_seen = last_seen - interval '24 hours' where true;
  end loop;
  perform private.storage_note_unused();
end $$;
create function tests.due(p_name text) returns bigint language sql stable as $$ select count(*) from private.storage_cleanup_candidates() c where c.name = p_name $$;

create temp table kept (bucket text, name text, why text);
insert into kept values
  ('worker-media', '00000000-0000-0000-0000-0000000140a1/avatar-1.jpg', 'a customer photo in use'),
  ('worker-media', '00000000-0000-0000-0000-0000000140b1/avatar-1.jpg', 'a worker photo in use'),
  ('worker-media', '00000000-0000-0000-0000-0000000140b1/voice-1.m4a', 'a voice introduction in use'),
  ('job-media', '00000000-0000-0000-0000-0000000140a1/photo-1.jpg', 'a job photo'),
  ('job-media', '00000000-0000-0000-0000-0000000140a1/voice-1.m4a', 'a job voice note'),
  ('job-media', '00000000-0000-0000-0000-0000000140b1/bill-quote-2.jpg', 'the bill filed on a quote'),
  ('job-media', '00000000-0000-0000-0000-0000000140b1/bill-quote-1.jpg', 'the bill it replaced (evidence)'),
  ('job-media', '00000000-0000-0000-0000-0000000140b1/bill-job.jpg', 'the bill filed on a job'),
  ('dues-proof', '00000000-0000-0000-0000-0000000140b1/dues/pay-1.jpg', 'a payment screenshot in use');
select tests.put(bucket, name, '30 days') from kept;
insert into kept values
  ('job-media', '00000000-0000-0000-0000-0000000140b1/bill-old-times.jpg', 'an unused bill stored before replaced bills were recorded, restored 3 days ago'),
  ('identity', '00000000-0000-0000-0000-0000000140b1/cnic-lost.jpg', 'an unused identity file'),
  ('report-media', '00000000-0000-0000-0000-0000000140b1/report-lost.jpg', 'an unused report photo'),
  ('job-media', '00000000-0000-0000-0000-0000000140a1/photo-47h.jpg', 'an unused photo 47 hours old'),
  ('dues-proof', '00000000-0000-0000-0000-0000000140b1/dues/new.jpg', 'an unused screenshot of a minute ago');
select tests.put('job-media', '00000000-0000-0000-0000-0000000140b1/bill-old-times.jpg', '3 days');
insert into private.storage_kept_files (path, reason) values ('00000000-0000-0000-0000-0000000140b1/bill-old-times.jpg', 'unused bill stored before 0144');  -- as 0144 did
select tests.put('identity', '00000000-0000-0000-0000-0000000140b1/cnic-lost.jpg', '90 days');
select tests.put('report-media', '00000000-0000-0000-0000-0000000140b1/report-lost.jpg', '90 days');
select tests.put('job-media', '00000000-0000-0000-0000-0000000140a1/photo-47h.jpg', '47 hours');
select tests.put('dues-proof', '00000000-0000-0000-0000-0000000140b1/dues/new.jpg', '1 minute');

insert into public.worker_details (profile_id, voice_intro_path) values ('00000000-0000-0000-0000-0000000140b1', '00000000-0000-0000-0000-0000000140b1/voice-1.m4a')
  on conflict (profile_id) do update set voice_intro_path = excluded.voice_intro_path;
insert into public.jobs (id, resident_id, category_id, title, description, phase, lane, status, voice_note_path, material_bill_path)
  select '00000000-0000-0000-0000-000000014001', '00000000-0000-0000-0000-0000000140a1', min(id), 'Clean job', 'x', 5, 'Lane 1', 'completed',
         '00000000-0000-0000-0000-0000000140a1/voice-1.m4a', '00000000-0000-0000-0000-0000000140b1/bill-job.jpg' from public.categories;
insert into public.job_photos (job_id, storage_path) values ('00000000-0000-0000-0000-000000014001', '00000000-0000-0000-0000-0000000140a1/photo-1.jpg');
insert into public.quotes (job_id, worker_id, labour, materials, visit_start, visit_end, material_bill_path) values
  ('00000000-0000-0000-0000-000000014001', '00000000-0000-0000-0000-0000000140b1', 1000, 500, now(), now() + interval '1 hour', '00000000-0000-0000-0000-0000000140b1/bill-quote-1.jpg');
update public.quotes set material_bill_path = '00000000-0000-0000-0000-0000000140b1/bill-quote-2.jpg' where job_id = '00000000-0000-0000-0000-000000014001';
insert into public.dues_payments (worker_id, created_by, amount, method, reference, proof_path) values
  ('00000000-0000-0000-0000-0000000140b1', '00000000-0000-0000-0000-0000000140b1', 100, 'jazzcash', 'CLEAN140', '00000000-0000-0000-0000-0000000140b1/dues/pay-1.jpg');

-- 57 unused files older than 48 hours
select tests.put('job-media', '00000000-0000-0000-0000-0000000140a1/lost-' || g || '.jpg', make_interval(hours => 49 + g)) from generate_series(1, 40) g;
select tests.put('dues-proof', '00000000-0000-0000-0000-0000000140b1/dues/lost-' || g || '.jpg', make_interval(hours => 200 + g)) from generate_series(1, 10) g;
select tests.put('worker-media', '00000000-0000-0000-0000-0000000140b1/avatar-lost-' || g || '.jpg', make_interval(hours => 300 + g)) from generate_series(1, 6) g;
select tests.put('job-media', '00000000-0000-0000-0000-0000000140b1/bill-lost.jpg', '20 days');
create function tests.files() returns bigint language sql stable as $$ select count(*) from storage.objects where name like '00000000-0000-0000-0000-0000000140%' $$;
create function tests.logged() returns bigint language sql stable as $$ select count(*) from public.audit_log where action = 'storage_orphan_deleted' and record_id like '%0000000140%' $$;
select is(tests.files(), 71::bigint, '71 files: 14 to keep, 57 unused and old');

-- 3. OFF (the default): nothing happens
select is((select value from public.app_settings where key = 'storage_orphan_cleanup_enabled'), 'false'::jsonb, 'the switch is OFF by default');
select is(tests.run(), '{"deleted": 0, "not_deleted": 0}'::jsonb, 'OFF: a run deletes nothing');
select is(private.storage_cleanup_kick(), false, 'OFF: the nightly job calls nobody');
select is((select count(*) from private.storage_unused_files where name like '%0000000140%'), 59::bigint, 'OFF: it does write down what is unused (57, and two bills that stay)');
update public.app_settings set value = '"true"' where key = 'storage_orphan_cleanup_enabled';
select is((select count(*) from public.storage_cleanup_claim(50)), 0::bigint, 'the text "true" is not a yes');
delete from public.app_settings where key = 'storage_orphan_cleanup_enabled';
select is((select count(*) from public.storage_cleanup_claim(50)), 0::bigint, 'a missing setting is OFF');
select is(array[tests.files(), tests.logged()], array[71, 0]::bigint[], 'every file is still there and nothing was logged');

-- 4. ON
insert into public.app_settings (key, value) values ('storage_orphan_cleanup_enabled', 'true');
-- 4a. The 48 hours count from the moment a file is found unused, not from its upload
select is((select count(*) from public.storage_cleanup_claim(50)), 0::bigint, 'the first night deletes nothing, however old the files are');
select tests.days(1);
select is((select count(*) from public.storage_cleanup_claim(50)), 0::bigint, 'one day later still nothing');
select tests.put('job-media', '00000000-0000-0000-0000-0000000140a1/photo-2.jpg', '30 days');
insert into public.job_photos (job_id, storage_path, sort) values ('00000000-0000-0000-0000-000000014001', '00000000-0000-0000-0000-0000000140a1/photo-2.jpg', 1);
select tests.days(1);
delete from public.job_photos where storage_path like '%0000000140a1/photo-2.jpg';
select private.storage_note_unused();
select is(tests.due('00000000-0000-0000-0000-0000000140a1/photo-2.jpg'), 0::bigint, 'a 30 day old photo taken off its job today is not deleted tonight');
select is(tests.due('00000000-0000-0000-0000-0000000140a1/lost-1.jpg'), 1::bigint, '(one that was unused for two days is)');
select tests.days(1);
select is(tests.due('00000000-0000-0000-0000-0000000140a1/photo-2.jpg'), 0::bigint, 'nor tomorrow');
insert into public.job_photos (job_id, storage_path, sort) values ('00000000-0000-0000-0000-000000014001', '00000000-0000-0000-0000-0000000140a1/photo-2.jpg', 1);
select tests.days(1);
delete from public.job_photos where storage_path like '%0000000140a1/photo-2.jpg';
select tests.days(1);
select is(tests.due('00000000-0000-0000-0000-0000000140a1/photo-2.jpg'), 0::bigint, 'used again in between: the count starts again');
select tests.days(1);
select is(tests.due('00000000-0000-0000-0000-0000000140a1/photo-2.jpg'), 1::bigint, 'after two whole days unused it may go');
update private.storage_unused_files set last_seen = now() - interval '37 hours' where true;
select is((select count(*) from private.storage_cleanup_candidates()), 0::bigint, 'when the nights stopped, old notes are worth nothing');
select private.storage_note_unused();
select is((select count(*) from private.storage_cleanup_candidates()), 0::bigint, 'and the count starts again');
select set_config('storage.allow_delete_query', 'true', true);
delete from storage.objects where name like '%0000000140a1/photo-2.jpg';
select set_config('storage.allow_delete_query', 'false', true);
select tests.days(2);
select is((select count(*) from private.storage_unused_files where name like '%0000000140a1/photo-2.jpg'), 0::bigint, 'a file that is gone has no note');
-- 4b. The run
select is(private.storage_cleanup_kick(), false, 'ON without the Vault entries: the nightly job still calls nobody');
select is((select count(*) from public.storage_cleanup_claim(100000)), 50::bigint, 'never more than 50 files, whatever is asked');
select is(public.storage_cleanup_settle(), '{"deleted": 0, "not_deleted": 50}'::jsonb, 'files the API did not delete are released and not logged as deleted');
select is(tests.logged(), 0::bigint, '(nothing logged)');
select is(tests.run() ->> 'deleted', '50', 'the first run deletes 50');
select is(array[tests.files(), tests.logged()], array[21, 50]::bigint[], '50 files gone, 50 audit rows');
-- the function dies after deleting: the next run records it
create temp table lost as select * from public.storage_cleanup_claim(50);
select is((select count(*) from lost), 7::bigint, 'the second run gets the last 7');
select tests.put('dues-proof', '00000000-0000-0000-0000-0000000140b1/dues/late.jpg', '9 days');
select tests.days(2);
select is((select count(*) from public.storage_cleanup_claim(50)), 0::bigint, 'a run at the same time gets nothing');
select is((select count(*) from private.storage_cleanup_claims), 7::bigint, 'and leaves the claims of the first alone');
select set_config('storage.allow_delete_query', 'true', true);
delete from storage.objects o using lost l where o.bucket_id = l.bucket_id and o.name = l.name;
select set_config('storage.allow_delete_query', 'false', true);
update public.app_settings set value = 'false' where key = 'storage_orphan_cleanup_enabled';
update private.storage_cleanup_claims set claimed_at = now() - interval '11 minutes' where true;
select is((select count(*) from public.storage_cleanup_claim(50)), 0::bigint, 'switched off in the meantime: nothing new');
select is(tests.logged(), 57::bigint, 'and the deletions of the run that died are in the audit log');
update public.app_settings set value = 'true' where key = 'storage_orphan_cleanup_enabled';
select is(tests.run(), '{"deleted": 1, "not_deleted": 0}'::jsonb, 'the next run takes the late one');
select is(tests.run(), '{"deleted": 0, "not_deleted": 0}'::jsonb, 'nothing is left to delete');
select is((select count(*) from public.audit_log where action = 'storage_orphan_deleted' and record_id like '%0000000140%' and (old_data ->> 'unused_since')::timestamptz <= now() - interval '48 hours'), 58::bigint, 'every audit row says since when the file was unused');

-- 5. What is left is exactly what must stay
select is((select count(*) from storage.objects o where o.bucket_id = k.bucket and o.name = k.name), 1::bigint, 'kept: ' || k.why) from kept k;
select is(tests.files(), 14::bigint, 'and nothing else');
select is((select jsonb_build_object('table', table_name, 'actor', actor_id, 'bucket', old_data ->> 'bucket', 'path', old_data ->> 'path', 'kind', old_data ->> 'kind')
             from public.audit_log where action = 'storage_orphan_deleted' and record_id = 'job-media/00000000-0000-0000-0000-0000000140b1/bill-lost.jpg'),
  '{"table": "storage.objects", "actor": null, "bucket": "job-media", "path": "00000000-0000-0000-0000-0000000140b1/bill-lost.jpg", "kind": "bill"}'::jsonb, 'the audit row names the file');

-- 6. The shared secret and the schedule
select is(public.storage_cleanup_secret_matches(s), false, 'no secret is set: refused') from unnest(array[null, '', 'x']) s;
select ok(exists (select 1 from cron.job where jobname = 'dw-storage-cleanup'), 'the nightly job exists');

select * from finish();
rollback;
