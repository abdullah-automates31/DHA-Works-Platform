-- 0125: limits on filing reports (3 open per person per job, unsafe exempt; 10 per person per 24 hours). Fixture jobs start with 'W14 '.
begin;
select plan(12);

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
-- reads as the database owner: app users cannot read the staff-only report columns (0053)
create function tests.scalar(p_sql text) returns text language plpgsql security definer set search_path = public as $$
declare v text;
begin execute p_sql into v; return v; end $$;
grant execute on function tests.act(uuid), tests.back(), tests.scalar(text) to authenticated;

insert into auth.users (id, aud, role, email)
select ('00000000-0000-0000-0000-0000000000' || n)::uuid, 'authenticated', 'authenticated', 'r' || n || '@test.dev'
from unnest(array['a1', 'b1', 'b2']) n;
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Hira Farooq', 'r1@test.dev', '+923215550148', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Winner Worker', 'r2@test.dev', '+923001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Other Worker', 'r3@test.dev', '+923001110002', 'approved');
insert into public.worker_details (profile_id) select id from public.profiles where id::text like '00000000-0000-0000-0000-0000000000b%';
insert into public.worker_categories (worker_id, category_id) select id, 1 from public.profiles where id::text like '00000000-0000-0000-0000-0000000000b%';
insert into public.worker_areas (worker_id, phase) select id, 6 from public.profiles where id::text like '00000000-0000-0000-0000-0000000000b%';
insert into public.addresses (id, resident_id, label, phase, lane, plot_no, floor, is_default)
values ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000a1', 'Home', 6, 'Lane 7', '118-C', 'Ground', true);
insert into public.jobs (id, resident_id, category_id, address_id, phase, lane, title, description, urgency, status, posted_at) values
  ('00000000-0000-0000-0000-00000000e001', '00000000-0000-0000-0000-0000000000a1', 1, '00000000-0000-0000-0000-0000000000d1', 6, 'Lane 7', 'W14 report', 'x', 'asap', 'open', now() - interval '1 hour'),
  ('00000000-0000-0000-0000-00000000e002', '00000000-0000-0000-0000-0000000000a1', 1, '00000000-0000-0000-0000-0000000000d1', 6, 'Lane 7', 'W14 open', 'x', 'asap', 'open', now() - interval '1 hour');
insert into public.job_private (job_id, plot_no, floor, resident_phone) select id, '118-C', 'Ground', '+923215550148' from public.jobs where title like 'W14 %';

select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.express_interest('00000000-0000-0000-0000-00000000e001');
select public.submit_quote('00000000-0000-0000-0000-00000000e001', 1500, now() + interval '2 hours', now() + interval '4 hours');
select public.express_interest('00000000-0000-0000-0000-00000000e002');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.accept_quote((select id from public.quotes where worker_id = '00000000-0000-0000-0000-0000000000b1' and job_id = '00000000-0000-0000-0000-00000000e001'));

select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$select public.start_job('00000000-0000-0000-0000-00000000e001')$$, 'w1 starts the job');

-- ---------------------------------------------------------------- per job: 3 open reports
select lives_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'rude_damage', 'one')$$, 'first report');
select lives_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'poor_work', 'two')$$, 'second report');
select lives_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'other', 'three')$$, 'third report');
select throws_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'other', 'four')$$, 'P0001',
  'you already have 3 open reports on this job; DHA staff will look at them first', 'a fourth open report on the same job is refused');
select lives_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'unsafe', 'I feel unsafe')$$, 'but "I feel unsafe" is never blocked by the per-job limit');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'other', 'resident side')$$, 'the limit is per person: the resident can still report on the same job');
select tests.back();
update public.reports set status = 'resolved', action = 'no_action' where job_id = '00000000-0000-0000-0000-00000000e001'
  and reporter_id = '00000000-0000-0000-0000-0000000000b1' and reason_text = 'one';
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'other', 'after one was resolved')$$, 'once staff resolve one, a new report is accepted');
select throws_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'other', 'again')$$, 'P0001',
  'you already have 3 open reports on this job; DHA staff will look at them first', 'and the limit applies again');

-- ---------------------------------------------------------------- per person: 10 in 24 hours
-- w1 has 5 reports from today; add 4 resolved ones from today and 20 from two days ago (those do not count)
select tests.back();
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text, status, action, created_at)
select '00000000-0000-0000-0000-00000000e001', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', 'worker', 'other', 'today ' || g, 'resolved', 'no_action', now() - interval '1 hour'
from generate_series(1, 4) g;
insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text, status, action, created_at)
select '00000000-0000-0000-0000-00000000e001', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', 'worker', 'other', 'old ' || g, 'resolved', 'no_action', now() - interval '2 days'
from generate_series(1, 20) g;
select is(tests.scalar($$select count(*) from public.reports where reporter_id = '00000000-0000-0000-0000-0000000000b1' and created_at > now() - interval '24 hours'$$), '9', 'w1 has 9 reports in the last 24 hours');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select lives_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'unsafe', 'tenth')$$, 'the tenth report of the day is accepted');
select throws_ok($$select public.file_report('00000000-0000-0000-0000-00000000e001', 'unsafe', 'eleventh')$$, 'P0001',
  'too many reports today; please try again tomorrow or call DHA support', 'the eleventh in 24 hours is refused, whatever the kind');

select tests.back();
select * from finish();
rollback;
