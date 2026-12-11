-- Times every analytics, dashboard and list function as a verified admin on the load seed (analytics-load-seed.sql).
-- TEST PROJECT ONLY. Rolled back: it ends by raising PERF_RESULT with the times (ms, 3 runs each; exports once each).
-- Results of 10 and 11 Dec 2026: docs/ANALYTICS.md section 10a.
set statement_timeout = '15min';
do $perf$
declare
  v_admin uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
  v_sess uuid := gen_random_uuid();
  v_job uuid; v_worker uuid;
  v_calls text[] := array[]::text[];
  v_res jsonb := '{}'::jsonb;
  v_runs jsonb; t0 timestamptz; v_dummy text; c text; s text; r text; k text;
begin
  if exists (select 1 from public.profiles where full_name = 'SYED ABDULLAH ALI') then raise exception 'refusing: this looks like DEV'; end if;
  select id into v_job from public.jobs where status = 'reviewed' limit 1;
  select accepted_worker_id into v_worker from public.jobs where id = v_job;
  insert into auth.sessions (id, user_id) values (v_sess, v_admin);
  insert into public.admin_verified_sessions (session_id, user_id, verified_at) values (v_sess, v_admin, now());

  foreach s in array array['overview','jobs','money','quality','workers','residents','staff'] loop
    foreach r in array array['7d','30d','6m','12m','24m'] loop
      v_calls := v_calls || format('select public.admin_analytics(%L, %L)::text', s, r);
    end loop;
  end loop;
  v_calls := v_calls || format('select public.admin_analytics_monthly(%L)::text', to_char(now() - interval '1 month', 'YYYY-MM'));
  foreach r in array array['today','7d','30d','90d','this_month'] loop
    v_calls := v_calls || format('select public.admin_dashboard(%L)::text', r);
  end loop;
  v_calls := v_calls || array[
    'select public.admin_jobs_list()::text',
    'select public.admin_jobs_list(p_stage => ''overdue'')::text',
    'select public.admin_jobs_list(p_search => ''Perf job 1234'')::text',
    'select public.admin_users_list(p_role => ''worker'')::text',
    'select public.admin_users_list(p_role => ''resident'')::text',
    'select public.admin_users_list(p_role => ''resident'', p_search => ''Resident 29'')::text',
    'select public.admin_verification_queue(p_role => ''worker'', p_status => ''pending'')::text',
    'select public.admin_dues_list()::text',
    'select public.admin_reports_list()::text',
    'select public.admin_reviews_list()::text',
    'select public.admin_audit_list()::text',
    format('select public.admin_job_detail(%L)::text', v_job),
    format('select public.admin_user_detail(%L)::text', v_worker)];

  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated', 'session_id', v_sess)::text, true);
  execute 'set local role authenticated';

  foreach c in array v_calls loop
    v_runs := '[]'::jsonb;
    for i in 1 .. 3 loop
      begin
        t0 := clock_timestamp();
        execute c into v_dummy;
        v_runs := v_runs || to_jsonb(round(extract(epoch from clock_timestamp() - t0) * 1000, 1));
      exception when others then
        v_runs := v_runs || to_jsonb('ERR ' || sqlstate || ' ' || left(sqlerrm, 80));
      end;
    end loop;
    v_res := v_res || jsonb_build_object(regexp_replace(c, '^select public\.|::text$', '', 'g'), v_runs);
  end loop;
  -- exports: one run each (they count toward the 10-per-hour limit)
  foreach k in array array['jobs','workers','residents','dues','payments','audit'] loop
    begin
      t0 := clock_timestamp();
      execute format('select public.admin_analytics_export(%L, %L)::text', k, '24m') into v_dummy;
      v_res := v_res || jsonb_build_object('export ' || k || ' 24m', jsonb_build_array(round(extract(epoch from clock_timestamp() - t0) * 1000, 1), length(v_dummy)));
    exception when others then
      v_res := v_res || jsonb_build_object('export ' || k, 'ERR ' || sqlstate || ' ' || left(sqlerrm, 80));
    end;
  end loop;
  raise exception 'PERF_RESULT %', v_res::text;
end;
$perf$;
