-- Migration 0124: upload limits count only the last 30 days. Old files (payment screenshots, filed bills ...) must never lock a
-- user out for good; recent files still count, so the limit still protects the storage. Runs as the app role (authenticated).
begin;
select plan(12);

create schema tests;
grant usage on schema tests to authenticated;
create function tests.act(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated', 'session_id', p_uid)::text, true);
  execute 'set local role authenticated';
end $$;
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
grant execute on function tests.act(uuid), tests.back() to authenticated;
-- Tries one storage insert as the current role and reports whether the policies allowed it.
create function tests.try_upload(p_bucket text, p_name text) returns boolean language plpgsql as $$
begin
  insert into storage.objects (bucket_id, name, owner_id) values (p_bucket, p_name, (select auth.uid())::text);
  return true;
exception when others then
  return false;
end $$;
grant execute on function tests.try_upload(text, text) to authenticated;
-- Adds n files to a user's folder as the database owner, created p_days_ago days ago.
create function tests.fill(p_bucket text, p_uid uuid, p_prefix text, p_n integer, p_days_ago integer) returns void language sql as $$
  insert into storage.objects (bucket_id, name, owner_id, created_at)
  select p_bucket, p_uid::text || '/' || p_prefix || g || '.jpg', p_uid::text, now() - make_interval(days => p_days_ago)
  from generate_series(1, p_n) g;
$$;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'cap-w1@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'cap-w2@test.dev'),
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'cap-r1@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status, account_status) values
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Cap Worker One', 'cap-w1@test.dev', '03009990001', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Cap Worker Two', 'cap-w2@test.dev', '03009990002', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Cap Resident', 'cap-r1@test.dev', '03009990003', 'approved', 'active');

-- 1. Payment screenshots: 60 old ones no longer block a payment; 60 recent ones still do
select tests.fill('dues-proof', '00000000-0000-0000-0000-0000000000b1', 'dues/old-', 60, 40);
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.try_upload('dues-proof', '00000000-0000-0000-0000-0000000000b1/dues/new.jpg'), true,
  'a worker with 60 payment screenshots older than 30 days can still send a new one');
select tests.back();
select tests.fill('dues-proof', '00000000-0000-0000-0000-0000000000b2', 'dues/recent-', 60, 2);
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try_upload('dues-proof', '00000000-0000-0000-0000-0000000000b2/dues/over.jpg'), false,
  'but 60 screenshots in the last 30 days still reach the limit');
select tests.back();
select tests.fill('dues-proof', '00000000-0000-0000-0000-0000000000a1', 'dues/x-', 1, 40);
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is(tests.try_upload('dues-proof', '00000000-0000-0000-0000-0000000000a1/dues/r.jpg'), false, 'a resident still cannot upload payment screenshots');
select tests.back();

-- 2. Bills (job-media, limit 600): filed bills that can never be deleted stop counting after 30 days
select tests.fill('job-media', '00000000-0000-0000-0000-0000000000b1', 'bill-old-', 600, 31);
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.try_upload('job-media', '00000000-0000-0000-0000-0000000000b1/bill-new.jpg'), true,
  'a worker with 600 bills older than 30 days can attach a new bill');
select tests.back();
select tests.fill('job-media', '00000000-0000-0000-0000-0000000000b2', 'bill-recent-', 600, 29);
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try_upload('job-media', '00000000-0000-0000-0000-0000000000b2/bill-over.jpg'), false, '600 bills in the last 30 days reach the limit');
select tests.back();

-- 3. The other buckets follow the same rule
select tests.fill('worker-media', '00000000-0000-0000-0000-0000000000b1', 'photo-old-', 100, 60);
select tests.fill('report-media', '00000000-0000-0000-0000-0000000000b1', 'rep-old-', 100, 60);
select tests.fill('identity', '00000000-0000-0000-0000-0000000000b1', 'doc-old-', 30, 60);
select tests.fill('worker-media', '00000000-0000-0000-0000-0000000000b2', 'photo-recent-', 100, 1);
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000b1/photo-new.jpg'), true, 'worker-media: old files do not count');
select is(tests.try_upload('report-media', '00000000-0000-0000-0000-0000000000b1/rep-new.jpg'), true, 'report-media: old files do not count');
select is(public.can_upload_media('identity'), true, 'identity: 30 old documents do not count (the upload itself also needs an open application)');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000b2/photo-over.jpg'), false, 'worker-media: 100 recent files reach the limit');
select tests.back();

-- 4. Nothing else changed: a suspended worker still cannot upload, and nobody writes into another user's folder
update public.profiles set account_status = 'suspended' where id = '00000000-0000-0000-0000-0000000000b1';
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.try_upload('job-media', '00000000-0000-0000-0000-0000000000b1/bill-susp.jpg'), false, 'a suspended worker still cannot upload');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is(tests.try_upload('job-media', '00000000-0000-0000-0000-0000000000b1/not-mine.jpg'), false, 'nobody can upload into another user''s folder');
select is(tests.try_upload('job-media', '00000000-0000-0000-0000-0000000000a1/photo.jpg'), true, 'a resident with no files uploads a job photo as before');
select tests.back();

select * from finish();
rollback;
