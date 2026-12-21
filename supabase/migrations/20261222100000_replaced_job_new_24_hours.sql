-- 0131: a job whose worker was replaced starts a new 24 hours, and a quote whose visit time has passed cannot be accepted.
--
-- 1. replace_worker and admin_job_replace_worker reopened a job without restarting the expiry clock, so a job posted more than 24 hours
--    earlier was hidden from workers at once and then expired by the hourly sweep. jobs.open_since is the time the job went back to the
--    market; every expiry rule reads coalesce(open_since, posted_at). posted_at itself is NOT changed: Analytics counts jobs by it.
-- 2. A reopened job whose chosen day is over (or has less than two hours left) could not be quoted at all, because the arrival time must
--    be on that day. The day moves to today, or to tomorrow late in the evening. The customer still agrees to the exact time.
-- 3. The old visit's flags no longer follow the job to the next worker: stuck, "worker_suspended" and the overdue notice mark. A review
--    flag that comes from a report (report_unsafe, report_cash_price) stays when the customer replaces the worker: staff clear it.
-- 4. accept_quote refuses a quote whose visit time has already passed.

alter table public.jobs add column open_since timestamptz;
comment on column public.jobs.open_since is 'When the job went back to the market after its worker was replaced (0131); null = never. Expiry counts from here, statistics from posted_at.';

-- Jobs that are back on the market right now after a replacement
update public.jobs j
   set open_since = e.at, stuck_since = null, stuck_reason = null
  from (select job_id, max(created_at) as at from public.job_events
         where event_type in ('worker_replaced', 'worker_replaced_by_staff') group by job_id) e
 where e.job_id = j.id and j.status in ('open', 'interested', 'quoted');

-- The day a reopened job is offered for: the customer's day, or the next possible one when that day is over.
create function private.reopened_day(p_day date)
returns date
language sql stable set search_path = ''
as $$
  select case when p_day is null then null
              else greatest(p_day, ((now() + interval '2 hours') at time zone 'Asia/Karachi')::date) end;
$$;
revoke all on function private.reopened_day(date) from public, anon, authenticated;

-- A new visit time or a new worker starts with clean reminder marks ----------------------------------------------------------
CREATE OR REPLACE FUNCTION private.reset_job_reminder()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if new.scheduled_start is distinct from old.scheduled_start or new.accepted_worker_id is distinct from old.accepted_worker_id then
    new.worker_reminded_at := null;
    new.worker_overdue_notified_at := null;
  end if;
  return new;
end;
$function$;

-- Replacing the worker --------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.replace_worker(p_job_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('resident', false);
  v_job public.jobs;
  v_worker uuid;
begin
  select * into v_job from public.jobs where id = p_job_id and resident_id = v_uid for update;
  if not found then
    raise exception 'job not found';
  end if;
  if v_job.status <> 'scheduled' then
    raise exception 'the worker can only be replaced before the work starts';
  end if;
  if exists (select 1 from public.cancellation_requests where job_id = p_job_id and status = 'pending') then
    raise exception 'a cancellation request is already waiting for review';
  end if;

  v_worker := v_job.accepted_worker_id;

  -- The replaced worker's quote is closed. Other quotes were set to 'not_selected' when this one was
  -- accepted; they stay closed, so workers quote again on the reopened job.
  update public.quotes
     set status = 'rejected', reject_reason = p_reason, decided_at = now()
   where id = v_job.accepted_quote_id;

  update public.jobs
     set status = 'open',
         accepted_quote_id = null, accepted_worker_id = null,
         scheduled_start = null, scheduled_end = null,
         open_since = now(), preferred_date = private.reopened_day(preferred_date),
         stuck_since = null, stuck_reason = null,
         under_review_reason = case when under_review_reason = 'worker_suspended' then null else under_review_reason end
   where id = p_job_id;

  -- The replaced worker must not count as interested any more, otherwise the stage below would
  -- still see their live interest. They also cannot come back: express_interest and submit_quote
  -- already refuse a worker who has a 'rejected' quote on the job (checked on DEV, 2026-11-02),
  -- which is exactly the status set above.
  update public.job_interests set withdrawn_at = now()
   where job_id = p_job_id and worker_id = v_worker and withdrawn_at is null;

  -- Back to 'open', or 'interested' if other workers still have a live interest in the job.
  perform private.recompute_job_stage(p_job_id);
  -- Push trail: the reopened job goes out again to matching workers, never to the replaced one.
  perform private.notify_matching_workers(p_job_id);

  if v_worker is not null then
    -- Re-uses the existing notification type so the worker app needs no change.
    perform private.notify(v_worker, 'quote_rejected', p_job_id, jsonb_build_object('title', v_job.title));
  end if;
    perform private.record(p_job_id, 'worker_replaced', v_uid, jsonb_build_object('reason', p_reason), true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_job_replace_worker(p_job uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_job public.jobs;
  v_worker uuid;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if v_reason is null or char_length(v_reason) < 3 or char_length(v_reason) > 500 then
    raise exception 'write a reason (3 to 500 characters)';
  end if;
  select * into v_job from public.jobs where id = p_job for update;
  if not found then
    raise exception 'no such job';
  end if;
  if v_job.status <> 'scheduled' then
    raise exception 'the worker can only be replaced before the work starts';
  end if;
  if exists (select 1 from public.cancellation_requests where job_id = p_job and status = 'pending') then
    raise exception 'decide the cancellation request first';
  end if;
  v_worker := v_job.accepted_worker_id;
  update public.quotes set status = 'rejected', reject_reason = v_reason, decided_at = now() where id = v_job.accepted_quote_id;
  update public.jobs
     set status = 'open', accepted_quote_id = null, accepted_worker_id = null, scheduled_start = null, scheduled_end = null,
         under_review_reason = null, stuck_since = null, stuck_reason = null,
         open_since = now(), preferred_date = private.reopened_day(preferred_date)
   where id = p_job;
  update public.job_interests set withdrawn_at = now() where job_id = p_job and worker_id = v_worker and withdrawn_at is null;
  perform private.recompute_job_stage(p_job);
  perform private.notify_matching_workers(p_job);
  if v_worker is not null then
    perform private.notify(v_worker, 'quote_rejected', p_job, jsonb_build_object('title', v_job.title));
  end if;
  perform private.notify(v_job.resident_id, 'worker_replaced_by_staff', p_job, jsonb_build_object('title', v_job.title));
  insert into public.job_events (job_id, event_type, actor_id, resident_only) values (p_job, 'worker_replaced_by_staff', v_uid, true);
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, reason)
  values (v_uid, 'job_worker_replaced_by_staff', 'jobs', p_job::text, jsonb_build_object('worker', v_worker), v_reason);
end;
$function$;

-- Accepting a quote -----------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.accept_quote(p_quote_id uuid, p_revision smallint DEFAULT NULL::smallint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('resident');
  v_job_id uuid;
  v_job public.jobs;
  v_quote public.quotes;
  v_start timestamptz;
  v_end timestamptz;
  r record;
begin
  select job_id into v_job_id from public.quotes where id = p_quote_id;
  if v_job_id is null then
    raise exception 'quote not found';
  end if;
  -- Lock the job first so two concurrent accepts (or an accept and a revise) serialise.
  select * into v_job from public.jobs where id = v_job_id and resident_id = v_uid for update;
  if not found then
    raise exception 'quote not found';
  end if;
  if v_job.status not in ('interested', 'quoted') then
    raise exception 'this job can no longer accept a quote';
  end if;
  select * into v_quote from public.quotes where id = p_quote_id;
  if v_quote.status <> 'sent' then
    raise exception 'this quote is no longer available';
  end if;
  if v_quote.busy_eta_pending then
    raise exception 'the worker has not said yet how long their current job will take';
  end if;
  if exists (select 1 from public.quote_time_requests where quote_id = p_quote_id and status = 'pending') then
    raise exception 'the worker has not answered your request for another time yet';
  end if;
  if p_revision is not null and v_quote.revision <> p_revision then
    raise exception 'the worker changed the quote';
  end if;
  if not exists (select 1 from public.profiles
                 where id = v_quote.worker_id and verification_status = 'approved' and account_status = 'active') then
    raise exception 'this worker is no longer available';
  end if;

  -- 0131: a visit cannot be booked in the past
  if v_quote.visit_start <= now() then
    raise exception 'the visit time on this quote has already passed: ask for another time or choose another worker';
  end if;

  -- The quote's time is the booking; quotes without one fall back to the customer's day.
  if v_quote.visit_start is not null then
    v_start := v_quote.visit_start;
    v_end := v_quote.visit_end;
  else
    select vv.visit_start, vv.visit_end into v_start, v_end from private.job_visit(v_job) vv;
  end if;

  update public.quotes set status = 'accepted', decided_at = now() where id = p_quote_id;
  for r in
    update public.quotes set status = 'not_selected', decided_at = now()
    where job_id = v_job_id and status = 'sent' and id <> p_quote_id
    returning worker_id
  loop
    perform private.notify(r.worker_id, 'quote_not_selected', v_job_id, jsonb_build_object('title', v_job.title));
  end loop;

  update public.jobs set status = 'scheduled', accepted_quote_id = p_quote_id, accepted_worker_id = v_quote.worker_id,
    scheduled_start = v_start, scheduled_end = v_end
  where id = v_job_id;
  -- After "Replace worker" the earlier worker's cash row is still there (agreed_amount is write-once). Nobody can have
  -- entered an amount on a job that never started, so the stale row is replaced.
  delete from public.cash_records
   where job_id = v_job_id and worker_amount is null and resident_amount is null;
  insert into public.cash_records (job_id, agreed_amount) values (v_job_id, v_quote.total);

  perform private.record(v_job_id, 'quote_accepted', v_uid,
    jsonb_build_object('total', v_quote.total, 'revision', v_quote.revision), true);
  perform private.record(v_job_id, 'scheduled', v_uid, jsonb_build_object('start', v_start, 'end', v_end));
  perform private.notify(v_quote.worker_id, 'quote_accepted', v_job_id,
    jsonb_build_object('title', v_job.title, 'start', v_start));
end;
$function$;

-- Everything that counts the 24 hours ------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.accept_job(p_job_id uuid, p_labour integer, p_materials integer DEFAULT 0, p_materials_note text DEFAULT NULL::text, p_note text DEFAULT NULL::text, p_visit_start timestamp with time zone DEFAULT NULL::timestamp with time zone, p_visit_end timestamp with time zone DEFAULT NULL::timestamp with time zone, p_busy_eta_minutes integer DEFAULT NULL::integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_busy boolean;
  v_uid uuid := private.me('worker');
  v_job public.jobs;
  v_expiry integer := private.setting_int('job_expiry_hours', 24);
  v_quote_id uuid;
  v_total integer;
  v_start timestamptz;
  v_end timestamptz;
begin
  perform private.lock_worker_jobs(v_uid);
  v_busy := private.worker_has_job_in_progress(v_uid);
  if p_busy_eta_minutes is not null and (p_busy_eta_minutes < 5 or p_busy_eta_minutes > 4320) then
    raise exception 'the time left on your current job must be between 5 minutes and 3 days';
  end if;
  -- One unanswered quote from before 0058 at a time (nothing creates a new one any more).
  if exists (select 1 from public.quotes where worker_id = v_uid and busy_eta_pending and status = 'sent') then
    raise exception 'tell the customer how long your current job will take on your other quote first';
  end if;
  -- Lock the job first: two workers claiming at the same moment serialise here and the second one finds it quoted.
  select * into v_job from public.jobs where id = p_job_id for update;
  if not found
     or v_job.status not in ('open', 'interested')
     or v_job.accepted_worker_id is not null
     or exists (select 1 from public.quotes where job_id = p_job_id and status = 'sent')
     or not public.worker_matches_job(v_job.category_id, v_job.phase) then
    raise exception 'this job is not available';
  end if;
  if coalesce(v_job.open_since, v_job.posted_at) + make_interval(hours => v_expiry) < now() then
    raise exception 'this job has expired';
  end if;
  -- A worker the customer replaced (or rejected) on this job can never take it again.
  if exists (select 1 from public.quotes where job_id = p_job_id and worker_id = v_uid and status = 'rejected') then
    raise exception 'the resident did not accept your quote on this job';
  end if;
  -- ... and neither can a worker who declined to go ahead after the customer asked for another time.
  if exists (select 1 from public.quotes q join public.quote_time_requests r on r.quote_id = q.id
              where q.job_id = p_job_id and q.worker_id = v_uid and r.status = 'declined') then
    raise exception 'you declined this job';
  end if;
  if coalesce(p_labour, 0) < 0 or coalesce(p_materials, 0) < 0 then
    raise exception 'amounts cannot be negative';
  end if;
  if coalesce(p_labour, 0) + coalesce(p_materials, 0) <= 0 then
    raise exception 'enter a price';
  end if;

  -- The arrival time is the worker's proposal on the customer's day. A job posted before this change with a customer-chosen time
  -- (window_from) keeps that time when the worker sends none; an old job with no day is quoted without a time.
  if v_job.preferred_date is not null then
    if p_visit_start is not null then
      perform private.check_arrival_time(v_job, p_visit_start);
      v_start := p_visit_start;
    elsif v_job.window_from is not null then
      select vv.visit_start into v_start from private.job_visit(v_job) vv;
      if v_start <= now() then
        raise exception 'the visiting time the customer chose has already passed';
      end if;
    else
      raise exception 'choose the time you will arrive';
    end if;
  end if;
  if v_start is null and v_busy then
    raise exception 'this job has no visiting time, so you cannot take it while you are working on another job';
  end if;
  v_end := case when v_start is not null then v_start + interval '1 hour' end;
  -- A busy worker must say how long the current job will take only when the visit is soon enough that the current job
  -- could still be running (within busy_estimate_window_hours, default 6). A visit later than that needs no answer.
  if v_busy and v_start is not null and p_busy_eta_minutes is null
     and v_start <= now() + make_interval(hours => private.setting_int('busy_estimate_window_hours', 6)) then
    raise exception 'tell the customer how long your current job will take, because this visit is soon';
  end if;

  update public.job_interests set withdrawn_at = now()
   where job_id = p_job_id and worker_id <> v_uid and withdrawn_at is null;

  insert into public.quotes (job_id, worker_id, labour, materials, materials_note, other_amount, note, status,
                             visit_start, visit_end, busy_eta_minutes, busy_eta_pending)
  values (p_job_id, v_uid, p_labour, coalesce(p_materials, 0), p_materials_note, 0, p_note, 'sent',
          v_start, v_end, case when v_busy then p_busy_eta_minutes end, false)
  returning id, total into v_quote_id, v_total;

  update public.jobs set status = 'quoted' where id = p_job_id;

  perform private.record(p_job_id, 'quote_sent', v_uid,
    jsonb_build_object('total', v_total, 'visit_start', v_start, 'visit_end', v_end), true);
  perform private.notify(v_job.resident_id, 'quote_received', p_job_id,
    jsonb_build_object('title', v_job.title, 'quote_id', v_quote_id, 'busy_eta_minutes', case when v_busy then p_busy_eta_minutes end));
  return v_quote_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.submit_quote(p_job_id uuid, p_labour integer, p_visit_start timestamp with time zone DEFAULT NULL::timestamp with time zone, p_visit_end timestamp with time zone DEFAULT NULL::timestamp with time zone, p_materials integer DEFAULT 0, p_materials_note text DEFAULT NULL::text, p_other_amount integer DEFAULT 0, p_other_note text DEFAULT NULL::text, p_note text DEFAULT NULL::text, p_material_bill_path text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('worker');
  v_job public.jobs;
  v_id uuid;
  v_expiry integer := private.setting_int('job_expiry_hours', 24);
  v_bill text := nullif(btrim(p_material_bill_path), '');
begin
  if private.worker_has_job_in_progress(v_uid) then
    raise exception 'finish the job you have started before taking another';
  end if;
  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or v_job.status not in ('interested', 'quoted')
     or not public.worker_matches_job(v_job.category_id, v_job.phase) then
    raise exception 'this job is not available for quotes';
  end if;
  if coalesce(v_job.open_since, v_job.posted_at) + make_interval(hours => v_expiry) < now() then
    raise exception 'this job has expired';
  end if;
  if not exists (select 1 from public.job_interests where job_id = p_job_id and worker_id = v_uid and withdrawn_at is null) then
    raise exception 'show interest in the job before sending a quote';
  end if;
  if exists (select 1 from public.quotes where job_id = p_job_id and worker_id = v_uid and status = 'rejected') then
    raise exception 'the resident did not accept your quote on this job';
  end if;
  if exists (select 1 from public.quotes where job_id = p_job_id and worker_id = v_uid and status = 'sent') then
    raise exception 'you already sent a quote; withdraw it first';
  end if;
  if v_bill is not null and split_part(v_bill, '/', 1) <> v_uid::text then
    raise exception 'invalid bill path';
  end if;

  insert into public.quotes (job_id, worker_id, labour, materials, materials_note, other_amount, other_note,
                             visit_start, visit_end, note, material_bill_path)
  values (p_job_id, v_uid, p_labour, coalesce(p_materials, 0), p_materials_note, coalesce(p_other_amount, 0),
          p_other_note, null, null, p_note,
          case when coalesce(p_materials, 0) > 0 then v_bill end)
  returning id into v_id;
  perform private.recompute_job_stage(p_job_id);
  perform private.record(p_job_id, 'quote_sent', v_uid, '{}'::jsonb, true);
  perform private.notify(v_job.resident_id, 'quote_received', p_job_id, jsonb_build_object('title', v_job.title, 'quote_id', v_id));
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION private.sweep_expired_jobs()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_expiry integer := private.setting_int('job_expiry_hours', 24);
  v_remind integer := private.setting_int('job_expiry_reminder_hours', 20);
  r record;
  w record;
begin
  for r in
    select id, resident_id, title, code from public.jobs
    where status in ('open', 'interested', 'quoted') and coalesce(open_since, posted_at) + make_interval(hours => v_expiry) <= now()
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
      and coalesce(j.open_since, j.posted_at) + make_interval(hours => v_remind) <= now()
      and not exists (select 1 from public.job_events e where e.job_id = j.id and e.event_type = 'expiry_reminder'
                        and e.created_at >= coalesce(j.open_since, j.posted_at))
  loop
    perform private.record(r.id, 'expiry_reminder', null);
    perform private.notify(r.resident_id, 'job_expiring', r.id, jsonb_build_object('title', r.title));
  end loop;
end;
$function$;

CREATE OR REPLACE FUNCTION private.send_worker_expiry_reminders()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_expiry integer := private.setting_int('job_expiry_hours', 24);
  v_remind integer := private.setting_int('job_expiry_reminder_hours', 20);
  r record;
  v_n integer := 0;
begin
  for r in
    select j.id, j.code, j.title, coalesce(j.open_since, j.posted_at) + make_interval(hours => v_expiry) as expires_at, w.worker_id
      from public.jobs j
      cross join lateral (
        select i.worker_id from public.job_interests i where i.job_id = j.id and i.withdrawn_at is null
        union
        select q.worker_id from public.quotes q where q.job_id = j.id and q.status = 'sent'
      ) w
      join public.profiles p on p.id = w.worker_id and p.role = 'worker' and p.account_status = 'active'
     where j.status in ('open', 'interested', 'quoted')
       and coalesce(j.open_since, j.posted_at) + make_interval(hours => v_remind) <= now()
       and coalesce(j.open_since, j.posted_at) + make_interval(hours => v_expiry) > now()
       and not exists (select 1 from public.notifications n
                        where n.user_id = w.worker_id and n.job_id = j.id and n.type = 'job_expiring'
                          and n.created_at >= coalesce(j.open_since, j.posted_at))
  loop
    perform private.notify(r.worker_id, 'job_expiring', r.id,
      jsonb_build_object('title', r.title, 'code', r.code, 'expires_at', r.expires_at));
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$function$;

create or replace view public.worker_feed with (security_invoker = false) as
select j.id, j.code, j.status, j.title, j.description, j.category_id, c.name as category_name,
  j.phase, j.lane, j.urgency, j.preferred_date, j.window_from, j.window_to, j.voice_note_path, j.posted_at,
  coalesce(j.open_since, j.posted_at) + make_interval(hours => private.setting_int('job_expiry_hours', 24)) as expires_at,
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
  and coalesce(j.open_since, j.posted_at) > now() - make_interval(hours => (select private.setting_int('job_expiry_hours', 24)))
  and (select public.is_active_approved('worker'))
  and coalesce((select wd.available_today from public.worker_details wd where wd.profile_id = (select auth.uid())), true)
  and j.category_id in (select wc.category_id from public.worker_categories wc where wc.worker_id = (select auth.uid()))
  and j.phase in (select wa.phase from public.worker_areas wa where wa.worker_id = (select auth.uid()))
  and not exists (select 1 from public.job_interests i2 where i2.job_id = j.id and i2.worker_id = (select auth.uid()))
  and not exists (select 1 from public.quotes q2 where q2.job_id = j.id and q2.worker_id = (select auth.uid()));

create or replace view public.worker_jobs with (security_invoker = false) as
select j.id, j.code,
  case when rj.hidden then 'open'::public.job_status else j.status end as status,
  j.title,
  case when rj.hidden or j.status = 'cancelled' then null else j.description end as description,
  j.category_id, c.name as category_name,
  j.phase,
  case when rj.hidden or j.status = 'cancelled' then null else j.lane end as lane,
  j.urgency,
  case when rj.hidden or j.status = 'cancelled' then null else j.voice_note_path end as voice_note_path,
  j.posted_at,
  case when rj.hidden then null else j.scheduled_start end as scheduled_start,
  case when rj.hidden then null else j.scheduled_end end as scheduled_end,
  case when rj.hidden then null else j.started_at end as started_at,
  case when rj.hidden then null else j.completed_at end as completed_at,
  case when rj.hidden then null else j.stuck_since end as stuck_since,
  case when rj.hidden then null else j.under_review_reason end as under_review_reason,
  (j.accepted_worker_id = (select auth.uid())) as is_mine,
  mq.id as my_quote_id, mq.status as my_quote_status, mq.total as my_quote_total,
  case when j.accepted_worker_id = (select auth.uid()) and j.status <> 'cancelled' then rp.full_name end as resident_name,
  case when j.accepted_worker_id = (select auth.uid()) and j.status <> 'cancelled' then jp.resident_phone end as resident_phone,
  case when j.accepted_worker_id = (select auth.uid()) and j.status <> 'cancelled' then jp.plot_no end as plot_no,
  case when j.accepted_worker_id = (select auth.uid()) and j.status <> 'cancelled' then jp.floor end as floor,
  (not rj.hidden and exists (select 1 from public.cancellation_requests r where r.job_id = j.id and r.status = 'pending')) as cancellation_pending,
  case when rj.hidden then null else j.preferred_date end as preferred_date,
  case when rj.hidden then null else j.window_from end as window_from,
  case when rj.hidden then null else j.window_to end as window_to,
  (j.accepted_worker_id = (select auth.uid())
    and exists (select 1 from public.cash_records cr where cr.job_id = j.id and cr.worker_amount is not null)) as cash_recorded,
  mq.revision as my_quote_revision,
  -- 0099: why and when the job closed
  case when rj.hidden then null
       when j.status = 'cancelled' then 'cancelled'
       when j.status = 'expired' then case when ce.event_type = 'closed_no_visit' then 'closed_no_visit' else 'expired' end
  end as closure_kind,
  case when rj.hidden or j.status not in ('cancelled', 'expired') then null else coalesce(ce.created_at, j.updated_at) end as closed_at,
  case when j.status = 'cancelled' and not rj.hidden and j.accepted_worker_id = (select auth.uid()) then j.cancel_reason end as closure_reason,
  coalesce(ce.event_type = 'cancelled_by_staff', false) as closed_by_staff,
  case when ce.event_type = 'closed_no_visit' then nullif(ce.payload ->> 'days', '')::integer
       when j.status = 'expired' and not rj.hidden then round(extract(epoch from (coalesce(ce.created_at, j.updated_at) - coalesce(j.open_since, j.posted_at))) / 3600)::integer
  end as closure_detail
from public.jobs j
join public.categories c on c.id = j.category_id
left join lateral (
  select q.id, q.status, q.total, q.revision from public.quotes q
  where q.job_id = j.id and q.worker_id = (select auth.uid()) order by q.created_at desc limit 1
) mq on true
cross join lateral (select public.worker_is_rejected_on(j.id) as hidden) rj
left join public.job_private jp on jp.job_id = j.id and j.accepted_worker_id = (select auth.uid())
left join public.profiles rp on rp.id = j.resident_id and j.accepted_worker_id = (select auth.uid())
left join lateral (
  select e.event_type, e.created_at, e.payload
    from public.job_events e
   where e.job_id = j.id and j.status in ('cancelled', 'expired') and not rj.hidden
     and e.event_type in ('cancelled_by_staff', 'cancelled', 'expired', 'closed_no_visit')
   order by e.created_at desc, e.id desc
   limit 1
) ce on true
where (j.status <> 'cancelled' or rj.hidden or j.accepted_worker_id = (select auth.uid()))
  and j.id in (
    select x.id from public.jobs x where x.accepted_worker_id = (select auth.uid())
    union
    select q2.job_id from public.quotes q2 where q2.worker_id = (select auth.uid())
    union
    select i2.job_id from public.job_interests i2 where i2.worker_id = (select auth.uid())
  )
  and (j.accepted_worker_id = (select auth.uid())
       or mq.id is not null
       or exists (select 1 from public.job_interests i where i.job_id = j.id and i.worker_id = (select auth.uid())));
