-- Migration 0136: System status shows silent failures, and the scheduler's own history is trimmed.
--
-- Why (owner brief, 22 Dec 2026): a dw-* job or send-push could stop working and nobody would notice. System status showed only the LAST run of
-- each job (a job that fails every second time looked fine half of the time, a job that stopped running kept its last "succeeded") and one
-- number for pushes that did not say whether they were still being tried.
--
-- 1. admin_system_status() keeps every key it had (the portal that is live today keeps working) and adds:
--      cron[]: active, schedule, failed_24h, late (no run for more than two of its intervals plus 5 minutes; null when that cannot be told)
--      push:   waiting (the last hour, still being retried by dw-push-retry), given_up_24h and given_up_7d (older than an hour: the retry has
--              stopped, these are never sent)
--    What push cannot show: send-push claims a row before it sends it, so a notice for a person without a device, or one Firebase refused for
--    good, counts as sent. The page says so.
-- 2. cron.job_run_details was never cleaned (about 1,500 rows a day). dw-cron-history-cleanup keeps 14 days.

-- Minutes between two runs, for the three kinds of schedule used here ("*/5 * * * *", "15 * * * *", "0 5 * * *"); null for any other.
create function private.cron_interval_minutes(p_schedule text)
returns integer
language sql immutable set search_path = ''
as $$
  select case
    when p_schedule ~ '^\*/[1-9][0-9]? \* \* \* \*$' then substring(p_schedule from '^\*/([0-9]+)')::integer
    when p_schedule ~ '^[0-9]{1,2} \* \* \* \*$' then 60
    when p_schedule ~ '^[0-9]{1,2} [0-9]{1,2} \* \* \*$' then 1440
  end;
$$;
revoke all on function private.cron_interval_minutes(text) from public, anon, authenticated;

create or replace function public.admin_system_status()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_cron jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  begin
    select coalesce(jsonb_agg(jsonb_build_object(
             'name', j.jobname, 'last_run_at', d.last_run_at, 'status', d.status,
             'active', j.active, 'schedule', j.schedule, 'failed_24h', coalesce(d.failed_24h, 0),
             'late', d.last_run_at < now() - make_interval(mins => 2 * private.cron_interval_minutes(j.schedule) + 5)
           ) order by j.jobname), '[]'::jsonb)
      into v_cron
      from cron.job j
      left join (
        select r.jobid, max(r.start_time) as last_run_at,
               (array_agg(r.status order by r.start_time desc nulls last))[1] as status,
               count(*) filter (where r.status = 'failed' and r.start_time > now() - interval '24 hours') as failed_24h
          from cron.job_run_details r
         group by r.jobid) d on d.jobid = j.jobid
     where j.jobname like 'dw-%';
  exception when others then
    v_cron := null;   -- the scheduler is not readable here: the portal says so instead of guessing
  end;
  return jsonb_build_object(
    'database_bytes', pg_database_size(current_database()),
    'storage', (select coalesce(jsonb_agg(jsonb_build_object('bucket', t.bucket_id, 'objects', t.n, 'bytes', t.b) order by t.bucket_id), '[]'::jsonb)
                  from (select bucket_id, count(*) as n, coalesce(sum((metadata ->> 'size')::bigint), 0) as b
                          from storage.objects group by bucket_id) t),
    'push', (select jsonb_build_object(
               'waiting_24h', count(*) filter (where n.created_at > now() - interval '24 hours'),
               'waiting', count(*) filter (where n.created_at > now() - interval '1 hour'),
               'given_up_24h', count(*) filter (where n.created_at <= now() - interval '1 hour' and n.created_at > now() - interval '24 hours'),
               'given_up_7d', count(*) filter (where n.created_at <= now() - interval '1 hour'),
               'last_sent_at', (select max(push_sent_at) from public.notifications))
               from public.notifications n
              where n.push_sent_at is null and n.created_at > now() - interval '7 days'),
    'active_admins', (select count(*) from public.profiles where role = 'admin' and account_status = 'active'),
    'cron', v_cron);
end;
$$;
revoke all on function public.admin_system_status() from public, anon;
grant execute on function public.admin_system_status() to authenticated;

create function private.cleanup_cron_history()
returns void
language sql security definer set search_path = ''
as $$
  delete from cron.job_run_details where start_time < now() - interval '14 days';
$$;
revoke all on function private.cleanup_cron_history() from public, anon, authenticated;
select cron.schedule('dw-cron-history-cleanup', '45 21 * * *', 'select private.cleanup_cron_history();');
