-- Migration 0083: resident push switches (set_notification_preference for residents, my_notification_preferences,
-- the resident branch of the BEFORE INSERT trigger). Workers must behave exactly as before.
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

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'res1@test.dev'),
  ('00000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'res2@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Rida One', 'res1@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Rida Two', 'res2@test.dev', '03001110002', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Usman One', 'w1@test.dev', '03003334444', 'approved');
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000000b1');

-- Defaults: nothing saved, every switch on -------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is((select public.my_notification_preferences()), '{"quotes": true, "job_updates": true, "job_completed": true, "review_reminders": true, "announcements": true}'::jsonb, 'a resident with nothing saved has all five switches on');
select tests.back();
select is((select count(*) from public.resident_preferences), 0::bigint, 'reading does not create a row');

-- The resident switches things off -----------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$ select public.set_notification_preference('quotes', false) $$, 'quotes off');
select lives_ok($$ select public.set_notification_preference('job_updates', false) $$, 'job updates off');
select lives_ok($$ select public.set_notification_preference('job_completed', false) $$, 'completion off');
select lives_ok($$ select public.set_notification_preference('review_reminders', false) $$, 'review reminders off');
select lives_ok($$ select public.set_notification_preference('announcements', false) $$, 'announcements off');
select is((select public.my_notification_preferences()), '{"quotes": false, "job_updates": false, "job_completed": false, "review_reminders": false, "announcements": false}'::jsonb, 'the screen reads back exactly what was saved');
select throws_ok($$ select public.set_notification_preference('quotes', null) $$, 'choose on or off', 'null refused');
select throws_ok($$ select public.set_notification_preference('new_jobs', false) $$, 'unknown notification setting', 'a worker key is refused for a resident');
select throws_ok($$ select public.set_notification_preference('verification_decided', false) $$, 'unknown notification setting', 'a critical kind cannot be switched');
select throws_ok($$ select public.set_notification_preference('quotes; drop table x', false) $$, 'unknown notification setting', 'unknown keys refused');
select throws_ok($$ select * from public.resident_preferences $$, '42501', 'permission denied for table resident_preferences', 'the table cannot be read directly');
select throws_ok($$ update public.resident_preferences set notify_quotes = true $$, '42501', 'permission denied for table resident_preferences', 'the table cannot be written directly');
select tests.back();
select is((select count(*) from public.resident_preferences), 1::bigint, 'one row, for this resident only');

-- Another resident is untouched ----------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a2');
select is((select (public.my_notification_preferences() ->> 'quotes')::boolean), true, 'the other resident still has quotes on');
select tests.back();

-- Inserts: switched-off kinds are marked handled (no push); everything else is pushed ---------------------------------------------
insert into public.notifications (user_id, type) values
  ('00000000-0000-0000-0000-0000000000a1', 'new_interest'),
  ('00000000-0000-0000-0000-0000000000a1', 'quote_received'),
  ('00000000-0000-0000-0000-0000000000a1', 'quote_revised'),
  ('00000000-0000-0000-0000-0000000000a1', 'job_started'),
  ('00000000-0000-0000-0000-0000000000a1', 'job_cancelled'),
  ('00000000-0000-0000-0000-0000000000a1', 'worker_replaced_by_staff'),
  ('00000000-0000-0000-0000-0000000000a1', 'job_completed'),
  ('00000000-0000-0000-0000-0000000000a1', 'cash_collected'),
  ('00000000-0000-0000-0000-0000000000a1', 'rate_worker'),
  ('00000000-0000-0000-0000-0000000000a1', 'staff_message'),
  -- never switchable
  ('00000000-0000-0000-0000-0000000000a1', 'job_reminder'),
  ('00000000-0000-0000-0000-0000000000a1', 'report_resolved'),
  ('00000000-0000-0000-0000-0000000000a1', 'report_warning'),
  ('00000000-0000-0000-0000-0000000000a1', 'verification_decided'),
  ('00000000-0000-0000-0000-0000000000a1', 'account_suspended'),
  ('00000000-0000-0000-0000-0000000000a1', 'cash_awaiting_you'),
  ('00000000-0000-0000-0000-0000000000a1', 'cash_disputed');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1'), 17::bigint, 'every notice is still stored for the in-app list');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1'
            and type in ('new_interest', 'quote_received', 'quote_revised', 'job_started', 'job_cancelled', 'worker_replaced_by_staff',
                         'job_completed', 'cash_collected', 'rate_worker', 'staff_message') and push_sent_at is not null), 10::bigint, 'the ten switched-off kinds make no push');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1'
            and type in ('job_reminder', 'report_resolved', 'report_warning', 'verification_decided', 'account_suspended', 'cash_awaiting_you', 'cash_disputed')
            and push_sent_at is null), 7::bigint, 'visit reminders, reports, warnings, account and cash notices are always pushed');

-- Switching one back on restores delivery of just that kind --------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.set_notification_preference('quotes', true);
select tests.back();
insert into public.notifications (user_id, type) values ('00000000-0000-0000-0000-0000000000a1', 'quote_received'), ('00000000-0000-0000-0000-0000000000a1', 'job_completed');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and type = 'quote_received' and push_sent_at is null), 1::bigint, 'quotes back on: the next quote is pushed');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and type = 'job_completed' and push_sent_at is null), 0::bigint, 'completion is still off: not pushed');

-- A resident who never saved anything is never filtered ------------------------------------------------------------------------------
insert into public.notifications (user_id, type) values ('00000000-0000-0000-0000-0000000000a2', 'quote_received'), ('00000000-0000-0000-0000-0000000000a2', 'job_completed');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a2' and push_sent_at is not null), 0::bigint, 'no saved preference: everything is pushed');

-- Workers behave exactly as before ------------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is((select public.my_notification_preferences()), '{"new_jobs": true, "job_updates": true, "report_updates": true, "announcements": true}'::jsonb, 'a worker reads the four worker switches');
select lives_ok($$ select public.set_notification_preference('new_jobs', false) $$, 'a worker still switches new jobs');
select throws_ok($$ select public.set_notification_preference('quotes', false) $$, 'unknown notification setting', 'a resident key is refused for a worker');
select tests.back();
insert into public.notifications (user_id, type) values ('00000000-0000-0000-0000-0000000000b1', 'new_job'), ('00000000-0000-0000-0000-0000000000b1', 'quote_accepted');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'new_job'), 0::bigint, 'the worker switch still works (since 0092 the notice is not created at all)');
select is((select push_sent_at is null from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type = 'quote_accepted'), true, 'and the other kinds still push');

-- The dues notices are never switchable for a worker (added in 0071; the first draft of this migration lost them)
insert into public.notifications (user_id, type) values
  ('00000000-0000-0000-0000-0000000000b1', 'dues_reminder'), ('00000000-0000-0000-0000-0000000000b1', 'dues_payment_decided'), ('00000000-0000-0000-0000-0000000000b1', 'dues_warning');
select is((select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and type like 'dues_%' and push_sent_at is null), 3::bigint, 'dues notices are still pushed to a worker who switched job updates off');

-- Access ---------------------------------------------------------------------------------------------------------------------------------
select is(has_function_privilege('anon', 'public.set_notification_preference(text, boolean)', 'execute'), false, 'signed-out callers cannot save');
select is(has_function_privilege('anon', 'public.my_notification_preferences()', 'execute'), false, 'signed-out callers cannot read');
select is(has_function_privilege('authenticated', 'private.apply_push_preferences()', 'execute'), false, 'the trigger function is not callable by apps');
select is(has_table_privilege('authenticated', 'public.resident_preferences', 'select'), false, 'apps have no table privileges');
select is(has_table_privilege('anon', 'public.resident_preferences', 'insert'), false, 'anon has no table privileges');

select * from finish();
rollback;
