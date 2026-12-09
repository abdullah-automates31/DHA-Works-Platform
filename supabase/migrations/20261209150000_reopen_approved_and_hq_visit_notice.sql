-- 0115: reopen an approved worker's verification, and tell the worker the HQ visit time (owner, 9 Dec 2026).
--
-- 1. admin_reopen_approved(p_profile, p_reason): when a genuine issue is found after approval, staff send an APPROVED
--    worker back to "Visit HQ" with a reason the worker sees. Owner decisions (9 Dec): the worker goes to Visit HQ (not
--    Needs changes), and it is REFUSED while the worker has live work: a scheduled or in-progress job (the same rule as
--    the suspension flagging, 0102) or a quote still waiting for a customer. Staff first finish, replace or cancel
--    those on the Jobs page. The worker leaves the job feed at once (the feed only serves approved workers). The step
--    is kept as a decision (visit_hq) in the history, audited, and the worker gets the usual verification notice.
-- 2. admin_hq_visit_schedule now also notifies the worker (type hq_visit_scheduled, payload: start = the visit time,
--    moved = true when an existing visit was moved). The staff note is NOT sent to the worker.

create function public.admin_reopen_approved(p_profile uuid, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_live integer;
  v_quotes integer;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_profile = v_uid then
    raise exception 'you cannot decide on your own account';
  end if;
  select * into v_p from public.profiles where id = p_profile and role = 'worker' for update;
  if not found then
    raise exception 'no such application';
  end if;
  if v_p.verification_status <> 'approved' then
    raise exception 'only an approved worker can be sent back to verification';
  end if;
  if v_reason is null or char_length(v_reason) < 3 then
    raise exception 'write a reason the worker will see';
  end if;
  if char_length(v_reason) > 500 then
    raise exception 'the reason is too long (500 characters at most)';
  end if;

  select count(*) into v_live
    from public.jobs j
   where j.status in ('scheduled', 'in_progress')
     and exists (select 1 from public.quotes q where q.job_id = j.id and q.worker_id = p_profile and q.status = 'accepted');
  if v_live > 0 then
    raise exception 'this worker has % live job(s); finish, replace or cancel them first', v_live;
  end if;
  select count(*) into v_quotes
    from public.quotes q join public.jobs j on j.id = q.job_id
   where q.worker_id = p_profile and q.status = 'sent' and j.status in ('open', 'interested', 'quoted');
  if v_quotes > 0 then
    raise exception 'this worker has % quote(s) waiting for a customer; wait for them or replace the worker first', v_quotes;
  end if;

  insert into public.verification_decisions (profile_id, decision, reason, checklist, decided_by)
  values (p_profile, 'visit_hq', v_reason, '{}'::jsonb, v_uid);
  update public.profiles
     set verification_status = 'visit_hq', verification_reason = v_reason, verification_updated_at = now()
   where id = p_profile;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, 'verification_reopened_approved', 'profiles', p_profile::text,
          jsonb_build_object('status', 'approved'), jsonb_build_object('status', 'visit_hq'), v_reason);
  perform private.notify(p_profile, 'verification_decided', null, jsonb_build_object('decision', 'visit_hq', 'reason', v_reason));
end;
$$;

revoke all on function public.admin_reopen_approved(uuid, text) from public, anon;
grant execute on function public.admin_reopen_approved(uuid, text) to authenticated;

-- 2. The visit time goes to the worker --------------------------------------------------------------------------------
create or replace function public.admin_hq_visit_schedule(p_profile uuid, p_when timestamptz, p_note text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_open public.verification_hq_visits;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_profile = v_uid then
    raise exception 'you cannot decide on your own account';
  end if;
  select * into v_p from public.profiles where id = p_profile and role in ('worker', 'resident') for update;
  if not found or v_p.verification_status = 'incomplete' then
    raise exception 'no such application';
  end if;
  if v_p.verification_status <> 'visit_hq' then
    raise exception 'only an application asked to visit HQ can get a visit';
  end if;
  if p_when is null or p_when < now() - interval '1 hour' or p_when > now() + interval '60 days' then
    raise exception 'choose a visit time from now to 60 days ahead';
  end if;
  if v_note is not null and char_length(v_note) > 500 then
    raise exception 'the note is too long (500 characters at most)';
  end if;

  select * into v_open from public.verification_hq_visits where profile_id = p_profile and status = 'scheduled';
  if found then
    update public.verification_hq_visits set scheduled_for = p_when, note = coalesce(v_note, note) where id = v_open.id;
    insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
    values (v_uid, 'hq_visit_rescheduled', 'profiles', p_profile::text,
            jsonb_build_object('scheduled_for', v_open.scheduled_for), jsonb_build_object('scheduled_for', p_when), v_note);
  else
    insert into public.verification_hq_visits (profile_id, scheduled_for, note, created_by) values (p_profile, p_when, v_note, v_uid);
    insert into public.audit_log (actor_id, action, table_name, record_id, new_data, reason)
    values (v_uid, 'hq_visit_scheduled', 'profiles', p_profile::text, jsonb_build_object('scheduled_for', p_when), v_note);
  end if;
  -- Only the time goes to the applicant; the staff note stays inside DHA.
  perform private.notify(p_profile, 'hq_visit_scheduled', null,
    jsonb_build_object('start', p_when, 'moved', v_open.id is not null));
end;
$$;

-- 3. The visit notice is always delivered, like a verification decision: a worker who switched off job updates still
--    gets it. apply_push_preferences is copied from 0093 (20261202110000) with hq_visit_scheduled added to the list of
--    notices no switch can turn off. Nothing else changes.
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
       or (new.type like 'report\_%' and new.type <> 'report_warning' and not v_wd.notify_report_updates)
       or (new.type not in ('new_job', 'staff_message', 'job_reminder', 'verification_decided', 'account_suspended',
                            'account_reactivated', 'report_warning', 'busy_eta_needed', 'busy_eta_expired',
                            'dues_reminder', 'dues_payment_decided', 'dues_warning', 'time_change_requested',
                            'hq_visit_scheduled')
           and new.type not like 'report\_%' and not v_wd.notify_job_updates) then
      return null;   -- switched off: the notice is not created at all (no push, nothing in the Notifications list)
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
                        'cancellation_requested', 'cancellation_declined', 'worker_replaced_by_staff', 'job_closed_no_visit',
                        'bill_attached') and not v_rp.notify_job_updates)
       or (new.type in ('job_completed', 'cash_collected') and not v_rp.notify_job_completed)
       or (new.type = 'rate_worker' and not v_rp.notify_review_reminders)
       or (new.type = 'staff_message' and not v_rp.notify_announcements) then
      new.push_sent_at := now();
    end if;
  end if;
  return new;
end;
$$;
