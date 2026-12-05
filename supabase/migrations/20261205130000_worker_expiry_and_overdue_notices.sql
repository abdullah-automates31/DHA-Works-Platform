-- 0098: worker notices for expiring and overdue jobs (worker-app audit items 2, 6, 7 and 8, 5 Dec 2026).
--
-- 1. The 20-hour "this open job expires soon" reminder (job_expiry_reminder_hours) used to go to the resident only. It now also goes to
--    every worker who is related to the job: a worker who showed interest (not withdrawn) or has a live sent quote. Nobody else.
--    - same notice type, 'job_expiring'; the worker push wording lives in send-push (resident wording and behaviour are unchanged);
--    - once per worker per job (checked against the notifications table, so a worker who joins at hour 21 still gets one and nobody
--      gets two); only while the job is still open-stage and not yet expired; suspended workers get none; a worker whose quote was
--      rejected gets none (private.notify refuses it); a switched-off "job updates" setting creates nothing (the notifications trigger).
-- 2. A scheduled job that becomes overdue (2 hours after the agreed time, the same fixed rule as the app's OVERDUE_HOURS) now sends the
--    assigned worker ONE push notice, 'job_overdue'. The once-only flag is jobs.worker_overdue_notified_at (same pattern as
--    worker_reminded_at), so repeated sweeps, app refreshes and several devices never repeat it. Nothing is sent for a job that is
--    not scheduled any more (cancelled, completed, expired, in progress), for a job with a pending cancellation request or an open
--    report (the same protection as the automatic closure of unvisited jobs), for a suspended worker, or for a job more than three days
--    overdue (stale: no flood after a pause). Overdue never expires or closes a job; this only informs.
-- 3. The job code is added to the expiry notices so the notice can name the job ("DW-2807").
-- Business rules untouched: the open-job expiry, the 20-hour resident reminder, visit_auto_close_days (default 0 = never) and the
-- protection of pending cancellations and open reports.

alter table public.jobs add column worker_overdue_notified_at timestamptz;

-- ---------------------------------------------------------------------------------------------------------------------------
-- The hourly open-job sweep, identical to 0011 except that the job code is added to the notice payloads.
create or replace function private.sweep_expired_jobs()
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_expiry integer := private.setting_int('job_expiry_hours', 24);
  v_remind integer := private.setting_int('job_expiry_reminder_hours', 20);
  r record;
  w record;
begin
  for r in
    select id, resident_id, title, code from public.jobs
    where status in ('open', 'interested', 'quoted') and posted_at + make_interval(hours => v_expiry) <= now()
    for update skip locked
  loop
    for w in
      select worker_id from public.job_interests where job_id = r.id and withdrawn_at is null
      union
      select worker_id from public.quotes where job_id = r.id and status = 'sent'
    loop
      perform private.notify(w.worker_id, 'job_expired', r.id, jsonb_build_object('title', r.title, 'code', r.code));
    end loop;
    update public.quotes set status = 'expired', decided_at = now() where job_id = r.id and status = 'sent';
    update public.jobs set status = 'expired' where id = r.id;
    perform private.record(r.id, 'expired', null);
    perform private.notify(r.resident_id, 'job_expired', r.id, jsonb_build_object('title', r.title, 'code', r.code));
  end loop;

  for r in
    select j.id, j.resident_id, j.title from public.jobs j
    where j.status in ('open', 'interested', 'quoted')
      and j.posted_at + make_interval(hours => v_remind) <= now()
      and not exists (select 1 from public.job_events e where e.job_id = j.id and e.event_type = 'expiry_reminder')
  loop
    perform private.record(r.id, 'expiry_reminder', null);
    perform private.notify(r.resident_id, 'job_expiring', r.id, jsonb_build_object('title', r.title));
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------------------
-- 1. The worker side of the 20-hour reminder.
create function private.send_worker_expiry_reminders()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_expiry integer := private.setting_int('job_expiry_hours', 24);
  v_remind integer := private.setting_int('job_expiry_reminder_hours', 20);
  r record;
  v_n integer := 0;
begin
  for r in
    select j.id, j.code, j.title, j.posted_at + make_interval(hours => v_expiry) as expires_at, w.worker_id
      from public.jobs j
      cross join lateral (
        select i.worker_id from public.job_interests i where i.job_id = j.id and i.withdrawn_at is null
        union
        select q.worker_id from public.quotes q where q.job_id = j.id and q.status = 'sent'
      ) w
      join public.profiles p on p.id = w.worker_id and p.role = 'worker' and p.account_status = 'active'
     where j.status in ('open', 'interested', 'quoted')
       and j.posted_at + make_interval(hours => v_remind) <= now()
       and j.posted_at + make_interval(hours => v_expiry) > now()
       and not exists (select 1 from public.notifications n
                        where n.user_id = w.worker_id and n.job_id = j.id and n.type = 'job_expiring')
  loop
    perform private.notify(r.worker_id, 'job_expiring', r.id,
      jsonb_build_object('title', r.title, 'code', r.code, 'expires_at', r.expires_at));
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;
revoke all on function private.send_worker_expiry_reminders() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------------
-- 2. The overdue push for the assigned worker, once per job.
create function private.send_overdue_notices()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  v_n integer := 0;
begin
  for r in
    select j.id, j.code, j.title, j.accepted_worker_id, j.scheduled_start
      from public.jobs j
      join public.profiles p on p.id = j.accepted_worker_id and p.role = 'worker' and p.account_status = 'active'
     where j.status = 'scheduled'
       and j.worker_overdue_notified_at is null
       and j.scheduled_start is not null
       and j.scheduled_start + interval '2 hours' <= now()
       and j.scheduled_start + interval '3 days' > now()
       and not exists (select 1 from public.cancellation_requests c where c.job_id = j.id and c.status = 'pending')
       and not exists (select 1 from public.reports rp where rp.job_id = j.id and rp.status <> 'resolved')
     order by j.scheduled_start
       for update of j skip locked
  loop
    update public.jobs set worker_overdue_notified_at = now() where id = r.id;
    perform private.notify(r.accepted_worker_id, 'job_overdue', r.id,
      jsonb_build_object('title', r.title, 'code', r.code, 'start', r.scheduled_start));
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;
revoke all on function private.send_overdue_notices() from public, anon, authenticated;

select cron.schedule('dw-worker-notices', '*/10 * * * *',
  'select private.send_worker_expiry_reminders(); select private.send_overdue_notices();');
