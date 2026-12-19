-- 19 Dec 2026 (owner approved confirmation dialogs for Remove pay account, Cancel invitation and Remove staff): the database behind those
-- three buttons. Removing a staff member must (1) refuse the removed admin on every admin function at once, (2) end their sessions, (3) keep
-- their earlier audit history untouched and add one staff_removed row with the reason; cancelling an invite and removing a pay account each
-- leave an audit row. Nobody removes themselves.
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
create function tests.scalar(p_sql text) returns text language plpgsql security definer set search_path = public as $$
declare v text;
begin execute p_sql into v; return v; end $$;
grant execute on function tests.act(uuid, uuid), tests.back(), tests.scalar(text) to authenticated;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '03009990002', 'approved');
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
-- staff two has history before the removal
insert into public.audit_log (actor_id, action, table_name, record_id, reason) values
  ('00000000-0000-0000-0000-0000000000c2', 'staff_note_added', 'profiles', 'p1', 'first note'),
  ('00000000-0000-0000-0000-0000000000c2', 'job_cancelled_by_staff', 'jobs', 'j1', 'second');
create temp table before_rows as select id, action, reason, created_at from public.audit_log where actor_id = '00000000-0000-0000-0000-0000000000c2';
grant select on before_rows to authenticated;

-- 1. Staff two works before the removal
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select is(public.is_admin(), true, 'before: staff two is a code-verified admin');
select ok((select public.admin_staff_list()) is not null, 'before: staff two can use admin functions');

-- 2. Staff one removes staff two
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select throws_ok($$select public.admin_remove_staff('00000000-0000-0000-0000-0000000000c1', 'testing')$$, 'P0001', 'you cannot remove your own account', 'nobody removes themselves');
select throws_ok($$select public.admin_remove_staff('00000000-0000-0000-0000-0000000000c2', 'x')$$, 'P0001', 'write a reason (3 to 500 characters)', 'a reason is required (3 or more characters)');
select public.admin_remove_staff('00000000-0000-0000-0000-0000000000c2', 'Left the organisation');
select throws_ok($$select public.admin_remove_staff('00000000-0000-0000-0000-0000000000c2', 'Again')$$, 'P0001', 'this admin is already removed', 'removing twice is refused');
select tests.back();

-- 3. Access is gone at once
select is((select account_status::text from public.profiles where id = '00000000-0000-0000-0000-0000000000c2'), 'suspended', 'the account is suspended');
select is(tests.scalar($$select count(*) from auth.sessions where user_id = '00000000-0000-0000-0000-0000000000c2'$$), '0', 'all of their sessions are ended');
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select is(public.is_admin(), false, 'a removed admin is no longer an admin, even with the old verified session');
select throws_ok($$select public.admin_staff_list()$$, '42501', 'not available', 'admin functions refuse them');
select throws_ok($$select public.admin_dashboard('today')$$, '42501', 'not available', 'the dashboard refuses them');
select throws_ok($$select public.admin_remove_staff('00000000-0000-0000-0000-0000000000c1', 'revenge')$$, '42501', 'not available', 'they cannot remove anyone');
select throws_ok($$select public.admin_verify_code('123456')$$, '42501', 'not available', 'they cannot verify a new code and become an admin again');
select tests.back();

-- 4. History is preserved
select is((select count(*)::int from public.audit_log a join before_rows b using (id) where a.actor_id = '00000000-0000-0000-0000-0000000000c2' and a.action = b.action and a.reason is not distinct from b.reason and a.created_at = b.created_at), 2, 'their earlier audit rows are unchanged');
select is((select count(*)::int from public.audit_log where action = 'staff_removed' and record_id = '00000000-0000-0000-0000-0000000000c2'), 1, 'one staff_removed row');
select is((select actor_id::text from public.audit_log where action = 'staff_removed' and record_id = '00000000-0000-0000-0000-0000000000c2'), '00000000-0000-0000-0000-0000000000c1', 'it names who removed them');
select is((select reason from public.audit_log where action = 'staff_removed' and record_id = '00000000-0000-0000-0000-0000000000c2'), 'Left the organisation', 'it keeps the reason');
select is((select new_data ->> 'account_status' from public.audit_log where action = 'staff_removed' and record_id = '00000000-0000-0000-0000-0000000000c2'), 'suspended', 'and what changed');
select is((select count(*)::int from public.profiles where id = '00000000-0000-0000-0000-0000000000c2'), 1, 'the profile row stays (nothing is deleted)');
select throws_ok($$update public.audit_log set reason = 'edited' where action = 'staff_removed'$$, 'P0001', 'audit_log is append only', 'the audit row cannot be edited afterwards');

-- 5. Cancel an invitation
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select ok((select public.invite_staff('new.staff@test.dev')) is not null, 'an invite is created');
select tests.back();
select is(tests.scalar($$select count(*) from public.staff_invites where status = 'pending'$$), '1', 'one pending invite');
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.revoke_staff_invite((select id from public.staff_invites where status = 'pending' limit 1));
select throws_ok($$select public.revoke_staff_invite((select id from public.staff_invites where status = 'revoked' limit 1))$$, 'P0001', 'no pending invite', 'cancelling twice is refused');
select tests.back();
select is(tests.scalar($$select count(*) from public.staff_invites where status = 'revoked'$$), '1', 'the invite is kept, marked revoked (not deleted)');
select is(tests.scalar($$select count(*) from public.audit_log where action = 'staff_invite_revoked'$$), '1', 'and the cancellation is in the audit log');

-- 6. Remove a pay account: the change is audited with before and after
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select public.admin_dues_pay_accounts_save('[{"method":"jazzcash","title":"DHA Works","number":"03001234567"},{"method":"easypaisa","title":"DHA Works","number":"03007654321"}]'::jsonb);
select public.admin_dues_pay_accounts_save('[{"method":"jazzcash","title":"DHA Works","number":"03001234567"}]'::jsonb);
select tests.back();
select is(tests.scalar($$select count(*) from public.dues_pay_accounts$$), '1', 'one account is left');
select is(tests.scalar($$select jsonb_array_length(old_data -> 'accounts') from public.audit_log where action = 'dues_pay_accounts_saved' order by id desc limit 1$$), '2', 'the audit row keeps the list as it was (two accounts)');
select is(tests.scalar($$select jsonb_array_length(new_data -> 'accounts') from public.audit_log where action = 'dues_pay_accounts_saved' order by id desc limit 1$$), '1', 'and as it is now (one account)');

select * from finish();
rollback;
