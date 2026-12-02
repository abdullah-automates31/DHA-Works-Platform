-- Migration 0093 (2 Dec 2026): the worker can attach the material bill as soon as the job is scheduled, and the customer is told.
--
-- Owner: "As soon as a job is scheduled, Add bill photo should appear, and as soon as the worker attaches the bill the customer
-- should be notified." This widens 0047 (11 Nov), which allowed the bill only while the job was in progress.
--
--   * attach_material_bill works while the job is scheduled OR in progress (a quote with materials above 0, the worker's own job,
--     a bill path under the worker's own folder, as before). Replacing the bill is allowed until the job is completed.
--   * Every time a bill is attached or replaced the customer gets a 'bill_attached' notice (payload: job title, replaced yes/no).
--   * A customer's "Job updates" switch (0086) controls it like the other job notices; the push text is in send-push (templates.ts).
-- complete_job is unchanged: a quote with materials still needs a bill before the job can be completed.

create or replace function public.attach_material_bill(p_job_id uuid, p_bill_path text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := private.me('worker', false);
  v_job public.jobs;
  v_quote public.quotes;
  v_bill text := nullif(btrim(p_bill_path), '');
begin
  if v_bill is null then
    raise exception 'upload the material bill';
  end if;
  select * into v_job from public.jobs where id = p_job_id for update;
  if not found then
    raise exception 'this job cannot take a bill';
  end if;
  select * into v_quote from public.quotes
   where id = v_job.accepted_quote_id and worker_id = v_uid and status = 'accepted'
   for update;
  if not found or v_job.status not in ('scheduled', 'in_progress') then
    raise exception 'this job cannot take a bill';
  end if;
  if coalesce(v_quote.materials, 0) <= 0 then
    raise exception 'this quote has no materials';
  end if;
  if split_part(v_bill, '/', 1) <> v_uid::text
     or not exists (select 1 from storage.objects o where o.bucket_id = 'job-media' and o.name = v_bill) then
    raise exception 'invalid bill path';
  end if;

  update public.quotes set material_bill_path = v_bill where id = v_quote.id;
  perform private.record(p_job_id, 'bill_attached', v_uid,
    jsonb_build_object('quote_id', v_quote.id, 'replaced', v_quote.material_bill_path is not null), true);
  perform private.notify(v_job.resident_id, 'bill_attached', p_job_id,
    jsonb_build_object('title', v_job.title, 'replaced', v_quote.material_bill_path is not null));
end;
$$;

-- The customer's "Job updates" switch also covers the new notice (everything else is exactly the 0092 function).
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
                            'dues_reminder', 'dues_payment_decided', 'dues_warning', 'time_change_requested')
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
revoke all on function private.apply_push_preferences() from public, anon, authenticated;
