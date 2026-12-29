-- Migration 0113: document checks, internal notes, HQ visits, duplicate check and the stricter approval.
-- The wrong people are tried first (password-only admin, worker, resident, anon), then a verified admin.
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
-- 0123: profiles rows are their owner's only, so a check made while acting as staff reads through this test-only helper
create function tests.prof() returns setof public.profiles language sql stable security definer set search_path = '' as 'select * from public.profiles';
grant execute on function tests.prof() to authenticated;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-00000000f0a1', 'authenticated', 'authenticated', 'wf-admin@test.dev'),
  ('00000000-0000-0000-0000-00000000f0c1', 'authenticated', 'authenticated', 'wf-res@test.dev'),
  ('00000000-0000-0000-0000-00000000f0b1', 'authenticated', 'authenticated', 'wf-w1@test.dev'),
  ('00000000-0000-0000-0000-00000000f0b2', 'authenticated', 'authenticated', 'wf-w2@test.dev'),
  ('00000000-0000-0000-0000-00000000f0b3', 'authenticated', 'authenticated', 'wf-w3@test.dev');
insert into public.profiles (id, role, full_name, email, phone, cnic, verification_status, verification_updated_at) values
  ('00000000-0000-0000-0000-00000000f0a1', 'admin', 'Staff WF', 'wf-admin@test.dev', '03009990901', null, 'approved', null),
  ('00000000-0000-0000-0000-00000000f0c1', 'resident', 'Same CNIC Resident', 'wf-res@test.dev', '03001110901', '42101-9990901-1', 'approved', null),
  ('00000000-0000-0000-0000-00000000f0b1', 'worker', 'Complete Worker', 'wf-w1@test.dev', '03213330901', '42101-9990901-1', 'pending', now() - interval '2 hours'),
  ('00000000-0000-0000-0000-00000000f0b2', 'worker', 'Missing Docs', 'wf-w2@test.dev', '03213330902', '42101-9990902-3', 'pending', now() - interval '1 hour'),
  ('00000000-0000-0000-0000-00000000f0b3', 'worker', 'Visit Worker', 'wf-w3@test.dev', '03213330903', '42101-9990903-5', 'visit_hq', now() - interval '3 hours');
insert into public.worker_details (profile_id) values
  ('00000000-0000-0000-0000-00000000f0b1'), ('00000000-0000-0000-0000-00000000f0b2'), ('00000000-0000-0000-0000-00000000f0b3');
insert into public.worker_categories (worker_id, category_id) values
  ('00000000-0000-0000-0000-00000000f0b1', 1), ('00000000-0000-0000-0000-00000000f0b2', 1), ('00000000-0000-0000-0000-00000000f0b3', 1);
insert into public.worker_areas (worker_id, phase) values
  ('00000000-0000-0000-0000-00000000f0b1', 6), ('00000000-0000-0000-0000-00000000f0b3', 6);
insert into public.verification_documents (profile_id, doc_type, storage_path, uploaded_at) values
  ('00000000-0000-0000-0000-00000000f0b1', 'cnic_front', '00000000-0000-0000-0000-00000000f0b1/cf.jpg', now() - interval '3 hours'),
  ('00000000-0000-0000-0000-00000000f0b1', 'cnic_back', '00000000-0000-0000-0000-00000000f0b1/cb.jpg', now() - interval '3 hours'),
  ('00000000-0000-0000-0000-00000000f0b1', 'police_cert', '00000000-0000-0000-0000-00000000f0b1/pc.jpg', now() - interval '3 hours'),
  ('00000000-0000-0000-0000-00000000f0b1', 'profile_photo', '00000000-0000-0000-0000-00000000f0b1/ph.jpg', now() - interval '3 hours'),
  ('00000000-0000-0000-0000-00000000f0b2', 'cnic_front', '00000000-0000-0000-0000-00000000f0b2/cf.jpg', now()),
  ('00000000-0000-0000-0000-00000000f0b3', 'cnic_front', '00000000-0000-0000-0000-00000000f0b3/cf.jpg', now()),
  ('00000000-0000-0000-0000-00000000f0b3', 'cnic_back', '00000000-0000-0000-0000-00000000f0b3/cb.jpg', now()),
  ('00000000-0000-0000-0000-00000000f0b3', 'police_cert', '00000000-0000-0000-0000-00000000f0b3/pc.jpg', now()),
  ('00000000-0000-0000-0000-00000000f0b3', 'profile_photo', '00000000-0000-0000-0000-00000000f0b3/ph.jpg', now());

insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-0000000f0a11', '00000000-0000-0000-0000-00000000f0a1'),
  ('00000000-0000-0000-0000-0000000f0a12', '00000000-0000-0000-0000-00000000f0a1');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-0000000f0a11', '00000000-0000-0000-0000-00000000f0a1');

-- 1. The wrong people -----------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-00000000f0a1', '00000000-0000-0000-0000-0000000f0a12');   -- password only
select throws_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-00000000f0b1', 'cnic_front', 'verified', null)$$, '42501', 'not available', 'password-only admin: document check refused');
select throws_ok($$select public.admin_verification_add_note('00000000-0000-0000-0000-00000000f0b1', 'note here')$$, '42501', 'not available', 'password-only admin: note refused');
select throws_ok($$select public.admin_hq_visit_schedule('00000000-0000-0000-0000-00000000f0b3', now() + interval '1 day', null)$$, '42501', 'not available', 'password-only admin: visit refused');
select throws_ok($$select public.admin_hq_visit_record('00000000-0000-0000-0000-00000000f0b3', 'completed', 'came in')$$, '42501', 'not available', 'password-only admin: visit record refused');
select tests.back();
select tests.act('00000000-0000-0000-0000-00000000f0b1');
select throws_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-00000000f0b1', 'cnic_front', 'verified', null)$$, '42501', 'not available', 'worker: cannot check own document');
select throws_ok($$select public.admin_verification_add_note('00000000-0000-0000-0000-00000000f0b1', 'trust me')$$, '42501', 'not available', 'worker: cannot add a note');
select throws_ok($$select count(*) from public.verification_notes$$, '42501', null, 'worker: cannot read the notes table');
select throws_ok($$select count(*) from public.verification_document_reviews$$, '42501', null, 'worker: cannot read the checks table');
select throws_ok($$select count(*) from public.verification_hq_visits$$, '42501', null, 'worker: cannot read the visits table');
select tests.back();
select tests.act('00000000-0000-0000-0000-00000000f0c1');
select throws_ok($$select public.admin_hq_visit_schedule('00000000-0000-0000-0000-00000000f0b3', now() + interval '1 day', null)$$, '42501', 'not available', 'resident: cannot schedule a visit');
select tests.back();
select is(has_function_privilege('anon', 'public.admin_verification_review_document(uuid, public.document_type, text, text, timestamptz, text)', 'execute'), false, 'anon cannot check documents');
select is(has_function_privilege('anon', 'public.admin_verification_add_note(uuid, text)', 'execute'), false, 'anon cannot add notes');
select is(has_function_privilege('anon', 'public.admin_hq_visit_schedule(uuid, timestamptz, text)', 'execute'), false, 'anon cannot schedule visits');
select is(has_function_privilege('anon', 'public.admin_hq_visit_record(uuid, text, text)', 'execute'), false, 'anon cannot record visits');

-- 2. Document checks ------------------------------------------------------------------------------------------------
select tests.act('00000000-0000-0000-0000-00000000f0a1', '00000000-0000-0000-0000-0000000f0a11');
select throws_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-00000000f0b1', 'cnic_front', 'maybe', null)$$, 'P0001', 'choose verified, invalid or needs a new upload', 'an unknown verdict is refused');
select throws_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-00000000f0b1', 'cnic_front', 'invalid', ' ')$$, 'P0001', 'write what is wrong with this document', 'invalid needs a note');
select throws_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-00000000f0b1', 'utility_bill', 'verified', null)$$, 'P0001', 'this document was not uploaded', 'a missing document cannot be checked');
select throws_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-00000000f0c1', 'cnic_front', 'verified', null)$$, 'P0001', 'this application is not waiting for a decision', 'an approved account is not checked here');
select lives_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-00000000f0b1', 'cnic_front', 'verified', null)$$, 'CNIC front marked verified');
select lives_ok($$select public.admin_verification_review_document('00000000-0000-0000-0000-00000000f0b1', 'police_cert', 'needs_resubmission', 'The stamp is not readable.')$$, 'police certificate needs a new upload');
select is((public.admin_verification_queue('worker', 'pending') -> 'rows' -> 0 -> 'flags' ->> 'doc_issues')::int, 1, 'the queue counts the open document problem');
select is((public.admin_verification_queue('worker', 'pending') -> 'rows' -> 0 ->> 'code') is not null, true, 'the queue returns the person code');

-- 3. Stricter approval ----------------------------------------------------------------------------------------------
select throws_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-00000000f0b1', 'approve', null, '{"cnic":true,"photo":true,"police":true,"voice":true}')$$, 'P0001', 'cannot approve: a document is marked invalid or needs a new upload', 'a flagged document blocks approval');
select throws_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-00000000f0b2', 'approve', null, '{"cnic":true,"photo":true,"police":true,"voice":true}')$$, 'P0001', 'cannot approve: missing CNIC (both sides), profile photo, police certificate or two references, an area', 'missing documents block approval and are named');
select lives_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-00000000f0b2', 'ask_for_changes', 'Upload both CNIC sides and a photo.', '{"cnic":false}')$$, 'a worker can be asked for a new upload');
select is((select verification_status::text from tests.prof() where id = '00000000-0000-0000-0000-00000000f0b2'), 'needs_changes', 'the worker is back to needs changes');
select tests.back();
-- The worker uploads a new police certificate: the old check no longer counts.
update public.verification_documents set storage_path = '00000000-0000-0000-0000-00000000f0b1/pc2.jpg', uploaded_at = now()
 where profile_id = '00000000-0000-0000-0000-00000000f0b1' and doc_type = 'police_cert';
select tests.act('00000000-0000-0000-0000-00000000f0a1', '00000000-0000-0000-0000-0000000f0a11');
select is((public.admin_verification_detail('00000000-0000-0000-0000-00000000f0b1') -> 'doc_checks') @> '[{"type":"police_cert","stale":true}]'::jsonb, true, 'the old check is shown as made on an older file');
select is((public.admin_verification_queue('worker', 'pending') -> 'rows' -> 0 -> 'flags' ->> 'doc_issues')::int, 0, 'and it no longer counts as an open problem');
select is((public.admin_verification_detail('00000000-0000-0000-0000-00000000f0b1') -> 'duplicates' -> 0 ->> 'match'), 'cnic', 'the resident account with the same CNIC is listed');
select is((public.admin_verification_queue('worker', 'pending') -> 'rows' -> 0 -> 'flags' ->> 'duplicate')::boolean, true, 'and the queue flags it');
select is(jsonb_array_length(public.admin_verification_detail('00000000-0000-0000-0000-00000000f0b1') -> 'missing'), 0, 'nothing is missing for the complete worker');
select lives_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-00000000f0b1', 'approve', null, '{"cnic":true,"photo":true,"police":true,"voice":true}')$$, 'after the new upload the worker can be approved');

-- 4. Notes ----------------------------------------------------------------------------------------------------------
select throws_ok($$select public.admin_verification_add_note('00000000-0000-0000-0000-00000000f0b1', ' a ')$$, 'P0001', 'write a note', 'an empty note is refused');
select throws_ok($$select public.admin_verification_add_note('00000000-0000-0000-0000-00000000f0b1', repeat('x', 1001))$$, 'P0001', 'the note is too long (1000 characters at most)', 'a long note is refused');
select lives_ok($$select public.admin_verification_add_note('00000000-0000-0000-0000-00000000f0b1', '  Called the reference, all fine.  ')$$, 'a note is added (also after approval)');
select is(public.admin_verification_detail('00000000-0000-0000-0000-00000000f0b1') -> 'notes' -> 0 ->> 'body', 'Called the reference, all fine.', 'the trimmed note is returned with the detail');

-- 5. HQ visits ------------------------------------------------------------------------------------------------------
select throws_ok($$select public.admin_hq_visit_schedule('00000000-0000-0000-0000-00000000f0b1', now() + interval '1 day', null)$$, 'P0001', 'only an application asked to visit HQ can get a visit', 'no visit for an approved worker');
select throws_ok($$select public.admin_hq_visit_schedule('00000000-0000-0000-0000-00000000f0b3', now() + interval '90 days', null)$$, 'P0001', 'choose a visit time from now to 60 days ahead', 'too far ahead is refused');
select throws_ok($$select public.admin_hq_visit_record('00000000-0000-0000-0000-00000000f0b3', 'missed', 'did not come')$$, 'P0001', 'there is no scheduled visit', 'a no-show needs a scheduled visit');
select lives_ok($$select public.admin_hq_visit_schedule('00000000-0000-0000-0000-00000000f0b3', now() + interval '1 day', 'Bring the original CNIC')$$, 'a visit is scheduled');
select lives_ok($$select public.admin_hq_visit_schedule('00000000-0000-0000-0000-00000000f0b3', now() + interval '2 days', null)$$, 'and moved');
select is(jsonb_array_length(public.admin_verification_detail('00000000-0000-0000-0000-00000000f0b3') -> 'hq_visits'), 1, 'moving keeps one visit');
select is(public.admin_verification_detail('00000000-0000-0000-0000-00000000f0b3') -> 'hq_visits' -> 0 ->> 'note', 'Bring the original CNIC', 'and keeps its note');
select throws_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-00000000f0b3', 'approve', null, '{"cnic":true,"photo":true,"police":true,"voice":true}')$$, 'P0001', 'cannot approve: record the HQ visit first', 'an open visit blocks approval');
select throws_ok($$select public.admin_hq_visit_record('00000000-0000-0000-0000-00000000f0b3', 'completed', '')$$, 'P0001', 'write what happened at the visit', 'the outcome needs a note');
select lives_ok($$select public.admin_hq_visit_record('00000000-0000-0000-0000-00000000f0b3', 'completed', 'Saw the original CNIC, matches.')$$, 'the visit is recorded');
select is((public.admin_verification_detail('00000000-0000-0000-0000-00000000f0b3') -> 'hq_visits' -> 0 ->> 'status'), 'completed', 'the detail shows the visit outcome');
select lives_ok($$select public.admin_hq_visit_record('00000000-0000-0000-0000-00000000f0b3', 'completed', 'Came back with the original certificate.')$$, 'a walk-in can be recorded without scheduling');
select lives_ok($$select public.admin_decide_verification('00000000-0000-0000-0000-00000000f0b3', 'approve', null, '{"cnic":true,"photo":true,"police":true,"voice":true}')$$, 'approved after the visit');
select tests.back();

-- 6. Audit ----------------------------------------------------------------------------------------------------------
select is((select count(*)::int from public.audit_log where action = 'verification_document_checked' and record_id = '00000000-0000-0000-0000-00000000f0b1'), 2, 'document checks are audited');
select is((select count(*)::int from public.audit_log where action = 'verification_note_added'), 1, 'the note is audited');
select is((select count(*)::int from public.audit_log where action in ('hq_visit_scheduled', 'hq_visit_rescheduled', 'hq_visit_completed') and record_id = '00000000-0000-0000-0000-00000000f0b3'), 4, 'visits are audited');

select * from finish();
rollback;
