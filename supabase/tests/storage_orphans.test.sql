-- Migration 0137: the dry run of unused files. A file anything points at, a recent file and an evidence bucket are never listed.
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

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000137a1', 'authenticated', 'authenticated', 'orph-r@test.dev'),
  ('00000000-0000-0000-0000-0000000137b1', 'authenticated', 'authenticated', 'orph-w@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status, avatar_path) values
  ('00000000-0000-0000-0000-0000000137a1', 'resident', 'Orphan Resident', 'orph-r@test.dev', '03009137001', 'approved', '00000000-0000-0000-0000-0000000137a1/avatar-1.jpg'),
  ('00000000-0000-0000-0000-0000000137b1', 'worker', 'Orphan Worker', 'orph-w@test.dev', '03009137002', 'approved', '00000000-0000-0000-0000-0000000137b1/avatar-1.jpg');

-- 1. Nobody but the database owner can run it
select is(has_function_privilege(r, f, 'execute'), false, r || ' cannot run ' || f)
  from unnest(array['anon', 'authenticated', 'service_role']) r,
       unnest(array['private.storage_path_refs()', 'private.storage_orphans(interval)', 'private.storage_orphan_report(integer)']) f;

-- 2. Every column that holds a file path is known to storage_path_refs. A new one fails here until it is added there AND to this list.
select set_eq(
  $$select c.table_name || '.' || c.column_name from information_schema.columns c
      join information_schema.tables t using (table_schema, table_name)
     where c.table_schema = 'public' and t.table_type = 'BASE TABLE' and c.column_name ~ '(^|_)(path|file|attachment)s?(_|$)'$$,
  array['jobs.voice_note_path', 'jobs.material_bill_path', 'job_photos.storage_path', 'quotes.material_bill_path', 'dues_payments.proof_path',
        'profiles.avatar_path', 'worker_details.voice_intro_path', 'verification_documents.storage_path', 'worker_requests.storage_path',
        'report_photos.storage_path'],
  'every column that holds a file path is covered');
select is((select count(*) from unnest(array['voice_note_path', 'material_bill_path', 'proof_path', 'avatar_path', 'voice_intro_path',
                                             'public.job_photos', 'public.quotes', 'public.verification_documents', 'public.worker_requests', 'public.report_photos']) w
            where position(w in pg_get_functiondef('private.storage_path_refs()'::regprocedure)) = 0), 0::bigint, 'and really read by it');

-- 3. Files in use, all 90 days old. The rows that point at them are written without the app functions (triggers and foreign keys off here only).
create function tests.put(p_bucket text, p_name text, p_ago interval, p_bytes integer default 1000) returns void language sql as $$
  insert into storage.objects (bucket_id, name, created_at, updated_at, metadata)
  values (p_bucket, p_name, now() - p_ago, now() - p_ago, jsonb_build_object('size', p_bytes));
$$;
create temp table used (bucket text, name text);
insert into used values
  ('worker-media', '00000000-0000-0000-0000-0000000137a1/avatar-1.jpg'),
  ('worker-media', '00000000-0000-0000-0000-0000000137b1/avatar-1.jpg'),
  ('worker-media', '00000000-0000-0000-0000-0000000137b1/voice-1.m4a'),
  ('worker-media', '00000000-0000-0000-0000-0000000137b1/profile_photo-1.jpg'),
  ('worker-media', '00000000-0000-0000-0000-0000000137b1/update-profile_photo-1.jpg'),
  ('job-media', '00000000-0000-0000-0000-0000000137a1/photo-1.jpg'),
  ('job-media', '00000000-0000-0000-0000-0000000137a1/voice-1.m4a'),
  ('job-media', '00000000-0000-0000-0000-0000000137b1/bill-quote.jpg'),
  ('job-media', '00000000-0000-0000-0000-0000000137b1/bill-job.jpg'),
  ('dues-proof', '00000000-0000-0000-0000-0000000137b1/dues/pay-1.jpg');
select tests.put(bucket, name, '90 days') from used;

set local session_replication_role = replica;
insert into public.worker_details (profile_id, voice_intro_path) values ('00000000-0000-0000-0000-0000000137b1', '00000000-0000-0000-0000-0000000137b1/voice-1.m4a')
  on conflict (profile_id) do update set voice_intro_path = excluded.voice_intro_path;
insert into public.verification_documents (profile_id, doc_type, storage_path) values
  ('00000000-0000-0000-0000-0000000137b1', 'profile_photo', '00000000-0000-0000-0000-0000000137b1/profile_photo-1.jpg');
insert into public.worker_requests (worker_id, kind, doc_type, storage_path, subject) values
  ('00000000-0000-0000-0000-0000000137b1', 'document', 'profile_photo', '00000000-0000-0000-0000-0000000137b1/update-profile_photo-1.jpg', 'profile_photo');
insert into public.jobs (id, resident_id, category_id, title, description, phase, lane, status, voice_note_path, material_bill_path)
  select '00000000-0000-0000-0000-000000013701', '00000000-0000-0000-0000-0000000137a1', min(id), 'Orphan job', 'x', 5, 'Lane 1', 'completed',
         '00000000-0000-0000-0000-0000000137a1/voice-1.m4a', '00000000-0000-0000-0000-0000000137b1/bill-job.jpg' from public.categories;
insert into public.job_photos (job_id, storage_path) values
  ('00000000-0000-0000-0000-000000013701', '00000000-0000-0000-0000-0000000137a1/photo-1.jpg');
insert into public.quotes (job_id, worker_id, labour, materials, visit_start, visit_end, material_bill_path) values
  ('00000000-0000-0000-0000-000000013701', '00000000-0000-0000-0000-0000000137b1', 1000, 500, now(), now() + interval '1 hour', '00000000-0000-0000-0000-0000000137b1/bill-quote.jpg');
insert into public.dues_payments (worker_id, created_by, amount, method, reference, proof_path) values
  ('00000000-0000-0000-0000-0000000137b1', '00000000-0000-0000-0000-0000000137b1', 100, 'jazzcash', 'ORPH137', '00000000-0000-0000-0000-0000000137b1/dues/pay-1.jpg');
set local session_replication_role = origin;

select is((select count(*) from private.storage_orphans() o join used u on u.bucket = o.bucket_id and u.name = o.name), 0::bigint,
  'no file in use is ever listed: photos, voice notes, filed bills, payment screenshots, replacement documents');

-- 4. Really unused files, recent files and the evidence buckets
select tests.put('job-media', '00000000-0000-0000-0000-0000000137b1/bill-lost.jpg', '3 days', 500);
select tests.put('job-media', '00000000-0000-0000-0000-0000000137a1/photo-lost.jpg', '49 hours');
select tests.put('dues-proof', '00000000-0000-0000-0000-0000000137b1/dues/lost.jpg', '3 days');
select tests.put('worker-media', '00000000-0000-0000-0000-0000000137b1/avatar-lost.jpg', '3 days');
select tests.put('job-media', '00000000-0000-0000-0000-0000000137b1/bill-new.jpg', '47 hours');
select tests.put('dues-proof', '00000000-0000-0000-0000-0000000137b1/dues/new.jpg', '1 minute');
select tests.put('identity', '00000000-0000-0000-0000-0000000137b1/cnic-lost.jpg', '90 days');
select tests.put('report-media', '00000000-0000-0000-0000-0000000137b1/report-lost.jpg', '90 days');

create temp table found as select * from private.storage_orphans() where name like '00000000-0000-0000-0000-0000000137%';
select set_eq($$select name || ' ' || kind from found$$, array[
  '00000000-0000-0000-0000-0000000137b1/bill-lost.jpg bill',
  '00000000-0000-0000-0000-0000000137a1/photo-lost.jpg job_file',
  '00000000-0000-0000-0000-0000000137b1/dues/lost.jpg dues_proof',
  '00000000-0000-0000-0000-0000000137b1/avatar-lost.jpg profile_media'], 'exactly the four unused old files are listed, each with its kind');
select is((select count(*) from private.storage_orphans('0 hours') where name like '%/bill-new.jpg' or name like '%/dues/new.jpg'), 0::bigint,
  'a shorter age is raised to 48 hours: a recent upload is never listed');
select is((select count(*) from private.storage_orphans() where bucket_id in ('identity', 'report-media')), 0::bigint, 'identity and report-media are never listed');

-- 5. The report, and it changes nothing
create temp table n as select count(*) as files from storage.objects;
create temp table r as select private.storage_orphan_report(1) as j;
select is((select j ->> 'dry_run' from r), 'true', 'the report says it is a dry run');
select ok((select (j ->> 'files')::integer >= 4 from r), 'it counts the files');
select ok((select bool_and(jsonb_array_length(g -> 'samples') = 1) from r, jsonb_array_elements(j -> 'groups') g), 'and keeps to the number of samples asked for');
select is((select count(*) from storage.objects), (select files from n), 'no file is removed');
select is((select count(*) from pg_proc p join pg_namespace s on s.oid = p.pronamespace
            where s.nspname = 'private' and p.proname like 'storage\_%' and p.proname <> 'storage_note_unused' and p.prosrc ~* '\m(delete|update|insert|truncate)\M'), 0::bigint,
  'the functions contain no statement that changes data (storage_note_unused of 0144 keeps its own list)');

select * from finish();
rollback;
