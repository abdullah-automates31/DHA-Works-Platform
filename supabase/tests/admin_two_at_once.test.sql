-- Migration 0132: a stale settings page cannot undo another admin's change, payment accounts are added and removed one at a time,
-- and a suspended worker always has a way back. Two admins (A and B) take turns; the calls are made as the app role.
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
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'admin-a@test.dev'),
  ('00000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'admin-b@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin', 'Staff A', 'admin-a@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000a2', 'admin', 'Staff B', 'admin-b@test.dev', '03009990002', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'resident', 'Rida Resident', 'res@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Ali Raza', 'w1@test.dev', '03213334444', 'approved');
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000a101', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000a102', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000a201', '00000000-0000-0000-0000-0000000000a2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000a101', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000a201', '00000000-0000-0000-0000-0000000000a2');

create function tests.a() returns void language sql as $$ select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a101') $$;
create function tests.b() returns void language sql as $$ select tests.act('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-00000000a201') $$;
grant execute on function tests.a(), tests.b() to authenticated;
create function tests.shown(p_group text) returns jsonb language sql as $$
  select jsonb_object_agg(r ->> 'key', r -> 'value') from jsonb_array_elements(public.admin_rules_get() -> p_group) r $$;
grant execute on function tests.shown(text) to authenticated;
delete from public.dues_pay_accounts where id is not null;

-- 0. Wrong callers: a password-only admin, a resident, a worker, nobody ------------------------------------------------------------
create temp table calls (sql text);
insert into calls values
  ('select public.admin_rules_save(''dues'', ''{}''::jsonb, ''{}''::jsonb)'),
  ('select public.admin_save_settings(''1092'', true, true, 7, 7, ''{}''::jsonb)'),
  ('select public.admin_dues_pay_account_add(''jazzcash'', null, ''DHA'', ''03001234567'')'),
  ('select public.admin_dues_pay_account_remove(''00000000-0000-0000-0000-0000000000b1'')');
grant select on calls to authenticated, anon;
select tests.act('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000a102');
select throws_ok(sql, '42501', 'not available', 'password-only admin: ' || sql) from calls;
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000c1');
select throws_ok(sql, '42501', 'not available', 'resident: ' || sql) from calls;
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok(sql, '42501', 'not available', 'worker: ' || sql) from calls;
select tests.back();
select ok(not has_function_privilege('anon', p, 'execute'), 'anon cannot run ' || p) from unnest(array[
  'public.admin_rules_save(text,jsonb,jsonb)', 'public.admin_save_settings(text,boolean,boolean,integer,integer,jsonb)',
  'public.admin_dues_pay_account_add(text,text,text,text)', 'public.admin_dues_pay_account_remove(uuid)']) p;

-- 1. The DHA fee: B's page is old by the time B saves -----------------------------------------------------------------------------
select tests.a();
create temp table page as select tests.shown('dues') as old;
grant all on page to authenticated;
select lives_ok($$select public.admin_rules_save('dues', (select old || '{"dha_fee_percent":20}' from page), (select old from page))$$, 'A sets the fee to 20');
create temp table b_page as select tests.shown('dues') as old;
grant all on b_page to authenticated;
select lives_ok($$select public.admin_rules_save('dues', (select old || '{"dha_fee_percent":0}' from b_page), (select old from b_page))$$, 'A sets the fee to 0 while B has the page open');
select tests.back();
select tests.b();
select throws_ok($$select public.admin_rules_save('dues', (select old from b_page), (select old from b_page))$$, 'P0001',
  'someone else changed these settings while this page was open: reload the page and check the values before you save', 'B''s old page is refused');
select is(tests.shown('dues') ->> 'dha_fee_percent', '0', 'the fee stays 0');
select throws_ok($$select public.admin_rules_save('dues', (select old from b_page), '{}'::jsonb)$$, 'P0001', null, 'an empty "expected" does not get around it');
select lives_ok($$select public.admin_rules_save('dues', tests.shown('dues') || '{"dha_fee_percent":15}', tests.shown('dues'))$$, 'after a reload B can save');
select is(tests.shown('dues') ->> 'dha_fee_percent', '15', 'and it is saved');
select lives_ok($$select public.admin_rules_save('dues', tests.shown('dues'))$$, 'the call without the third value still works (a page from before the update)');
select lives_ok($$select public.admin_rules_save('workers', tests.shown('workers') || '{"top_rated_min_rating":4.5}', tests.shown('workers'))$$, 'a rule with a decimal compares as a number');
select tests.back();

-- 2. The helpline section ----------------------------------------------------------------------------------------------------------
select tests.a();
select public.admin_save_settings('1092', true, true, 7, 7);
create temp table h as select public.admin_settings_get() - 'categories' - 'phases' as old;
grant all on h to authenticated;
select lives_ok($$select public.admin_save_settings('1092', false, true, 7, 7, (select old from h))$$, 'A hides the helpline from customers');
select tests.back();
select tests.b();
select throws_ok($$select public.admin_save_settings('1092', true, true, 10, 7, (select old from h))$$, 'P0001',
  'someone else changed these settings while this page was open: reload the page and check the values before you save', 'B''s old page is refused');
select is(public.admin_settings_get() ->> 'helpline_enabled', 'false', 'the switch stays off');
select lives_ok($$select public.admin_save_settings('1092', false, true, 10, 7, public.admin_settings_get() - 'categories' - 'phases')$$, 'after a reload B can save');

-- 3. Payment accounts ---------------------------------------------------------------------------------------------------------------
select tests.back();
select tests.a();
create temp table ids as select public.admin_dues_pay_account_add('jazzcash', null, 'DHA Works', '0300 1111111') as x, null::uuid as a, null::uuid as b;
grant all on ids to authenticated;
update ids set a = public.admin_dues_pay_account_add('EasyPaisa ', ' ', ' DHA Works ', ' 0300 2222222 ') where true;
select tests.back();
select tests.b();
update ids set b = public.admin_dues_pay_account_add('bank', 'HBL', 'DHA Works', 'PK36HABB0000001234567890') where true;
select is((select string_agg(r ->> 'number', ',') from jsonb_array_elements(public.admin_dues_pay_accounts()) r),
  '0300 1111111,0300 2222222,PK36HABB0000001234567890', 'both admins'' accounts are kept, in order and tidied');
select throws_ok($$select public.admin_dues_pay_account_add('jazzcash', null, 'DHA Works', '0300 1111111')$$, 'P0001', 'this account is already in the list', 'the same account twice is refused');
select throws_ok($$select public.admin_dues_pay_account_add('cheque', null, 'DHA Works', '12345')$$, 'P0001', 'choose how workers pay', 'an unknown way to pay');
select throws_ok($$select public.admin_dues_pay_account_add('bank', null, ' ', '12345')$$, 'P0001', 'enter the account title (up to 60 characters)', 'no title');
select throws_ok($$select public.admin_dues_pay_account_add('bank', null, 'DHA Works', '12')$$, 'P0001', 'enter the number (3 to 40 characters)', 'a short number');
select throws_ok($$select public.admin_dues_pay_account_add('bank', repeat('x', 41), 'DHA Works', '12345')$$, 'P0001', 'the name is too long (40 characters)', 'a long bank name');
select lives_ok($$select public.admin_dues_pay_account_remove((select x from ids))$$, 'B removes the first account');
select throws_ok($$select public.admin_dues_pay_account_remove((select x from ids))$$, 'P0001', 'that account is already gone: reload the page', 'removing it again says so');
select is((select string_agg(r ->> 'id', ',') from jsonb_array_elements(public.admin_dues_pay_accounts()) r), (select a || ',' || b from ids), 'only that one is gone');
select public.admin_dues_pay_account_add('other', null, 'T' || n, 'number ' || n) from generate_series(1, 4) n;
select throws_ok($$select public.admin_dues_pay_account_add('other', null, 'T', 'number 9')$$, 'P0001', 'at most 6 accounts: remove one first', 'a seventh is refused, and a removed place can be used again');
select tests.back();
select is((select string_agg(position::text, ',' order by position) from public.dues_pay_accounts), '1,2,3,4,5,6', 'the places have no gap');
select is((select count(*)::integer from public.audit_log where action = 'dues_pay_accounts_saved' and actor_id in ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2')), 8, 'every change is in the audit log');

-- 4. A suspended worker --------------------------------------------------------------------------------------------------------------
insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'w2@test.dev'), ('00000000-0000-0000-0000-0000000000b3', 'authenticated', 'authenticated', 'w3@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Stuck Worker', 'w2@test.dev', '03213334445', 'visit_hq'),
  ('00000000-0000-0000-0000-0000000000b3', 'worker', 'New Applicant', 'w3@test.dev', '03213334446', 'pending');
select tests.a();
select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', true, 'no show');
select throws_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-0000000000b1', 'check again')$$, 'P0001',
  'this account is suspended or closed: reactivate it first', 'a suspended worker cannot be sent back to verification');
select lives_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b1', false, 'sorted out')$$, 'reactivated');
select lives_ok($$select public.admin_reopen_approved('00000000-0000-0000-0000-0000000000b1', 'check again')$$, 'then it can be sent back');
select is(public.admin_user_detail('00000000-0000-0000-0000-0000000000b1') ->> 'verification_status', 'visit_hq', 'the page still opens and tells the real status');
select throws_ok($$select public.admin_user_detail('00000000-0000-0000-0000-0000000000b3')$$, 'P0001', 'no such user', 'an applicant who was never approved still has no user page');
-- somebody already in the dead end: at Visit HQ and suspended, with no approval on record
select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b2', true, 'reported');
select is(public.admin_user_detail('00000000-0000-0000-0000-0000000000b2') ->> 'account_status', 'suspended', 'a suspended worker''s page opens');
select lives_ok($$select public.admin_set_account_status('00000000-0000-0000-0000-0000000000b2', false, 'sorted out')$$, 'and staff can reactivate them');
select tests.back();
select tests.act('00000000-0000-0000-0000-0000000000b1');
select throws_ok($$select public.admin_user_detail('00000000-0000-0000-0000-0000000000b1')$$, '42501', 'not available', 'a worker still cannot call it');
select tests.back();

-- 5. One at a time (0134). Two connections cannot be used here (proved with a two-connection script on TEST); this keeps the locks in place ----
select ok((select strpos(prosrc, 'pg_advisory_xact_lock(hashtext(''admin_staff''))') between 1 and strpos(prosrc, 'for update')
             and strpos(substr(prosrc, strpos(prosrc, 'pg_advisory_xact_lock')), 'if not public.is_admin()') > 0
             from pg_proc where oid = 'public.admin_remove_staff(uuid, text)'::regprocedure), 'removing staff waits its turn, then checks the caller again');
select ok((select strpos(prosrc, 'pg_advisory_xact_lock(hashtextextended(''dues:''') between 1 and strpos(prosrc, 'for update')
             from pg_proc where oid = 'public.admin_dues_waive(uuid, text)'::regprocedure), 'waiving waits its turn, then reads the due');
select ok((select strpos(prosrc, 'pg_advisory_xact_lock(hashtextextended(''dues:''') between 1 and strpos(prosrc, 'update public.dues_payments')
             from pg_proc where oid = 'public.admin_dues_payment_decide(uuid, boolean, integer, text)'::regprocedure), 'deciding a payment uses the same lock');
select ok((select strpos(prosrc, 'pg_advisory_xact_lock(hashtextextended(''dues:''') between 1 and strpos(prosrc, 'insert into public.dues_payments')
             from pg_proc where oid = 'public.admin_dues_record_payment(uuid, integer, text, text, text)'::regprocedure), 'recording a payment uses the same lock');

select * from finish();
rollback;
