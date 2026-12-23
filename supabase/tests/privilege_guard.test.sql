-- Guards against privilege drift (owner brief, 22 Dec 2026). It reads the catalogue only.
--   * every public view and its security_invoker setting is listed here: a new view fails until somebody decides its setting
--   * every column of public.quotes the worker app reads is granted to authenticated, and only the listed ones are not
--   * a signed-out caller (anon) holds nothing, except the functions listed
--   * every admin_* function runs as its owner with a fixed search_path and is closed to anon and public
-- The same facts can be read from a hosted project with scripts/audit/check-db-parity.cjs.
begin;
select no_plan();

-- 1. Views. They run with the owner's rights on purpose (0010): they hide columns the table policies cannot hide. On hosted DEV they once
--    drifted to invoker rights and a worker could no longer read a cancelled job (0108).
select set_eq(
  $$select c.relname || ' ' || coalesce((select option_value from pg_options_to_table(c.reloptions) where option_name = 'security_invoker'), 'not set')
      from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('v', 'm')$$,
  array['categories_with_counts false', 'resident_jobs false', 'resident_quotes false', 'worker_feed false', 'worker_jobs false'],
  'every public view is listed here with its security_invoker setting');

-- 2. quotes has column-level grants (0072): a new column is unreadable until it is granted (0087 was that bug).
--    scripts/quote-columns.test.mjs checks that this list holds every column the worker app selects.
create temp table app_reads (col text);
insert into app_reads values
  ('id'), ('job_id'), ('created_at'), ('status'), ('labour'), ('materials'), ('materials_note'), ('total'), ('price_revisions'),
  ('visit_start'), ('visit_end'), ('material_bill_path'), ('busy_eta_pending');
select ok(coalesce(has_column_privilege('authenticated', 'public.quotes', a.attname, 'SELECT'), false), 'the worker app can read quotes.' || r.col)
  from app_reads r left join pg_attribute a on a.attrelid = 'public.quotes'::regclass and a.attname = r.col and not a.attisdropped;
select set_eq(
  $$select attname::text from pg_attribute where attrelid = 'public.quotes'::regclass and attnum > 0 and not attisdropped
      and not has_column_privilege('authenticated', 'public.quotes', attname, 'SELECT')$$,
  array['dha_fee', 'reject_reason'], 'only the DHA fee and the reason of a rejection are hidden on quotes: a new column needs a grant or a place in this list');
-- jobs and cancellation_requests have column-level grants too since 0145: the other person on a job must not read a report or the reason of a request
select set_eq(
  $$select attname::text from pg_attribute where attrelid = 'public.jobs'::regclass and attnum > 0 and not attisdropped
      and not has_column_privilege('authenticated', 'public.jobs', attname, 'SELECT')$$,
  array['under_review_reason', 'cancel_reason', 'cancelled_by'], 'the staff flag and the cancellation text are hidden on jobs');
select set_eq(
  $$select attname::text from pg_attribute where attrelid = 'public.cancellation_requests'::regclass and attnum > 0 and not attisdropped
      and not has_column_privilege('authenticated', 'public.cancellation_requests', attname, 'SELECT')$$,
  array['reason_code', 'details', 'decided_by', 'decision_note'], 'the reason and the decision are hidden on cancellation requests');
select is(has_table_privilege('authenticated', 'public.quotes', p), false, 'authenticated has no table-wide ' || p || ' on quotes')
  from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p;
select is(has_any_column_privilege('authenticated', 'public.quotes', p), false, 'nor ' || p || ' on any single column')
  from unnest(array['INSERT', 'UPDATE']) p;

-- 3. A signed-out caller
select is_empty(
  $$select c.relname from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v', 'm', 'p', 'f')
      and (has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE') or has_any_column_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE'))$$,
  'anon can read or write no public table or view, not even one column');
select is_empty(
  $$select c.relname from pg_class c where c.relnamespace = 'public'::regnamespace and case when c.relkind = 'S' then has_sequence_privilege('anon', c.oid, 'USAGE, SELECT, UPDATE') else false end$$,
  'nor use a sequence');
select is_empty(
  $$select r || ' ' || c.relname from unnest(array['authenticated', 'service_role']) r, pg_class c where c.relnamespace = 'public'::regnamespace
      and c.relname <> 'categories_id_seq'
      and case when c.relkind = 'S' then has_sequence_privilege(r, c.oid, 'USAGE, SELECT, UPDATE') else false end$$,
  'signed-in users and the service role use no sequence except the one for adding a category (0138)');
create sequence public.zz_new_seq;
select is(has_sequence_privilege(r, 'public.zz_new_seq', 'USAGE, SELECT, UPDATE'), false, 'a new sequence is closed to ' || r || ' (0138)')
  from unnest(array['anon', 'authenticated', 'service_role']) r;
select is_empty(
  $$select p.oid::regprocedure::text from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prorettype <> 'trigger'::regtype
      and has_function_privilege('anon', p.oid, 'execute')
      and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
      and p.oid::regprocedure::text <> all (array['check_staff_invite(text,text)'])$$,
  'nor run a function, except the invite check a new staff member needs before they have an account (0049)');
-- Some private helpers still have Postgres' default right to run (18 of them on 22 Dec 2026). What keeps them closed is the schema itself:
-- no app role may enter it, so nobody can call them by name. Trigger functions cannot be called at all.
select is(has_schema_privilege(r, 'private', 'usage'), false, r || ' cannot enter the private schema')
  from unnest(array['anon', 'authenticated', 'service_role']) r;

-- 4. Staff functions
select is_empty(
  $$select p.oid::regprocedure::text from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'admin\_%'
      and (not p.prosecdef or not exists (select 1 from unnest(p.proconfig) s where s like 'search_path=%'))$$,
  'every admin_ function is security definer with a fixed search_path');
select ok((select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'admin\_%') > 50, 'and there are staff functions to check');

select * from finish();
rollback;
