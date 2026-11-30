begin;
create schema tests;
grant usage on schema tests to authenticated, anon;

insert into auth.users (id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'admin@test.dev'),
  ('00000000-0000-0000-0000-0000000000c1', 'authenticated', 'authenticated', 'res@test.dev'),
  ('00000000-0000-0000-0000-0000000000b1', 'authenticated', 'authenticated', 'w1@test.dev');
insert into public.profiles (id, role, full_name, email, phone, verification_status) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin', 'Staff A', 'admin@test.dev', '03009990001', 'approved'),
  ('00000000-0000-0000-0000-0000000000c1', 'resident', 'Rida Resident', 'res@test.dev', '03001110001', 'approved'),
  ('00000000-0000-0000-0000-0000000000b1', 'worker', 'Ali Raza', 'w1@test.dev', '03213334444', 'approved');
insert into public.worker_details (profile_id) values ('00000000-0000-0000-0000-0000000000b1');
insert into public.worker_categories (worker_id, category_id) values ('00000000-0000-0000-0000-0000000000b1', 1);
insert into public.worker_areas (worker_id, phase) values ('00000000-0000-0000-0000-0000000000b1', 6);
insert into auth.sessions (id, user_id) values
  ('00000000-0000-0000-0000-00000000a101', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000a102', '00000000-0000-0000-0000-0000000000a1');
insert into public.admin_verified_sessions (session_id, user_id) values ('00000000-0000-0000-0000-00000000a101', '00000000-0000-0000-0000-0000000000a1');

-- one real job, quoted and accepted, so detail functions walk real rows
do $$
declare v_addr uuid; v_job uuid;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000c1', 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  v_addr := public.upsert_address(null, 'Home', 6::smallint, 'Lane 4', '12-C', '2nd', false);
  v_job := public.save_job_draft(null, 1::smallint, v_addr, 'Smoke job', 'Needs fixing today', 'scheduled'::public.job_urgency,
            (now() at time zone 'Asia/Karachi')::date + 1, time '14:00', time '15:00', null, array['00000000-0000-0000-0000-0000000000c1/p1.jpg']);
  perform public.post_job(v_job);
  perform set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000b1', 'role', 'authenticated')::text, true);
  perform public.accept_job(v_job, 2000);
  perform set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000c1', 'role', 'authenticated')::text, true);
  perform public.accept_quote((select id from public.resident_quotes where job_id = v_job));
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
end $$;

create temp table res (fn text, who text, outcome text, sqlstate text, msg text);
grant all on res to authenticated, anon;

do $$
declare
  f record; args text; who text; st text; m text; i int;
  v_job uuid := (select id from public.jobs where title = 'Smoke job');
  v_worker constant uuid := '00000000-0000-0000-0000-0000000000b1';
  v_res constant uuid := '00000000-0000-0000-0000-0000000000c1';
  claims jsonb; role_ text;
begin
  for f in
    select p.oid, p.proname, p.pronargs, p.pronargdefaults, p.proargnames, p.proargtypes::oid[] as types
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname like 'admin\_%' and p.prokind = 'f'
     order by p.proname
  loop
    -- build the REQUIRED arguments only (defaults fill the rest)
    args := '';
    for i in 1..(f.pronargs - f.pronargdefaults) loop
      declare nm text := coalesce(f.proargnames[i], ''); tn text := format_type(f.types[i-1], null); v text;
      begin
        v := case
          when tn = 'uuid' then case when nm ~ 'job' then quote_literal(v_job) when nm ~ 'resident' then quote_literal(v_res) else quote_literal(v_worker) end || '::uuid'
          when tn = 'text' then quote_literal('x')
          when tn in ('integer', 'smallint', 'bigint') then '1::' || tn
          when tn = 'numeric' then '1'
          when tn = 'boolean' then 'false'
          when tn = 'jsonb' then quote_literal('{}') || '::jsonb'
          when tn = 'text[]' then quote_literal('{}') || '::text[]'
          when tn like 'timestamp%' then 'now()'
          when tn = 'date' then 'current_date'
          else (select quote_literal(e.enumlabel) || '::' || tn from pg_enum e where e.enumtypid = f.types[i-1] order by e.enumsortorder limit 1)
        end;
        if v is null then args := null; exit; end if;
        args := args || case when i > 1 then ', ' else '' end || v;
      end;
    end loop;
    if args is null then
      insert into res values (f.proname, 'setup', 'skipped', '', 'unsupported argument type');
      continue;
    end if;

    foreach who in array array['admin', 'password_only_admin', 'resident', 'anon'] loop
      claims := case who
        when 'admin' then jsonb_build_object('sub', '00000000-0000-0000-0000-0000000000a1', 'role', 'authenticated', 'session_id', '00000000-0000-0000-0000-00000000a101')
        when 'password_only_admin' then jsonb_build_object('sub', '00000000-0000-0000-0000-0000000000a1', 'role', 'authenticated', 'session_id', '00000000-0000-0000-0000-00000000a102')
        when 'resident' then jsonb_build_object('sub', '00000000-0000-0000-0000-0000000000c1', 'role', 'authenticated')
        else '{}'::jsonb end;
      role_ := case when who = 'anon' then 'anon' else 'authenticated' end;
      begin
        perform set_config('request.jwt.claims', claims::text, true);
        execute 'set local role ' || role_;
        execute 'select public.' || quote_ident(f.proname) || '(' || args || ')';
        execute 'reset role';
        insert into res values (f.proname, who, 'ok', '', '');
      exception when others then
        get stacked diagnostics st = returned_sqlstate, m = message_text;
        begin execute 'reset role'; exception when others then null; end;
        insert into res values (f.proname, who, 'error', st, left(m, 160));
      end;
    end loop;
  end loop;
end $$;

-- 1. a verified admin must never hit a SQL / schema / permission error (business refusals P0001 are fine)
select 'SQL-LEVEL ERROR AS A VERIFIED ADMIN' as check, fn, sqlstate, msg from res
 where who = 'admin' and outcome = 'error' and (sqlstate not in ('P0001', '23505', '22023', '22P02', '23503', '23514', 'P0002') or msg ilike 'permission denied%')
union all
-- 2. anyone else who got a SUCCESS from an admin function (potential privilege hole; some are intended, e.g. the sign-in flow)
select 'SUCCEEDED AS ' || upper(who), fn, '', '' from res where who in ('resident', 'anon') and outcome = 'ok'
union all
select 'SUCCEEDED AS PASSWORD-ONLY ADMIN', fn, '', '' from res where who = 'password_only_admin' and outcome = 'ok'
union all
select 'SKIPPED', fn, '', msg from res where outcome = 'skipped'
union all
select 'SUMMARY', count(distinct fn)::text || ' functions', count(*)::text || ' calls', string_agg(distinct who || ':' || outcome, ' ') from res
order by 1, 2;
