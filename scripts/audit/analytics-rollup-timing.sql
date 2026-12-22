-- Overview with and without the daily table (0141) on the load seed, ms, 3 runs each, and proof that both give the same answer. TEST PROJECT ONLY.
-- Load analytics-load-seed.sql first. Rolled back: it ends by raising PERF_RESULT. Results: docs/ANALYTICS.md 10b.
set statement_timeout = '3min';
do $perf$
declare
  v_admin uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1'; v_sess uuid := gen_random_uuid();
  v_res jsonb := '{}'; v_runs numeric[]; t0 timestamptz; v_j jsonb; v_off jsonb; r text; s text; m text;
begin
  if exists (select 1 from public.profiles where full_name = 'SYED ABDULLAH ALI') then raise exception 'refusing: this looks like DEV'; end if;
  if (select count(*) from public.jobs) < 30000 then raise exception 'load the seed first (analytics-load-seed.sql)'; end if;
  insert into auth.sessions (id, user_id) values (v_sess, v_admin);
  insert into public.admin_verified_sessions (session_id, user_id, verified_at) values (v_sess, v_admin, now());
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated', 'session_id', v_sess)::text, true);
  t0 := clock_timestamp();
  perform private.refresh_analytics_daily(true);
  v_res := v_res || jsonb_build_object('full rebuild', round(extract(epoch from clock_timestamp() - t0) * 1000), 'rows', (select count(*) from private.analytics_daily));
  foreach m in array array['off', 'on', 'on, 30 changed days', 'on, 30 more over 2 years'] loop
    update public.app_settings set value = to_jsonb(m <> 'off') where key = 'analytics_rollup_enabled';
    if m like '%more%' then
      insert into private.analytics_dirty select private.karachi_day(now()) - 23 * g from generate_series(1, 30) g;
    elsif m like '%changed%' then
      -- 30 days spread over the last 60, the worst case for the live part
      insert into private.analytics_dirty select private.karachi_day(now()) - 2 * g from generate_series(1, 30) g;
    end if;
    foreach r in array array['7d', '30d', '12m', '24m'] loop
      v_runs := '{}';
      for i in 1 .. 3 loop
        t0 := clock_timestamp();
        v_j := public.admin_analytics('overview', r);
        v_runs := v_runs || round(extract(epoch from clock_timestamp() - t0) * 1000);
      end loop;
      v_res := v_res || jsonb_build_object(r || ' ' || m, to_jsonb(v_runs));
      if m = 'off' then v_off := coalesce(v_off, '{}') || jsonb_build_object(r, v_j);
      else v_res := v_res || jsonb_build_object(r || ' ' || m || ' same answer', v_off -> r = v_j); end if;
    end loop;
  end loop;
  t0 := clock_timestamp();
  perform private.refresh_analytics_daily(false);
  v_res := v_res || jsonb_build_object('nightly run, 30 changed days', round(extract(epoch from clock_timestamp() - t0) * 1000));
  raise exception 'PERF_RESULT %', v_res::text;
end;
$perf$;
