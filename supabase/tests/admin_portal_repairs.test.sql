-- Migration 0148: phone search as staff type it, a decision only on the application that was on the screen, an HQ visit that
-- cannot block an application for good, and settings that refuse an old page. The calls are made as the app role.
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
  ('00000000-0000-0000-0000-0000000148a1', 'authenticated', 'authenticated', 'rep-admin@test.dev'),
  ('00000000-0000-0000-0000-0000000148b1', 'authenticated', 'authenticated', 'rep-w1@test.dev'),
  ('00000000-0000-0000-0000-0000000148b2', 'authenticated', 'authenticated', 'rep-w2@test.dev'),
  ('00000000-0000-0000-0000-0000000148c1', 'authenticated', 'authenticated', 'rep-res@test.dev');
insert into public.profiles (id, role, full_name, email, phone, cnic, verification_status, verification_updated_at) values
  ('00000000-0000-0000-0000-0000000148a1', 'admin', 'Staff Rep', 'rep-admin@test.dev', '+923009991481', null, 'approved', null),
  ('00000000-0000-0000-0000-0000000148b1', 'worker', 'Pending Worker', 'rep-w1@test.dev', '+923217771481', '42101-9991481-1', 'pending', now() - interval '2 hours'),
  ('00000000-0000-0000-0000-0000000148b2', 'worker', 'Approved Worker', 'rep-w2@test.dev', '+923217771482', '42101-9991482-1', 'approved', now()),
  ('00000000-0000-0000-0000-0000000148c1', 'resident', 'Approved Resident', 'rep-res@test.dev', '+923337771483', '42101-9991483-1', 'approved', now());
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000148b1'), ('00000000-0000-0000-0000-0000000148b2');
insert into public.worker_categories (worker_id, category_id) values ('00000000-0000-0000-0000-0000000148b1', 1), ('00000000-0000-0000-0000-0000000148b2', 1);
insert into public.worker_areas (worker_id, phase) values ('00000000-0000-0000-0000-0000000148b1', 6);
insert into public.verification_documents (profile_id, doc_type, storage_path, uploaded_at)
  select '00000000-0000-0000-0000-0000000148b1', t::public.document_type, '00000000-0000-0000-0000-0000000148b1/' || t || '.jpg', now() - interval '3 hours'
    from unnest(array['cnic_front', 'cnic_back', 'police_cert', 'profile_photo']) t;
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-000001480a11', '00000000-0000-0000-0000-0000000148a1'),
  ('00000000-0000-0000-0000-000001480a12', '00000000-0000-0000-0000-0000000148a1');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-000001480a11', '00000000-0000-0000-0000-0000000148a1');
insert into public.helpline_calls (caller_name, caller_phone, caller_role, reason, outcome, logged_by)
  select 'Rep Caller', '+923217771484', 'worker', 'question', 'answered', '00000000-0000-0000-0000-0000000148a1';
create function tests.staff() returns void language sql as $$ select tests.act('00000000-0000-0000-0000-0000000148a1', '00000000-0000-0000-0000-000001480a11') $$;
grant execute on function tests.staff() to authenticated;

-- 0. The changed functions are still closed to everyone else ---------------------------------------------------------------
create temp table calls (sql text);
insert into calls values
  ('select public.admin_decide_verification(''00000000-0000-0000-0000-0000000148b1'', ''reject'', ''no good'', ''{}'', ''x'')'),
  ('select public.admin_verification_review_document(''00000000-0000-0000-0000-0000000148b1'', ''cnic_front'', ''verified'', null, now())'),
  ('select public.admin_update_category(1::smallint, ''Plumbing'', null, true, ''{}'')'),
  ('select public.admin_dues_pay_to_save(''x'', '''')');
grant select on calls to authenticated;
select tests.act('00000000-0000-0000-0000-0000000148a1', '00000000-0000-0000-0000-000001480a12');
select throws_ok(sql, '42501', 'not available', 'password-only admin: ' || sql) from calls;
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000148b1');
select throws_ok(sql, '42501', 'not available', 'worker: ' || sql) from calls;
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000148c1');
select throws_ok(sql, '42501', 'not available', 'resident: ' || sql) from calls;
select tests.back();
select ok(not has_function_privilege('anon', p, 'execute'), 'anon cannot run ' || p) from unnest(array[
  'public.admin_decide_verification(uuid,public.verification_decision,text,jsonb,text)',
  'public.admin_verification_review_document(uuid,public.document_type,text,text,timestamptz,text)',
  'public.admin_update_category(smallint,text,text,boolean,jsonb)', 'public.admin_dues_pay_to_save(text,text)']) p;
select ok(not has_function_privilege('authenticated', p, 'execute'), 'app users cannot run ' || p) from unnest(array[
  'private.phone_search(text)', 'private.verification_version(uuid)']) p;

-- 1. Phone search ----------------------------------------------------------------------------------------------------------
select is(private.phone_search(q), want, 'phone_search(' || coalesce(q, 'null') || ')') from (values
  ('03217771482', '3217771482'), ('0321 777-1482', '3217771482'), ('+92 321 7771482', '3217771482'), ('00923217771482', '3217771482'),
  ('923217771482', '3217771482'), ('0321', '321'), ('0000', null), ('12', null), ('', null), (null, null), ('Ali 0321', null), ('W-2001', null)) v(q, want);
select tests.staff();
select is((public.admin_users_list('worker', 'all', null, q) ->> 'total')::int, 1, 'Users finds the worker by ' || q)
  from unnest(array['03217771482', '0321 7771482', '+92 321 7771482', '923217771482', '7771482']) q;
select is((public.admin_users_list('resident', 'all', null, '0333-7771483') ->> 'total')::int, 1, 'Users finds the resident');
select is((public.admin_users_list('worker', 'all', null, '0000') ->> 'total')::int, 0, 'zeros do not match everybody');
select is((public.admin_users_list('worker', 'all', null, 'Approved W') ->> 'total')::int, 1, 'a name still works');
select is((public.admin_verification_queue('worker', 'pending', '03217771481') ->> 'total')::int, 1, 'the verification queue finds the applicant');
select is((public.admin_helpline_list('all', false, '03217771484') ->> 'total')::int, 1, 'the helpline log finds the caller');
select is(jsonb_array_length(public.admin_quick_search('0321777') -> 'workers'), 2, 'Ctrl+K finds a part of a number that starts with 0');
select tests.back();
-- Dues lists only workers who have dues
insert into public.dues_payments (worker_id, amount, method, reference, status, created_by, decided_by, decided_at)
  values ('00000000-0000-0000-0000-0000000148b2', 100, 'office_cash', null, 'confirmed', '00000000-0000-0000-0000-0000000148a1', '00000000-0000-0000-0000-0000000148a1', now());
select tests.staff();
select is((public.admin_dues_list('all', '03217771482') ->> 'total')::int, 1, 'Dues finds the worker');

-- 2. A decision only on the application that was on the screen -------------------------------------------------------------
create temp table page as select public.admin_verification_detail('00000000-0000-0000-0000-0000000148b1') as d;
grant all on page to authenticated;
select ok(length(d ->> 'version') = 32, 'the detail has a version') from page;
select is(public.admin_verification_detail('00000000-0000-0000-0000-0000000148b1') ->> 'version', d ->> 'version', 'it is the same while nothing changed') from page;
select lives_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-0000000148b1', 'cnic_front', 'verified', null,
  (select (x ->> 'uploaded_at')::timestamptz from page, jsonb_array_elements(d -> 'documents') x where x ->> 'type' = 'cnic_front'))$$, 'a check on the file that was shown is saved');
select is(public.admin_verification_detail('00000000-0000-0000-0000-0000000148b1') ->> 'version', d ->> 'version', 'a document check does not make the page old') from page;
select tests.back();
update public.worker_details set available_today = not available_today where profile_id = '00000000-0000-0000-0000-0000000148b1';
select is(private.verification_version('00000000-0000-0000-0000-0000000148b1'), (select d ->> 'version' from page), 'nor does the availability switch');
update public.verification_documents set storage_path = '00000000-0000-0000-0000-0000000148b1/new.jpg', uploaded_at = now()
 where profile_id = '00000000-0000-0000-0000-0000000148b1' and doc_type = 'cnic_front';
select tests.staff();
select throws_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-0000000148b1', 'cnic_front', 'verified', null,
  (select (x ->> 'uploaded_at')::timestamptz from page, jsonb_array_elements(d -> 'documents') x where x ->> 'type' = 'cnic_front'))$$, 'P0001',
  'a new file was uploaded while this page was open: reload the page and check the new one', 'a check on the old file is refused');
select throws_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-0000000148b1', 'approve', null, '{"cnic":true}', (select d ->> 'version' from page))$$, 'P0001',
  'this application changed while the page was open: reload the page and check it again before you decide', 'the old page cannot approve the new document');
select tests.back();
create temp table v0 as select private.verification_version('00000000-0000-0000-0000-0000000148b1') as v;
update public.profiles set full_name = 'Another Name' where id = '00000000-0000-0000-0000-0000000148b1';
select isnt(private.verification_version('00000000-0000-0000-0000-0000000148b1'), (select v from v0), 'a changed name changes the version');

-- 3. An open HQ visit does not block for good -------------------------------------------------------------------------------
select tests.staff();
select lives_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-0000000148b1', 'visit_hq', 'Please come in.', '{}',
  public.admin_verification_detail('00000000-0000-0000-0000-0000000148b1') ->> 'version')$$, 'a fresh page can decide');
select lives_ok($$select public.admin_hq_visit_schedule('00000000-0000-0000-0000-0000000148b1', now() + interval '1 day', null)$$, 'a visit is booked');
select throws_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-0000000148b1', 'approve', null, '{"cnic":true}')$$, 'P0001',
  'cannot approve: record the HQ visit first', 'in Visit HQ the booked visit still has to be recorded');
select lives_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-0000000148b1', 'visit_hq', 'Still needed.', '{}')$$, 'asked to visit once more');
select tests.back();
select is((select status from public.verification_hq_visits where profile_id = '00000000-0000-0000-0000-0000000148b1'), 'scheduled', 'and the booked visit stays');
select tests.staff();
select lives_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-0000000148b1', 'ask_for_changes', 'Upload a sharper CNIC.', '{}')$$, 'then asked for changes');
select tests.back();
select is((select status || ':' || (recorded_by = '00000000-0000-0000-0000-0000000148a1')::text from public.verification_hq_visits where profile_id = '00000000-0000-0000-0000-0000000148b1'), 'cancelled:true', 'which closes the visit');
select is((select count(*)::int from public.audit_log where action = 'hq_visit_cancelled' and record_id = '00000000-0000-0000-0000-0000000148b1'), 1, 'with an audit row');
select tests.act('00000000-0000-0000-0000-0000000148b1');
select lives_ok('select public.submit_for_review()', 'the worker sends it again');
select tests.back();
select tests.staff();
select lives_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-0000000148b1', 'approve', null, '{"cnic":true}')$$, 'and can be approved');
select tests.back();

-- 4. Settings: an old page is refused ------------------------------------------------------------------------------------------
select tests.staff();
create temp table cat as select c as old from jsonb_array_elements(public.admin_settings_get() -> 'categories') c where (c ->> 'id')::int = 1;
grant all on cat to authenticated;
select tests.back();
create function tests.shown() returns jsonb language sql as $$ select jsonb_build_object('name', old ->> 'name', 'subtitle', coalesce(old ->> 'subtitle', ''), 'active', (old ->> 'active')::boolean) from cat $$;
grant execute on function tests.shown() to authenticated;
select tests.staff();
select lives_ok($$select public.admin_update_category(1::smallint, 'Pipes', 'New text', true, tests.shown())$$, 'A renames a category');
select throws_ok($$select public.admin_update_category(1::smallint, (select old ->> 'name' from cat), '', false, tests.shown())$$, 'P0001',
  'someone else changed this while the page was open: reload the page and check it before you save', 'the old page of B cannot put the old name back');
select is((select name from public.categories where id = 1), 'Pipes', 'the new name stays');
select lives_ok($$select public.admin_dues_pay_to_save('Note A')$$, 'a page from before this change still saves');
select lives_ok($$select public.admin_dues_pay_to_save('Note B', 'Note A')$$, 'the note is saved from a fresh page');
select throws_ok($$select public.admin_dues_pay_to_save('Note C', 'Note A')$$, 'P0001',
  'someone else changed this while the page was open: reload the page and check it before you save', 'and refused from an old one');
select tests.back();
select is((select value #>> '{}' from public.app_settings where key = 'dues_pay_to'), 'Note B', 'the note of the other admin stays');

select * from finish();
rollback;
