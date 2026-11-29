-- Migration 0088 (29 Nov, owner): a scheduled job nobody visited can be closed automatically. OFF by default.
--
-- "Overdue" itself is not stored: both apps show a scheduled job as Overdue two hours after its agreed time and ask each side what
-- happened. The worker answers with Start job or "I could not come" (the normal cancellation request); the customer answers with
-- "Worker did not come" (the normal report, kind no_show). Staff decide those as usual, so nothing is closed by a guess.
--
-- This migration adds only the automatic last step, for jobs where nobody answered at all:
--   rule visit_auto_close_days (Settings > Jobs and booking, 0 = never, 1 to 30 days)
--   private.close_unvisited_jobs(), hourly: a SCHEDULED job (never started, so no cash and no DHA fee exists) whose agreed time is more than
--   that many days ago is closed as expired (no visit). It is skipped while a cancellation request or an open report exists on the job.
--   Both people and the admins are told. The worker cannot quote that job again: it is closed, and a new post is a new job.

create or replace function private.rule_registry()
returns table (key text, grp text, label text, def numeric, lo numeric, hi numeric, is_int boolean, ord integer)
language sql immutable set search_path = ''
as $$
  select * from (values
    ('job_expiry_hours',         'jobs',    'Open jobs expire after (hours)',                      24::numeric,  6::numeric, 168::numeric, true,  1),
    ('job_expiry_reminder_hours','jobs',    'Reminder to the resident after (hours)',              20::numeric,  1::numeric, 167::numeric, true,  2),
    ('max_job_photos',           'jobs',    'Photos per job (maximum)',                             6::numeric,  1::numeric,  10::numeric, true,  3),
    ('stuck_scheduled_hours',    'jobs',    'Scheduled job counts as stuck after (hours)',         24::numeric,  1::numeric, 168::numeric, true,  4),
    ('stuck_in_progress_hours',  'jobs',    'Job in progress counts as stuck after (hours)',       48::numeric,  1::numeric, 336::numeric, true,  5),
    ('stuck_cash_hours',         'jobs',    'Cash not recorded counts as stuck after (hours)',     48::numeric,  1::numeric, 336::numeric, true,  6),
    ('time_request_max_rounds',  'jobs',    'Times a customer can ask for another arrival time (per quote)', 3::numeric, 0::numeric, 5::numeric, true, 7),
    ('busy_estimate_window_hours','jobs',   'A busy worker must say how long the current job takes if the visit is within (hours)', 6::numeric, 1::numeric, 24::numeric, true, 8),
    ('visit_auto_close_days',     'jobs',    'Close a scheduled job nobody visited after (days, 0 = never)', 0::numeric, 0::numeric, 30::numeric, true, 9),
    ('top_rated_min_jobs',       'workers', 'Completed jobs needed for Top rated',                 10::numeric,  1::numeric, 500::numeric, true,  1),
    ('top_rated_min_rating',     'workers', 'Average rating needed for Top rated',                4.5::numeric,  1::numeric,   5::numeric, false, 2),
    ('dha_fee_percent',          'dues',    'DHA fee (% of the worker''s labour price)',           20::numeric,  0::numeric,  60::numeric, false, 1),
    ('dha_fee_min',              'dues',    'Smallest DHA fee per job (Rs)',                       50::numeric,  0::numeric, 5000::numeric, true,  2),
    ('dues_due_days',            'dues',    'Days a worker has to pay a due',                       5::numeric,  1::numeric,  30::numeric, true,  3)
  ) as t(key, grp, label, def, lo, hi, is_int, ord);
$$;

create function private.close_unvisited_jobs()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_days integer := private.setting_int('visit_auto_close_days', 0);
  v_n integer := 0;
  r record;
begin
  if v_days <= 0 then
    return 0;
  end if;
  for r in
    select j.id, j.resident_id, j.accepted_worker_id, j.title
      from public.jobs j
     where j.status = 'scheduled'
       and j.scheduled_start is not null
       and j.scheduled_start + make_interval(days => v_days) <= now()
       and not exists (select 1 from public.cancellation_requests c where c.job_id = j.id and c.status = 'pending')
       and not exists (select 1 from public.reports rp where rp.job_id = j.id and rp.status <> 'resolved')
     order by j.scheduled_start
       for update of j skip locked
  loop
    update public.jobs set status = 'expired', stuck_since = null, stuck_reason = null where id = r.id;
    perform private.record(r.id, 'closed_no_visit', null, jsonb_build_object('days', v_days));
    perform private.notify(r.resident_id, 'job_closed_no_visit', r.id, jsonb_build_object('title', r.title));
    if r.accepted_worker_id is not null then
      perform private.notify(r.accepted_worker_id, 'job_closed_no_visit', r.id, jsonb_build_object('title', r.title));
    end if;
    perform private.notify_admins('job_closed_no_visit', r.id, jsonb_build_object('days', v_days));
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;
revoke all on function private.close_unvisited_jobs() from public, anon, authenticated;

select cron.schedule('dw-close-unvisited', '15 * * * *', 'select private.close_unvisited_jobs();');

-- The customer's "job updates" switch also covers this notice.
create or replace function private.apply_push_preferences()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_wd public.worker_details;
  v_rp public.resident_preferences;
begin
  if new.push_sent_at is not null then
    return new;
  end if;

  select wd.* into v_wd
  from public.worker_details wd
  join public.profiles p on p.id = wd.profile_id
  where wd.profile_id = new.user_id and p.role = 'worker';
  if found then
    if (new.type = 'new_job' and not v_wd.notify_new_jobs)
       or (new.type = 'staff_message' and not v_wd.notify_announcements)
       or (new.type like 'report\_%' and new.type <> 'report_warning' and not v_wd.notify_report_updates)
       or (new.type not in ('new_job', 'staff_message', 'job_reminder', 'verification_decided', 'account_suspended',
                            'account_reactivated', 'report_warning', 'busy_eta_needed', 'busy_eta_expired',
                            'dues_reminder', 'dues_payment_decided', 'dues_warning', 'time_change_requested')
           and new.type not like 'report\_%' and not v_wd.notify_job_updates) then
      new.push_sent_at := now();   -- handled: send-push and the retry cron skip it; the in-app notice stays
    end if;
    return new;
  end if;

  select rp.* into v_rp
  from public.resident_preferences rp
  join public.profiles p on p.id = rp.profile_id
  where rp.profile_id = new.user_id and p.role = 'resident';
  if found then
    if (new.type in ('new_interest', 'quote_received', 'quote_revised', 'time_change_accepted', 'time_change_countered', 'time_change_declined')
        and not v_rp.notify_quotes)
       or (new.type in ('job_started', 'job_accepted', 'job_expiring', 'job_expired', 'job_stuck', 'job_cancelled',
                        'cancellation_requested', 'cancellation_declined', 'worker_replaced_by_staff', 'job_closed_no_visit') and not v_rp.notify_job_updates)
       or (new.type in ('job_completed', 'cash_collected') and not v_rp.notify_job_completed)
       or (new.type = 'rate_worker' and not v_rp.notify_review_reminders)
       or (new.type = 'staff_message' and not v_rp.notify_announcements) then
      new.push_sent_at := now();
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.apply_push_preferences() from public, anon, authenticated;
