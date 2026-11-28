-- Migration 0084: a resident may upload ONLY their own avatar image to worker-media; workers keep what they had.
begin;
select no_plan();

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
-- Tries one storage insert as the current role and reports whether it was allowed.
create function tests.try_upload(p_bucket text, p_name text) returns boolean language plpgsql as $$
begin
  insert into storage.objects (bucket_id, name, owner_id) values (p_bucket, p_name, (select auth.uid())::text);
  return true;
exception when others then
  return false;
end $$;
grant execute on function tests.try_upload(text, text) to authenticated;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res1@test.dev'),
  ('00000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'res2@test.dev'),
  ('00000000-0000-0000-0000-0000000000a3', 'authenticated', 'authenticated', 'res3@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status, account_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida One', 'res1@test.dev', '03001110001', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Rida Two', 'res2@test.dev', '03001110002', 'approved', 'active'),
  ('00000000-0000-0000-0000-0000000000a3', 'resident', 'Rida Three', 'res3@test.dev', '03001110003', 'approved', 'suspended'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved', 'active');
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000000b1');

-- A resident's own avatar -----------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/avatar-1795892385910.jpg'), true, 'a resident can save their profile photo (what the customer app writes)');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/avatar-17.png'), true, 'a png avatar works too');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/avatar-18.webp'), true, 'and webp');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/avatar-19.jpeg'), true, 'and jpeg');

-- ... but nothing else -----------------------------------------------------------------------------------------------------
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/x.jpg'), false, 'any other file name is still refused (the old rule)');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/photo.jpg'), false, 'a worker-style photo name is refused for a resident');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/voice.m4a'), false, 'a voice file is refused');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/avatar-5.m4a'), false, 'an audio file named like an avatar is refused');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/avatar-.jpg'), false, 'an avatar name needs digits');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/avatar-5.jpg.exe'), false, 'and must end with the image extension');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/sub/avatar-5.jpg'), false, 'a nested folder is refused');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a2/avatar-1.jpg'), false, 'nobody can write into another user''s folder');
select is(tests.try_upload('identity', '00000000-0000-0000-0000-0000000000a1/avatar-1.jpg'), false, 'the rule does not open other buckets (identity needs its own status)');

-- reading their own photo (the existing owner read rule) ---------------------------------------------------------------------------
select is((select count(*) from storage.objects where bucket_id = 'worker-media' and name like '00000000-0000-0000-0000-0000000000a1/avatar-%'), 4::bigint, 'the resident reads their own four avatar files');
select tests.back();

-- the cap: 20 files in the folder ---------------------------------------------------------------------------------------------------------
insert into storage.objects (bucket_id, name, owner_id)
select 'worker-media', '00000000-0000-0000-0000-0000000000a1/avatar-' || (1000 + g) || '.jpg', '00000000-0000-0000-0000-0000000000a1' from generate_series(1, 16) g;
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a1/avatar-9999.jpg'), false, 'at 20 files the next avatar is refused');
select tests.back();

-- another resident cannot read it; a suspended resident cannot upload -----------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a2');
select is((select count(*) from storage.objects where bucket_id = 'worker-media' and name like '00000000-0000-0000-0000-0000000000a1/%'), 0::bigint, 'another resident cannot see it');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a2/avatar-1.jpg'), true, 'but can save their own');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000a3');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000a3/avatar-1.jpg'), false, 'a suspended resident cannot upload');
select tests.back();

-- workers keep exactly what they had ---------------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000b1/photo.jpg'), true, 'a worker still uploads a photo');
select is(tests.try_upload('worker-media', '00000000-0000-0000-0000-0000000000b1/voice.m4a'), true, 'and a voice introduction');
select tests.back();

-- access ----------------------------------------------------------------------------------------------------------------------------------------------
select is(has_function_privilege('anon', 'public.can_upload_resident_avatar(text)', 'execute'), false, 'signed-out callers cannot call the gate');
select is(has_function_privilege('authenticated', 'public.can_upload_resident_avatar(text)', 'execute'), true, 'signed-in users can (the policy needs it)');

select * from finish();
rollback;
