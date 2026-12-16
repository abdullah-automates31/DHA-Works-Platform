-- CNIC exposure sweep (owner, 17 Dec 2026: "You store CNICs, so one bad policy could leak them").
-- Fake CNICs are planted on two victims. Then, as each kind of attacker (anon, another resident, another worker, an admin
-- with a password but no emailed code), the test
--   1. reads EVERY table, view and materialised view in public that the role is granted SELECT on, and
--   2. calls EVERY function in public the role may execute: once with all arguments NULL, and once per victim with that
--      victim's id in every uuid argument,
-- and fails if a victim's full CNIC appears anywhere in what comes back. New tables, views and functions are swept
-- automatically, so a future bad policy, view or function is caught without editing this file.
-- Control: each victim reading as themself DOES find their own CNIC (proves the sweep can see a CNIC when one is exposed),
-- and a verified admin only ever sees the masked form.
begin;
select no_plan();

create schema tests;
grant usage on schema tests to anon, authenticated;
create function tests.act(p_uid uuid, p_session uuid default null) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated', 'session_id', coalesce(p_session, p_uid))::text, true);
  execute 'set local role authenticated';
end $$;
create function tests.act_anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  execute 'set local role anon';
end $$;
create function tests.back() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;
grant execute on function tests.act(uuid, uuid), tests.act_anon(), tests.back() to anon, authenticated;

-- Runs as the CURRENT role (security invoker). Returns where any of p_secrets appeared.
create function tests.sweep(p_secrets text[], p_ids uuid[]) returns text[] language plpgsql as $$
declare
  r record;
  v text;
  hits text[] := '{}';
  args text;
  id uuid;
  s text;
begin
  for r in
    select c.oid::regclass as rel
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r', 'v', 'm', 'p')
       and has_table_privilege(current_user, c.oid, 'SELECT')
  loop
    begin
      execute format('select coalesce(string_agg(x::text, ''|''), '''') from %s x', r.rel) into v;
      foreach s in array p_secrets loop
        if strpos(v, s) > 0 then hits := hits || ('read ' || r.rel::text); end if;
      end loop;
    exception when others then null; -- refused or failed: nothing leaked
    end;
  end loop;

  for r in
    select p.oid, p.oid::regprocedure::text as sig, p.proname, p.proargtypes::oid[] as types
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.prokind = 'f'
       and p.prorettype <> 'trigger'::regtype
       and has_function_privilege(current_user, p.oid, 'execute')
  loop
    foreach id in array array[null::uuid] || p_ids loop
      select string_agg(case when id is not null and t = 'uuid'::regtype then quote_literal(id) || '::uuid'
                             else 'null::' || format_type(t, null) end, ', ' order by o)
        into args from unnest(r.types) with ordinality u(t, o);
      begin
        execute format('select coalesce(string_agg(x::text, ''|''), '''') from public.%I(%s) x', r.proname, coalesce(args, '')) into v;
        foreach s in array p_secrets loop
          if strpos(coalesce(v, ''), s) > 0 then hits := hits || ('call ' || r.sig || coalesce(' with ' || id::text, ' with nulls')); end if;
        end loop;
      exception when others then null;
      end;
    end loop;
  end loop;
  return hits;
end $$;
grant execute on function tests.sweep(text[], uuid[]) to anon, authenticated;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'victim-res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'victim-w@test.dev'),
  ('00000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'attacker-res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b2', 'authenticated', 'authenticated', 'attacker-w@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'admin1@test.dev'),
  ('00000000-0000-0000-0000-0000000000c2', 'authenticated', 'authenticated', 'admin2@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status, cnic) values
  ('00000000-0000-0000-0000-0000000000a1', 'resident', 'Victim Resident', 'victim-res@test.dev', '+923001110001', 'approved', '90001-1234567-1'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Victim Worker', 'victim-w@test.dev', '+923001110002', 'approved', '90002-7654321-3'),
  ('00000000-0000-0000-0000-0000000000a2', 'resident', 'Other Resident', 'attacker-res@test.dev', '+923001110003', 'approved', '90003-1111111-5'),
  ('00000000-0000-0000-0000-0000000000b2', 'worker', 'Other Worker', 'attacker-w@test.dev', '+923001110004', 'approved', '90004-2222222-7'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin', 'Staff One', 'admin1@test.dev', '+923009990001', 'approved', null),
  ('00000000-0000-0000-0000-0000000000c2', 'admin', 'Staff Two', 'admin2@test.dev', '+923009990002', 'approved', null);
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into public.worker_categories (worker_id, category_id) values ('00000000-0000-0000-0000-0000000000b1', 1), ('00000000-0000-0000-0000-0000000000b2', 1);
insert into public.worker_areas (worker_id, phase) values ('00000000-0000-0000-0000-0000000000b1', 6), ('00000000-0000-0000-0000-0000000000b2', 6);
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-00000000c201', '00000000-0000-0000-0000-0000000000c2');
insert into public.admin_verified_sessions (session_id, user_id) values
  ('00000000-0000-0000-0000-00000000c101', '00000000-0000-0000-0000-0000000000c1');

-- A job between the victims, quoted and accepted, so the victims and the attackers have real relations to probe
-- (the victim worker can see the victim resident's name, phone and address: never the CNIC).
create function tests.make_job() returns uuid language plpgsql as $$
declare v_job uuid; v_addr uuid;
begin
  perform tests.act('00000000-0000-0000-0000-0000000000a1');
  v_addr := public.upsert_address(null, 'Home', 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, 'Fix the tap', 'The kitchen tap is leaking', 'scheduled'::public.job_urgency,
                                 (now() at time zone 'Asia/Karachi')::date + 1, null, null, null,
                                 array['00000000-0000-0000-0000-0000000000a1/p1.jpg']);
  perform public.post_job(v_job);
  perform tests.back();
  return v_job;
end $$;
create temp table t as select tests.make_job() as j;
grant select on t to anon, authenticated;
select tests.act('00000000-0000-0000-0000-0000000000b1');
select public.accept_job((select j from t), 1000, 0, null, null,
       (((now() at time zone 'Asia/Karachi')::date + 1 + time '15:00') at time zone 'Asia/Karachi'));
select tests.act('00000000-0000-0000-0000-0000000000a1');
select public.accept_quote((select id from public.resident_quotes where job_id = (select j from t)), 0::smallint);
select tests.back();

create temp table v as select
  array['90001-1234567-1', '900011234567' || '1', '90002-7654321-3', '900027654321' || '3'] as secrets,
  array['00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1']::uuid[] as ids;
grant select on v to anon, authenticated;

-- 1. Attackers find no victim CNIC anywhere they can read or call
select tests.act_anon();
select is(tests.sweep((select secrets from v), (select ids from v)), '{}'::text[], 'anon (signed out): no victim CNIC in any readable table, view or function');
select tests.act('00000000-0000-0000-0000-0000000000a2');
select is(tests.sweep((select secrets from v), (select ids from v)), '{}'::text[], 'another resident: no victim CNIC anywhere');
select tests.act('00000000-0000-0000-0000-0000000000b2');
select is(tests.sweep((select secrets from v), (select ids from v)), '{}'::text[], 'another worker: no victim CNIC anywhere');
select tests.act('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-00000000c201');
select is(tests.sweep((select secrets from v), (select ids from v)), '{}'::text[], 'an admin with a password but no emailed code: no victim CNIC anywhere');
-- the job partners see each other's contact details after acceptance, but never the CNIC
select tests.act('00000000-0000-0000-0000-0000000000b1');
select is(tests.sweep(array['90001-1234567-1', '900011234567' || '1'], (select ids from v)), '{}'::text[], 'the worker on the job: no CNIC of the resident they work for');
select tests.act('00000000-0000-0000-0000-0000000000a1');
select is(tests.sweep(array['90002-7654321-3', '900027654321' || '3'], (select ids from v)), '{}'::text[], 'the resident on the job: no CNIC of their worker');

-- 2. A verified admin sees only the masked form (90001-*******-1), never the full number
select tests.act('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000c101');
select is(tests.sweep((select secrets from v), (select ids from v)), '{}'::text[],
          'a verified admin: no full CNIC anywhere either, not even in the profiles table (0123: rows are their owner''s only)');
select is((select count(*)::int from public.profiles), 1, 'a verified admin reads only their own profiles row directly (0123)');
select is(public.admin_avatar_paths(array['00000000-0000-0000-0000-0000000000a1']::uuid[]), '{}'::jsonb, 'admin_avatar_paths: a person without a picture is left out');
select ok((public.admin_user_detail('00000000-0000-0000-0000-0000000000a1')::text) like '%90001-*******-1%', 'the admin user page gets the masked CNIC');
-- control for the function half of the sweep: it really calls functions with the victim id and reads what they return
select ok('call admin_user_detail(uuid) with 00000000-0000-0000-0000-0000000000a1' = any(tests.sweep(array['90001-*******-1'], (select ids from v))),
          'control: the sweep finds the masked CNIC through admin_user_detail(victim id)');

-- 3. Controls: the sweep does find a CNIC when one is readable (a person reading their own row)
select tests.act('00000000-0000-0000-0000-0000000000a1');
select ok('read profiles' = any(tests.sweep(array['90001-1234567-1'], '{}'::uuid[])), 'control: the victim resident finds their own CNIC in profiles');
select tests.act('00000000-0000-0000-0000-0000000000b1');
select ok('read profiles' = any(tests.sweep(array['90002-7654321-3'], '{}'::uuid[])), 'control: the victim worker finds their own CNIC in profiles');
select tests.back();

-- 4. Structural guards: no CNIC column outside profiles, no view or function body that hands it out to app roles
select is((select count(*)::int from information_schema.columns where table_schema in ('public', 'private') and column_name ilike '%cnic%'
            and not (table_schema = 'public' and table_name = 'profiles')), 0, 'no CNIC column outside public.profiles');
select is((select count(*)::int from pg_depend d join pg_rewrite r on r.oid = d.objid
            where d.refobjid = 'public.profiles'::regclass
              and d.refobjsubid = (select attnum from pg_attribute where attrelid = 'public.profiles'::regclass and attname = 'cnic')),
          0, 'no view reads profiles.cnic (a view runs with its owner''s rights and would skip RLS)');
select is(has_column_privilege('anon', 'public.profiles', 'cnic', 'SELECT'), false, 'anon has no SELECT on profiles.cnic');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'profiles' and cmd in ('SELECT', 'ALL')
            and (qual is null or qual not like '%auth.uid()%' or qual like '%is_admin%')), 0, 'every read policy on profiles is the caller''s own row only (0123: not even staff)');
select is((select public from storage.buckets where id = 'identity'), false, 'the identity bucket (CNIC photos) is private');
select is((select count(*)::int from pg_policies where schemaname = 'storage' and tablename = 'objects' and cmd in ('SELECT', 'ALL')
            and coalesce(qual, '') like '%identity%' and coalesce(qual, '') not like '%is_admin()%'), 0, 'only a verified admin may read the identity bucket');
select is((select count(*)::int from pg_policies where schemaname = 'storage' and tablename = 'objects'
            and cmd in ('UPDATE', 'DELETE') and (coalesce(qual, '') || coalesce(with_check, '')) like '%identity%'), 0,
          'nobody can overwrite or delete a CNIC photo through the API');

select * from finish();
rollback;
