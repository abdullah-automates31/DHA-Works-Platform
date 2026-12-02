-- Migration 0092 (2 Dec 2026): every switch a worker can flip now really switches the feature off.
--
-- Owner: "I toggled Available today off and still received the job. If it is off, new jobs must not appear for that worker; if it is on
-- (the default) he gets them as soon as he switches it on. Every switch in Settings must work like that: off = the feature does not work."
--
-- 1. Available today (worker_details.available_today, default on). It was only stored; nothing read it. Now:
--    - public.worker_feed shows no jobs to a worker who is not available (the jobs appear again the moment the switch is on);
--    - no 'new_job' notice is created for a worker who is not available.
--    The switch only hides NEW work: a job the worker already quoted or accepted stays in My jobs, and staff are never affected.
--
-- 2. Notification switches (0065 stopped only the PHONE push and left the notice in the Notifications list). Now a switched-off kind
--    is not created at all: no push and no entry in the Notifications list.
--      notify_new_jobs        'new_job'
--      notify_job_updates     every other job notice
--      notify_report_updates  'report_*' except report_warning
--      notify_announcements   'staff_message'
--      job_reminders          'job_reminder' (the reminder sweep already skipped them; the check is now here too, so no path can add one)
--    Never switchable, as before: verification_decided, account_suspended, account_reactivated, report_warning, busy_eta_needed,
--    busy_eta_expired. Only workers are affected; residents and staff keep every notice.
--
-- How: the existing BEFORE INSERT trigger on notifications now returns NULL (the row is skipped) for a worker, instead of stamping
-- push_sent_at. The customer branch is the current one, unchanged. Dues and time-change notices stay never-switchable.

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
    if (new.type = 'new_job' and (not v_wd.notify_new_jobs or not v_wd.available_today))
       or (new.type = 'staff_message' and not v_wd.notify_announcements)
       or (new.type = 'job_reminder' and not v_wd.job_reminders)
       or (new.type like 'report_%' and new.type <> 'report_warning' and not v_wd.notify_report_updates)
       or (new.type not in ('new_job', 'staff_message', 'job_reminder', 'verification_decided', 'account_suspended',
                            'account_reactivated', 'report_warning', 'busy_eta_needed', 'busy_eta_expired',
                            'dues_reminder', 'dues_payment_decided', 'dues_warning', 'time_change_requested')
           and new.type not like 'report_%' and not v_wd.notify_job_updates) then
      return null;   -- switched off: the notice is not created at all (no push, nothing in the Notifications list)
    end if;
    return new;
  end if;

  -- customers (migration 0086 / 20261128200000): unchanged, their switches still only stop the push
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

-- The feed: same columns as before, plus "the worker is available today" -------------------------------------------------------------
create or replace view public.worker_feed with (security_invoker = false) as
select j.id, j.code, j.status, j.title, j.description, j.category_id, c.name as category_name,
  j.phase, j.lane, j.urgency, j.preferred_date, j.window_from, j.window_to, j.voice_note_path, j.posted_at,
  j.posted_at + make_interval(hours => private.setting_int('job_expiry_hours', 24)) as expires_at,
  (select count(*) from public.job_interests i where i.job_id = j.id and i.withdrawn_at is null) as interest_count,
  (select count(*) from public.job_views v where v.job_id = j.id) as viewed_count,
  (select count(*) from public.job_photos p where p.job_id = j.id) as photo_count,
  (select p.storage_path from public.job_photos p where p.job_id = j.id order by p.sort limit 1) as thumb_path,
  (select count(*) from public.quotes q where q.job_id = j.id and q.status = 'sent') as quote_count,
  (select array_agg(t.storage_path order by t.sort)
     from (select p.storage_path, p.sort from public.job_photos p where p.job_id = j.id order by p.sort limit 2) t) as thumb_paths
from public.jobs j
join public.categories c on c.id = j.category_id
where j.status in ('open', 'interested')
  and j.posted_at > now() - make_interval(hours => (select private.setting_int('job_expiry_hours', 24)))
  and (select public.is_active_approved('worker'))
  and coalesce((select wd.available_today from public.worker_details wd where wd.profile_id = (select auth.uid())), true)
  and j.category_id in (select wc.category_id from public.worker_categories wc where wc.worker_id = (select auth.uid()))
  and j.phase in (select wa.phase from public.worker_areas wa where wa.worker_id = (select auth.uid()))
  and not exists (select 1 from public.job_interests i2 where i2.job_id = j.id and i2.worker_id = (select auth.uid()))
  and not exists (select 1 from public.quotes q2 where q2.job_id = j.id and q2.worker_id = (select auth.uid()));
