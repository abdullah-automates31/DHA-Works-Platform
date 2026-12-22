-- Times each part of Analytics Overview (12 and 24 months) on the load seed, so the slowest one is known by name. TEST PROJECT ONLY.
-- Rolled back: it ends by raising PERF_RESULT with the times (ms, 5 runs each; the first run of each is often slower). Results: docs/ANALYTICS.md 10b.
set statement_timeout = '3min';
do $perf$
declare
  w record; r text; i int; t0 timestamptz; v_dummy text; c text; k text; v_runs jsonb; v_res jsonb := '{}'::jsonb; d text;
begin
  if exists (select 1 from public.profiles where full_name = 'SYED ABDULLAH ALI') then raise exception 'refusing: this looks like DEV'; end if;
  if (select count(*) from public.jobs) < 30000 then raise exception 'load the seed first (analytics-load-seed.sql)'; end if;
  -- The same jobs helper without the category and phase lists, which Overview throws away (created here, rolled back with the rest).
  d := pg_get_functiondef('private.analytics_jobs(timestamptz, timestamptz)'::regprocedure);
  if position('''by_category'', (select' in d) = 0 then raise exception 'analytics_jobs has changed, update this script'; end if;
  d := rtrim(left(d, position('''by_category'', (select' in d) - 1), E', \n') || E');\n$function$';
  execute replace(d, 'private.analytics_jobs(', 'private.analytics_jobs_lite(');
  foreach r in array array['12m', '24m'] loop
    select * into w from private.analytics_window(r, now());
    for k, c in
      select v.k, v.c from (values
        ('jobs now', format('select private.analytics_jobs(%L, %L)::text', w.w_from, w.w_to)),
        ('jobs now, no lists', format('select private.analytics_jobs_lite(%L, %L)::text', w.w_from, w.w_to)),
        ('jobs before', format('select private.analytics_jobs(%L, %L)::text', w.p_from, w.p_to)),
        ('jobs series', format('select private.analytics_jobs_series(%L, %L, %L)::text', w.w_from, w.w_to, w.grain)),
        ('money now', format('select private.analytics_money(%L, %L)::text', w.w_from, w.w_to)),
        ('money before', format('select private.analytics_money(%L, %L)::text', w.p_from, w.p_to)),
        ('quality now', format('select private.analytics_quality(%L, %L)::text', w.w_from, w.w_to)),
        ('quality before', format('select private.analytics_quality(%L, %L)::text', w.p_from, w.p_to)),
        ('people now', format('select private.analytics_people(%L, %L)::text', w.w_from, w.w_to)),
        ('people before', format('select private.analytics_people(%L, %L)::text', w.p_from, w.p_to)),
        ('fees now', 'select private.dashboard_fees()::text')) v(k, c)
    loop
      v_runs := '[]'::jsonb;
      for i in 1 .. 5 loop
        t0 := clock_timestamp();
        execute c into v_dummy;
        v_runs := v_runs || to_jsonb(round(extract(epoch from clock_timestamp() - t0) * 1000));
      end loop;
      v_res := v_res || jsonb_build_object(r || ' ' || k, v_runs);
    end loop;
  end loop;
  raise exception 'PERF_RESULT %', v_res::text;
end;
$perf$;
