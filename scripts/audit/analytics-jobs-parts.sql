-- Times the pieces of private.analytics_jobs for 12 months on the load seed, to name the slowest one. TEST PROJECT ONLY, read-only:
-- it ends by raising PERF_RESULT (ms, the middle of 5 runs). Results: docs/ANALYTICS.md 10b.
set statement_timeout = '2min';
do $perf$
declare
  w record; k text; c text; i int; t0 timestamptz; v_dummy text; v_runs numeric[]; v_res jsonb := '{}'::jsonb; v_from text;
begin
  if exists (select 1 from public.profiles where full_name = 'SYED ABDULLAH ALI') then raise exception 'refusing: this looks like DEV'; end if;
  if (select count(*) from public.jobs) < 30000 then raise exception 'load the seed first (analytics-load-seed.sql)'; end if;
  select * into w from private.analytics_window('12m', now());
  v_from := format('from public.jobs j where j.status <> ''draft'' and j.posted_at >= %L and j.posted_at < %L', w.w_from, w.w_to);
  for k, c in select v.k, v.c from (values
      ('jobs in the period, count only', 'select count(*)::text ' || v_from),
      ('+ first quote per job', 'select count((select min(q.created_at) from public.quotes q where q.job_id = j.id))::text ' || v_from),
      ('+ closed without a visit per job', 'select count(*) filter (where exists (select 1 from public.job_events e where e.job_id = j.id and e.event_type = ''closed_no_visit''))::text ' || v_from),
      ('+ paid per job', 'select count(*) filter (where exists (select 1 from public.cash_records r where r.job_id = j.id and r.worker_recorded_at is not null))::text ' || v_from),
      ('+ reviewed per job', 'select count(*) filter (where exists (select 1 from public.reviews r where r.job_id = j.id and r.hidden_at is null))::text ' || v_from),
      ('booking speed values', 'select count(q.decided_at)::text from (select j.accepted_quote_id ' || v_from || ') j join public.quotes q on q.id = j.accepted_quote_id'),
      ('booked in the period', format('select count(*)::text from public.jobs j join public.quotes q on q.id = j.accepted_quote_id where q.decided_at >= %L and q.decided_at < %L', w.w_from, w.w_to)),
      ('paid in the period', format('select count(*)::text from public.cash_records where worker_recorded_at >= %L and worker_recorded_at < %L', w.w_from, w.w_to)),
      ('closed events in the period', format('select count(distinct job_id)::text from public.job_events where event_type in (''cancelled'', ''cancelled_by_staff'', ''expired'', ''closed_no_visit'') and created_at >= %L and created_at < %L', w.w_from, w.w_to)),
      ('whole function', format('select private.analytics_jobs(%L, %L)::text', w.w_from, w.w_to))) v(k, c)
  loop
    v_runs := '{}';
    for i in 1 .. 5 loop
      t0 := clock_timestamp();
      execute c into v_dummy;
      v_runs := v_runs || round(extract(epoch from clock_timestamp() - t0) * 1000);
    end loop;
    v_res := v_res || jsonb_build_object(k, (select percentile_cont(0.5) within group (order by x) from unnest(v_runs) x));
  end loop;
  raise exception 'PERF_RESULT %', v_res::text;
end;
$perf$;
