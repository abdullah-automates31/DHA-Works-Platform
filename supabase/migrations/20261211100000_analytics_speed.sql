-- Migration 0116: Analytics speed (load test of 10 and 11 Dec 2026 on the TEST project: 40,000 jobs over 24 months, the
-- smallest Supabase compute). No rule, number, grant or signature changes; the answers are identical (compared on 7 periods).
--
-- 1. The monthly report took about 1.5 s per month (3.4 s for the report with its previous month). Its four CTEs each hold
--    one helper call, and Postgres inlined them into every place a figure was read, so analytics_jobs ran about 11 times,
--    analytics_money 4 times and so on. MATERIALIZED makes each helper run once: about 160 ms per month.
-- 2. analytics_jobs and analytics_jobs_series read the cancelled, expired and closed-without-visit events by type and date,
--    and job_events had no index for that (a full scan of the largest table, twice per period). A small partial index on
--    those four event types only: analytics_jobs for 12 months 507 -> 328 ms, for 24 months 936 -> 617 ms.
--    The index covers only rows these four types write, so it adds almost nothing to the cost of other inserts.
--
-- Rollback: drop index public.job_events_outcome_idx; and re-run the analytics_month_report definition of migration 0111
-- (20261209100000_admin_analytics.sql). Both are safe on their own.

create index job_events_outcome_idx on public.job_events (event_type, created_at)
  where event_type in ('cancelled', 'cancelled_by_staff', 'expired', 'closed_no_visit');

create or replace function private.analytics_month_report(f timestamptz, t timestamptz)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with j as materialized (select private.analytics_jobs(f, t) as x),
       m as materialized (select private.analytics_money(f, t) as x),
       q as materialized (select private.analytics_quality(f, t) as x),
       p as materialized (select private.analytics_people(f, t) as x)
  select jsonb_build_object(
    'jobs_posted', (j.x ->> 'posted')::int,
    'jobs_completed', (j.x ->> 'completed')::int,
    'cohort_completed', (j.x -> 'cohort' ->> 'completed')::int,
    'cohort_cancelled', (j.x -> 'cohort' ->> 'cancelled')::int,
    'cohort_active', (j.x -> 'cohort' ->> 'active')::int,
    'completion_rate', case when (j.x ->> 'posted')::int > 0
                            then round(100.0 * (j.x -> 'cohort' ->> 'completed')::int / (j.x ->> 'posted')::int, 1) end,
    'cancellation_rate', case when (j.x ->> 'posted')::int > 0
                              then round(100.0 * (j.x -> 'cohort' ->> 'cancelled')::int / (j.x ->> 'posted')::int, 1) end,
    'cancelled', (j.x ->> 'cancelled_resident')::int + (j.x ->> 'cancelled_staff')::int,
    'expired_unbooked', (j.x ->> 'expired_unbooked')::int,
    'closed_no_visit', (j.x ->> 'closed_no_visit')::int,
    'fees_accrued', (m.x ->> 'fees_accrued')::bigint,
    'fees_collected', (m.x ->> 'fees_collected')::bigint,
    'fees_waived', (m.x ->> 'fees_waived')::bigint,
    'accepted_value', (m.x ->> 'accepted_value')::bigint,
    'workers_approved', (p.x ->> 'workers_approved')::int,
    'residents_registered', (p.x ->> 'residents_registered')::int,
    'residents_approved', (p.x ->> 'residents_approved')::int,
    'rating_avg', (q.x ->> 'rating_avg')::numeric,
    'reviews', (q.x ->> 'reviews')::int,
    'reports_filed', (q.x ->> 'reports_filed')::int)
  from j, m, q, p;
$$;
