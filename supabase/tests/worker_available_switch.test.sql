-- Migration 0092: "Available today" really works. Off = no open jobs in the worker's feed and no new-job notice; on (the default) = both.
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

insert into auth.users (id, aud, role, email)
select ('00000000-0000-0000-0000-0000000000' || n)::uuid, 'authenticated', 'authenticated', 'av' || n || '@test.dev'
from unnest(array['a1', 'b1', 'b2']) n;
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Avail Resident', 'av1@test.dev', '+923000000020', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Avail Worker One', 'av2@test.dev', '+923000000021', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Avail Worker Two', 'av3@test.dev', '+923000000022', 'approved');
insert into public.worker_details (profile_id) values
  ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into public.worker_categories (worker_id, category_id) values
  ('00000000-0000-0000-0000-0000000000b1', 1), ('00000000-0000-0000-0000-0000000000b2', 1);
insert into public.worker_areas (worker_id, phase) values
  ('00000000-0000-0000-0000-0000000000b1', 6), ('00000000-0000-0000-0000-0000000000b2', 6);
insert into public.addresses (id, resident_id, label, phase, lane, plot_no, floor, is_default)
values ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000a1', 'Home', 6, 'Lane 7', '118-C', 'Ground', true);
insert into public.jobs (id, resident_id, category_id, address_id, phase, lane, title, description, urgency, status, posted_at) values
  ('00000000-0000-0000-0000-00000000f001', '00000000-0000-0000-0000-0000000000a1', 1, '00000000-0000-0000-0000-0000000000d1', 6, 'Lane 7', 'AV first job',  'x', 'asap', 'open', now() - interval '10 minutes'),
  ('00000000-0000-0000-0000-00000000f002', '00000000-0000-0000-0000-0000000000a1', 1, '00000000-0000-0000-0000-0000000000d1', 6, 'Lane 7', 'AV second job', 'x', 'asap', 'open', now() - interval '5 minutes'),
  ('00000000-0000-0000-0000-00000000f003', '00000000-0000-0000-0000-0000000000a1', 1, '00000000-0000-0000-0000-0000000000d1', 6, 'Lane 7', 'AV third job',  'x', 'asap', 'open', now() - interval '1 minute');
insert into public.job_private (job_id, plot_no, floor, resident_phone)
select id, '118-C', 'Ground', '+923000000020' from public.jobs where title like 'AV %';

-- default: available (on)
select is((select available_today from public.worker_details where profile_id = '00000000-0000-0000-0000-0000000000b1'), true, 'a worker is available by default');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select count(*) from public.worker_feed where title like 'AV %'), 3::bigint, 'available: the worker sees the open jobs');
select tests.back();
select private.notify_matching_workers('00000000-0000-0000-0000-00000000f001');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'new_job'), 1::bigint, 'available: a new job notice is created');

-- the worker switches Available today off
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.set_available_today(false) $$, 'the worker switches Available today off');
select is((select count(*) from public.worker_feed where title like 'AV %'), 0::bigint, 'off: the feed is empty, no job appears');
select tests.back();
select private.notify_matching_workers('00000000-0000-0000-0000-00000000f002');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'new_job'), 1::bigint, 'off: no new job notice is created (still only the first)');

-- another worker who is still available is not affected
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is((select count(*) from public.worker_feed where title like 'AV %'), 3::bigint, 'another available worker still sees the jobs');
select tests.back();
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b2' and type = 'new_job'), 2::bigint, 'and still gets the notices for both jobs');

-- switched on again: the open jobs are there at once, and new notices arrive
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$ select public.set_available_today(true) $$, 'the worker switches it back on');
select is((select count(*) from public.worker_feed where title like 'AV %'), 3::bigint, 'on again: the open jobs are in the feed straight away');
select tests.back();
select private.notify_matching_workers('00000000-0000-0000-0000-00000000f003');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'new_job'), 2::bigint, 'on again: new job notices arrive');

select * from finish();
rollback;
