-- Migration 0139: System status answers faster. Same keys, same rules, same access; only how the scheduler history is read.
--
-- Why (owner, 22 Dec 2026: "very slow performance"): admin_system_status() sorted the whole of cron.job_run_details on disk (45,000 rows on
-- DEV) for every page view: 416 ms on average, 913 ms at worst. The table belongs to the platform, so no index can be added to it. The
-- newest 10,000 runs, read through its primary key, hold about a week (some 1,500 runs a day), which covers "last run" and "failed in 24
-- hours". A job that is not among them is looked up on its own.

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
          from (
            -- the newest runs of all jobs together, read backwards through the primary key
            select h.jobid, h.start_time, h.status from cron.job_run_details h order by h.runid desc limit 10000) r
         group by r.jobid
        union all
        -- a job with no run among those (it stopped long ago): its own newest run, so it still shows as late
        select q.jobid, o.start_time, o.status, 0
          from cron.job q
          cross join lateral (select h.start_time, h.status from cron.job_run_details h where h.jobid = q.jobid order by h.runid desc limit 1) o
         where q.jobname like 'dw-%'
           and not exists (select 1 from (select h.jobid from cron.job_run_details h order by h.runid desc limit 10000) n where n.jobid = q.jobid)
      ) d on d.jobid = j.jobid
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
