-- Migration 0116 (analytics speed). The monthly report must run each helper once, and the event index must exist and stay
-- partial. The answers themselves are checked by admin_analytics.test.sql (known figures for the monthly report).
begin;
select plan(5);

select is(
  (select count(*)::int from regexp_matches(pg_get_functiondef('private.analytics_month_report(timestamptz, timestamptz)'::regprocedure),
                                            '\m[jmqp] as materialized \(select private\.analytics_', 'g')),
  4, 'monthly report: each of its four helpers is materialized (runs once, not once per figure)');

select ok(
  pg_get_functiondef('private.analytics_month_report(timestamptz, timestamptz)'::regprocedure) ~* 'security definer',
  'monthly report helper is still security definer');

select has_index('public', 'job_events', 'job_events_outcome_idx', array['event_type', 'created_at'],
                 'job_events has the outcome index on (event_type, created_at)');

select ok(
  (select pg_get_indexdef(i.indexrelid) from pg_index i join pg_class c on c.oid = i.indexrelid
    where c.relname = 'job_events_outcome_idx') ~ 'WHERE',
  'the outcome index is partial (only the four outcome event types)');

select is(
  (select array_agg(privilege_type::text order by privilege_type) from information_schema.routine_privileges
    where routine_schema = 'private' and routine_name = 'analytics_month_report' and grantee in ('anon', 'authenticated', 'PUBLIC')),
  null, 'the monthly report helper is still not callable by app roles');

select * from finish();
rollback;
