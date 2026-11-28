-- Migration 0083 (28 Nov): the customer app's Settings > Notifications gets switches that really work.
--
-- A resident could not turn any push off. This adds the same kind of switches workers got in 0065, one per KIND of notice a
-- resident really receives. They control PUSH only: the notice always appears in the in-app list, so nothing is hidden from the
-- resident, they just are not buzzed for it.
--
--   quotes           'new_interest', 'quote_received', 'quote_revised'        (a worker is interested, a quote came or changed)
--   job_updates      'job_started', 'job_accepted', 'job_expiring', 'job_expired', 'job_stuck', 'job_cancelled',
--                    'cancellation_requested', 'cancellation_declined', 'worker_replaced_by_staff'
--   job_completed    'job_completed', 'cash_collected'                        (the work is done, the cash is closed)
--   review_reminders 'rate_worker'                                            (please rate the worker)
--   announcements    'staff_message'                                          (a message from DHA staff)
--
-- Each kind is a POSITIVE list: a notice type that is in no list (a visit reminder, a report update, a warning, an account notice,
-- cash that needs an answer ...) is always pushed, and so is any notice type added later until someone decides which switch owns it.
-- There are no switches for "worker arrival" or promotions: the system sends no such notices, so a switch would do nothing.
--
-- Enforcement is the same BEFORE INSERT trigger as for workers: for a resident who switched a kind off it stamps push_sent_at
-- ("handled" to send-push and the retry cron), so no push is made. No Edge Function change is needed. Workers behave exactly as
-- before (the worker branch of the trigger is unchanged). Staff are never touched.
--
-- One function pair serves both apps: set_notification_preference(key, value) now accepts the caller's own role's keys, and the new
-- my_notification_preferences() returns the caller's current switches so a screen can show the real state.

create table public.resident_preferences (
  profile_id uuid primary key references public.profiles (id) on delete cascade,
  notify_quotes boolean not null default true,
  notify_job_updates boolean not null default true,
  notify_job_completed boolean not null default true,
  notify_review_reminders boolean not null default true,
  notify_announcements boolean not null default true,
  updated_at timestamptz not null default now()
);
comment on table public.resident_preferences is 'A resident''s push switches (migration 0083). No row means every switch is on. Written only through set_notification_preference.';
alter table public.resident_preferences enable row level security;
-- No policy and no grant: only the security-definer functions below touch this table.

create or replace function public.set_notification_preference(p_key text, p_value boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_value is null then
    raise exception 'choose on or off';
  end if;
  select role into v_role from public.profiles where id = v_uid;
  if v_role = 'worker' then
    -- unchanged since 0065
    perform private.me('worker', false);
    case p_key
      when 'new_jobs' then update public.worker_details set notify_new_jobs = p_value where profile_id = v_uid;
      when 'job_updates' then update public.worker_details set notify_job_updates = p_value where profile_id = v_uid;
      when 'report_updates' then update public.worker_details set notify_report_updates = p_value where profile_id = v_uid;
      when 'announcements' then update public.worker_details set notify_announcements = p_value where profile_id = v_uid;
      else raise exception 'unknown notification setting';
    end case;
  elsif v_role = 'resident' then
    if p_key not in ('quotes', 'job_updates', 'job_completed', 'review_reminders', 'announcements') then
      raise exception 'unknown notification setting';
    end if;
    insert into public.resident_preferences (profile_id) values (v_uid) on conflict (profile_id) do nothing;
    case p_key
      when 'quotes' then update public.resident_preferences set notify_quotes = p_value, updated_at = now() where profile_id = v_uid;
      when 'job_updates' then update public.resident_preferences set notify_job_updates = p_value, updated_at = now() where profile_id = v_uid;
      when 'job_completed' then update public.resident_preferences set notify_job_completed = p_value, updated_at = now() where profile_id = v_uid;
      when 'review_reminders' then update public.resident_preferences set notify_review_reminders = p_value, updated_at = now() where profile_id = v_uid;
      when 'announcements' then update public.resident_preferences set notify_announcements = p_value, updated_at = now() where profile_id = v_uid;
    end case;
  else
    raise exception 'not available' using errcode = '42501';
  end if;
end;
$$;
revoke all on function public.set_notification_preference(text, boolean) from public, anon;
grant execute on function public.set_notification_preference(text, boolean) to authenticated;

-- The caller's current switches, so a screen shows the real state (defaults on when nothing was saved).
create function public.my_notification_preferences()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_r public.resident_preferences;
  v_w public.worker_details;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  select role into v_role from public.profiles where id = v_uid;
  if v_role = 'resident' then
    select * into v_r from public.resident_preferences where profile_id = v_uid;
    return jsonb_build_object(
      'quotes', coalesce(v_r.notify_quotes, true),
      'job_updates', coalesce(v_r.notify_job_updates, true),
      'job_completed', coalesce(v_r.notify_job_completed, true),
      'review_reminders', coalesce(v_r.notify_review_reminders, true),
      'announcements', coalesce(v_r.notify_announcements, true));
  elsif v_role = 'worker' then
    select * into v_w from public.worker_details where profile_id = v_uid;
    return jsonb_build_object(
      'new_jobs', coalesce(v_w.notify_new_jobs, true),
      'job_updates', coalesce(v_w.notify_job_updates, true),
      'report_updates', coalesce(v_w.notify_report_updates, true),
      'announcements', coalesce(v_w.notify_announcements, true));
  end if;
  raise exception 'not available' using errcode = '42501';
end;
$$;
revoke all on function public.my_notification_preferences() from public, anon;
grant execute on function public.my_notification_preferences() to authenticated;

-- The trigger: the worker branch is the CURRENT body (0065 plus the dues notices added in 0071, which are never switchable); the
-- resident branch is new.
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
                            'dues_reminder', 'dues_payment_decided', 'dues_warning')
           and new.type not like 'report\_%' and not v_wd.notify_job_updates) then
      new.push_sent_at := now();   -- handled: send-push and the retry cron skip it; the in-app notice stays
    end if;
    return new;
  end if;

  -- a resident who saved a preference (no row means every switch is on)
  select rp.* into v_rp
  from public.resident_preferences rp
  join public.profiles p on p.id = rp.profile_id
  where rp.profile_id = new.user_id and p.role = 'resident';
  if found then
    if (new.type in ('new_interest', 'quote_received', 'quote_revised') and not v_rp.notify_quotes)
       or (new.type in ('job_started', 'job_accepted', 'job_expiring', 'job_expired', 'job_stuck', 'job_cancelled',
                        'cancellation_requested', 'cancellation_declined', 'worker_replaced_by_staff') and not v_rp.notify_job_updates)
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
