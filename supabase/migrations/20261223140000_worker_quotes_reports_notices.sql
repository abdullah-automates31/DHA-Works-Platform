-- Migration 0147 (23 Dec 2026): quotes, cancellations, reports, reviews and notices of the worker app.
--
--  1. Reviews hidden by staff counted again in a worker's average after the next review, and customers still saw them on the profile.
--  2. "Clear all" deleted the notices the reminders look at, so a reminder came back. Cleared notices are now kept, out of sight.
--  3. Notices were never deleted. Now they go after 90 days (setting notification_keep_days), cleared ones after 14 days.
--  4. A quote sent twice because the first answer got lost said "not available"; now it says yes again.
--  5. The one price change per quote could be avoided by withdrawing the quote and sending a new one.
--  6. One worker can have at most 5 quotes waiting for an answer (setting worker_max_open_quotes, 0 = no limit; owner decision).
--  7. Suspending a worker (in any way) takes back the quotes that wait for an answer; the job opens again and the customer is told.
--  8. While the customer's request to cancel waits for staff, the worker cannot start, complete or close the job. A worker who goes on with
--     the job takes back their own request.
--  9. The same report, support message or document sent twice within 10 minutes is stored once; at most 6 photos in one report,
--     at most 10 phones for one person; the limit of 6 document updates a day works.

-- 1. Reviews ----------------------------------------------------------------------------------------------------------------------------
create or replace function public.submit_review(p_job_id uuid, p_behaviour smallint, p_completeness smallint, p_quality smallint, p_hire_again boolean, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('resident', false);
  v_job public.jobs;
  v_window integer := private.setting_int('review_window_days', 7);
  v_score numeric := (p_behaviour + p_completeness + p_quality) / 3.0;
begin
  select * into v_job from public.jobs where id = p_job_id and resident_id = v_uid for update;
  if not found or v_job.status <> 'cash_collected' then
    raise exception 'you can rate the worker once payment is confirmed';
  end if;
  if now() > v_job.completed_at + make_interval(days => v_window) then
    raise exception 'the rating period for this job has ended';
  end if;
  insert into public.reviews (job_id, resident_id, worker_id, behaviour, completeness, quality, hire_again, comment)
  values (p_job_id, v_uid, v_job.accepted_worker_id, p_behaviour, p_completeness, p_quality, p_hire_again,
          nullif(trim(p_comment), ''));
  -- The worker's average is worked out by the trigger on reviews, which leaves hidden reviews out.
  update public.jobs set status = 'reviewed' where id = p_job_id;
  perform private.record(p_job_id, 'reviewed', v_uid);

  if v_score < 3 then
    insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text, system_generated)
    values (p_job_id, v_uid, v_job.accepted_worker_id, 'resident', 'poor_work',
            format('Rated %s out of 5 (behaviour %s, completeness %s, quality %s)%s',
                   round(v_score, 1), p_behaviour, p_completeness, p_quality,
                   case when nullif(trim(p_comment), '') is null then '' else ': ' || trim(p_comment) end),
            true);
    perform private.notify_admins('poor_work_report', p_job_id);
  end if;
end;
$function$;

create or replace function public.worker_public_profile(p_worker_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('resident', false);
begin
  -- Only workers who quoted a job of this resident.
  if not exists (
    select 1 from public.quotes q
    join public.jobs j on j.id = q.job_id
    where q.worker_id = p_worker_id and j.resident_id = v_uid
  ) then
    raise exception 'worker not found';
  end if;

  return jsonb_build_object(
    'categories', coalesce((
      select jsonb_agg(c.name order by c.name)
      from public.worker_categories wc join public.categories c on c.id = wc.category_id
      where wc.worker_id = p_worker_id), '[]'::jsonb),
    'phases', coalesce((
      select jsonb_agg(wa.phase order by wa.phase)
      from public.worker_areas wa where wa.worker_id = p_worker_id), '[]'::jsonb),
    -- about: the worker's free-text introduction (worker_details.about, max 500 characters).
    'about', (select wd.about from public.worker_details wd where wd.profile_id = p_worker_id),
    -- completion_rate: whole percent of jobs the worker accepted that they finished (null until they have one).
    'completion_rate', (
      select round(100.0 * count(*) filter (where j.status in ('completed', 'cash_collected', 'reviewed')) / nullif(count(*), 0))
      from public.jobs j where j.accepted_worker_id = p_worker_id and j.status <> 'cancelled'),
    'verified_at', (select p.verification_updated_at from public.profiles p
                    where p.id = p_worker_id and p.verification_status = 'approved'),
    -- Latest reviews, anonymised: scores, comment, date and the phase of the job. No names or phones.
    'reviews', coalesce((
      select jsonb_agg(r order by r.created_at desc)
      from (
        select rv.behaviour, rv.completeness, rv.quality, rv.comment, rv.created_at, j.phase
        from public.reviews rv join public.jobs j on j.id = rv.job_id
        where rv.worker_id = p_worker_id and rv.hidden_at is null
        order by rv.created_at desc
        limit 10
      ) r), '[]'::jsonb)
  );
end;
$function$;

do $$
declare
  v_worker uuid;
begin
  for v_worker in select distinct r.worker_id from public.reviews r where r.hidden_at is not null loop
    perform private.recompute_worker_rating(v_worker);
  end loop;
end;
$$;

-- 2. Clear all --------------------------------------------------------------------------------------------------------------------------
alter table public.notifications add column if not exists cleared_at timestamptz;
drop policy if exists notifications_read on public.notifications;
create policy notifications_read on public.notifications for select to authenticated
  using (user_id = (select auth.uid()) and cleared_at is null);

create or replace function public.clear_my_notifications()
returns void
language sql security definer set search_path = ''
as $$
  update public.notifications set cleared_at = now(), read_at = coalesce(read_at, now())
   where user_id = auth.uid() and cleared_at is null;
$$;

create or replace function private.retry_push()
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select private.post_push((
    select array_agg(id) from (
      select id from public.notifications
      where push_sent_at is null and cleared_at is null
        and created_at between now() - interval '1 hour' and now() - interval '2 minutes'
      order by created_at
      limit 500
    ) pending
  ));
$function$;

create or replace function public.admin_system_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
              where n.push_sent_at is null and n.cleared_at is null and n.created_at > now() - interval '7 days'),
    'active_admins', (select count(*) from public.profiles where role = 'admin' and account_status = 'active'),
    'cron', v_cron);
end;
$function$;

-- 3. Old notices ------------------------------------------------------------------------------------------------------------------------
-- 14 days: longer than any reminder looks back (a job can be open for 7 days at most).
create or replace function private.cleanup_notifications()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_n integer;
begin
  delete from public.notifications n
   where n.id in (select o.id from public.notifications o
                   where o.created_at < now() - make_interval(days => greatest(private.setting_int('notification_keep_days', 90), 14))
                      or o.cleared_at < now() - interval '14 days'
                   limit 50000);
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
revoke all on function private.cleanup_notifications() from public, anon, authenticated, service_role;
select cron.schedule('dw-notifications-cleanup', '50 21 * * *', 'select private.cleanup_notifications();');

-- 4 to 6. Sending a quote ---------------------------------------------------------------------------------------------------------------
-- A suspension that is being saved at this moment holds the profile row: wait for it, then look again.
create or replace function private.still_active_worker(p_worker uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform 1 from public.profiles p where p.id = p_worker for share;
  perform private.me('worker');
end;
$$;
revoke all on function private.still_active_worker(uuid) from public, anon, authenticated, service_role;

-- Only the worker's own withdrawal counts; one made by the system (a suspension) has no actor.
create or replace function private.withdrew_quote(p_worker uuid, p_job uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.job_events e where e.job_id = p_job and e.event_type = 'quote_withdrawn' and e.actor_id = p_worker);
$$;
revoke all on function private.withdrew_quote(uuid, uuid) from public, anon, authenticated, service_role;

create or replace function private.check_new_quote(p_worker uuid, p_job uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_max integer := private.setting_int('worker_max_open_quotes', 5);
begin
  if private.withdrew_quote(p_worker, p_job) then
    raise exception 'this job is not available: you withdrew your quote on it';
  end if;
  if v_max > 0 and (select count(*) from public.quotes q join public.jobs j on j.id = q.job_id
                     where q.worker_id = p_worker and q.status = 'sent' and j.status in ('interested', 'quoted')) >= v_max then
    raise exception 'you already have % quotes waiting for an answer', v_max;
  end if;
end;
$$;
revoke all on function private.check_new_quote(uuid, uuid) from public, anon, authenticated, service_role;

create or replace function public.accept_job(p_job_id uuid, p_labour integer, p_materials integer DEFAULT 0, p_materials_note text DEFAULT NULL::text, p_note text DEFAULT NULL::text, p_visit_start timestamp with time zone DEFAULT NULL::timestamp with time zone, p_visit_end timestamp with time zone DEFAULT NULL::timestamp with time zone, p_busy_eta_minutes integer DEFAULT NULL::integer)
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
  perform private.still_active_worker(v_uid);
  -- The same quote sent again (the answer of the first try got lost): it is already there, so say yes once more.
  select q.id into v_quote_id
    from public.quotes q join public.jobs j on j.id = q.job_id
   where q.job_id = p_job_id and q.worker_id = v_uid
     and ((q.status = 'sent' and j.status in ('interested', 'quoted'))
          or (q.status = 'accepted' and j.accepted_quote_id = q.id and j.status in ('scheduled', 'in_progress')));
  if found then
    perform 1 from public.quotes q
      where q.id = v_quote_id and q.price_revisions = 0
        and q.labour = coalesce(p_labour, 0) and q.materials = coalesce(p_materials, 0)
        and q.materials_note is not distinct from p_materials_note and q.note is not distinct from p_note
        and (p_visit_start is null or q.visit_start = p_visit_start);
    if found then
      return v_quote_id;
    end if;
    raise exception 'this job is not available: you already sent a quote on it';
  end if;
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
  perform private.check_new_quote(v_uid, p_job_id);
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

create or replace function public.submit_quote(p_job_id uuid, p_labour integer, p_visit_start timestamp with time zone DEFAULT NULL::timestamp with time zone, p_visit_end timestamp with time zone DEFAULT NULL::timestamp with time zone, p_materials integer DEFAULT 0, p_materials_note text DEFAULT NULL::text, p_other_amount integer DEFAULT 0, p_other_note text DEFAULT NULL::text, p_note text DEFAULT NULL::text, p_material_bill_path text DEFAULT NULL::text)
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
  perform private.lock_worker_jobs(v_uid);
  perform private.still_active_worker(v_uid);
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
  perform private.check_new_quote(v_uid, p_job_id);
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

create or replace function public.express_interest(p_job_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('worker');
  v_job public.jobs;
  v_was_live boolean;
begin
  if private.worker_has_job_in_progress(v_uid) then
    raise exception 'finish the job you have started before taking another';
  end if;
  select * into v_job from public.jobs where id = p_job_id for update;
  if not found or v_job.status not in ('open', 'interested', 'quoted')
     or not public.worker_matches_job(v_job.category_id, v_job.phase) then
    raise exception 'this job is not available';
  end if;
  if exists (select 1 from public.quotes where job_id = p_job_id and worker_id = v_uid and status = 'rejected') then
    raise exception 'the resident did not accept your quote on this job';
  end if;
  if private.withdrew_quote(v_uid, p_job_id) then
    raise exception 'this job is not available: you withdrew your quote on it';
  end if;
  select (withdrawn_at is null) into v_was_live from public.job_interests where job_id = p_job_id and worker_id = v_uid;
  if v_was_live then
    return;   -- already interested
  end if;
  insert into public.job_interests (job_id, worker_id) values (p_job_id, v_uid)
  on conflict (job_id, worker_id) do update set withdrawn_at = null, created_at = now();
  perform private.recompute_job_stage(p_job_id);
  perform private.record(p_job_id, 'interest', v_uid, '{}'::jsonb, true);
  perform private.notify(v_job.resident_id, 'new_interest', p_job_id, jsonb_build_object('title', v_job.title));
end;
$function$;

-- 7. A suspended worker's quotes --------------------------------------------------------------------------------------------------------
create or replace function private.release_quotes_on_suspend()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  v_seen boolean;
begin
  for r in
    select j.id, j.resident_id, j.title
      from public.jobs j
     where j.status in ('open', 'interested', 'quoted')
       and (exists (select 1 from public.quotes q where q.job_id = j.id and q.worker_id = new.id and q.status = 'sent')
            or exists (select 1 from public.job_interests i where i.job_id = j.id and i.worker_id = new.id and i.withdrawn_at is null))
     order by j.id
       for update of j
  loop
    -- a quote that still waits for the worker's own answer (busy_eta_pending) was never shown to the customer
    select bool_or(not q.busy_eta_pending) into v_seen
      from public.quotes q where q.job_id = r.id and q.worker_id = new.id and q.status = 'sent';
    update public.quotes set status = 'withdrawn', busy_eta_pending = false, decided_at = now()
     where job_id = r.id and worker_id = new.id and status = 'sent';
    update public.job_interests set withdrawn_at = now()
     where job_id = r.id and worker_id = new.id and withdrawn_at is null;
    perform private.recompute_job_stage(r.id);
    if v_seen then
      perform private.record(r.id, 'quote_withdrawn', null, '{}'::jsonb, true);
      perform private.notify(r.resident_id, 'staff_message', r.id, jsonb_build_object('text',
        format('The worker who sent you a quote for "%s" is not available any more. Your job is open again for other workers.', r.title)));
    end if;
  end loop;
  return null;
end;
$$;
revoke all on function private.release_quotes_on_suspend() from public, anon, authenticated, service_role;
drop trigger if exists profiles_release_quotes on public.profiles;
create trigger profiles_release_quotes after update of account_status on public.profiles
  for each row when (new.account_status = 'suspended' and old.account_status is distinct from new.account_status and new.role = 'worker')
  execute function private.release_quotes_on_suspend();

create or replace function public.admin_set_account_status(p_profile uuid, p_suspend boolean, p_reason text, p_days integer DEFAULT NULL::integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_job uuid;
  v_cleared text[] := '{}';
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_profile = v_uid then
    raise exception 'you cannot change your own account';
  end if;
  -- "no key": rows of other people that point at this profile (a notice, a quote) can still be written meanwhile.
  select * into v_p from public.profiles where id = p_profile for no key update;
  if not found or v_p.role not in ('worker', 'resident') then
    raise exception 'no such user';
  end if;
  if v_reason is null or char_length(v_reason) < 3 or char_length(v_reason) > 500 then
    raise exception 'write a reason (3 to 500 characters)';
  end if;
  if p_days is not null and (not p_suspend or p_days < 1 or p_days > 365) then
    raise exception 'a suspension lasts 1 to 365 days (leave it empty to suspend until staff lift it)';
  end if;

  if p_suspend then
    if v_p.account_status = 'suspended' then
      raise exception 'this account is already suspended';
    end if;
    update public.profiles
       set account_status = 'suspended', suspended_at = now(), suspension_reason = v_reason,
           suspended_until = case when p_days is null then null else now() + make_interval(days => p_days) end
     where id = p_profile;
    if v_p.role = 'worker' then
      for v_job in
        select j.id from public.jobs j
         where j.status in ('scheduled', 'in_progress')
           and exists (select 1 from public.quotes q where q.job_id = j.id and q.worker_id = p_profile and q.status = 'accepted')
           and j.under_review_reason is null
         for update
      loop
        update public.jobs set under_review_reason = 'worker_suspended' where id = v_job;
        perform private.record(v_job, 'under_review', v_uid, jsonb_build_object('reason', 'worker_suspended'));
      end loop;
    end if;
  else
    if v_p.account_status <> 'suspended' then
      raise exception 'this account is not suspended';
    end if;
    update public.profiles
       set account_status = 'active', suspended_at = null, suspended_until = null, suspension_reason = null
     where id = p_profile;
    if v_p.role = 'worker' then
      v_cleared := private.clear_worker_suspension_flags(p_profile, v_uid);
    end if;
  end if;

  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, case when p_suspend then 'account_suspended' else 'account_reactivated' end, 'profiles', p_profile::text,
          jsonb_build_object('account_status', v_p.account_status),
          jsonb_build_object('account_status', case when p_suspend then 'suspended' else 'active' end, 'days', p_days)
            || case when p_suspend then '{}'::jsonb else jsonb_build_object('jobs_cleared', to_jsonb(v_cleared)) end,
          v_reason);
end;
$function$;

create or replace function public.admin_deactivation_decide(p_id uuid, p_decision text, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_r public.worker_requests;
  v_facts jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_decision not in ('approve', 'reject') then
    raise exception 'choose approve or reject';
  end if;
  if p_decision = 'reject' and (v_reason is null or char_length(v_reason) < 3) then
    raise exception 'write the reason for the worker (at least 3 characters)';
  end if;
  if v_reason is not null and char_length(v_reason) > 500 then
    raise exception 'the reason is too long';
  end if;
  select * into v_r from public.worker_requests where id = p_id and kind = 'deactivation' for update;
  if not found then
    raise exception 'request not found';
  end if;
  if v_r.status <> 'open' then
    raise exception 'this request was already decided or withdrawn';
  end if;

  if p_decision = 'reject' then
    update public.worker_requests set status = 'rejected', staff_reply = v_reason, decided_by = v_uid, decided_at = now() where id = p_id;
    perform private.notify(v_r.worker_id, 'staff_message', null,
      jsonb_build_object('text', 'DHA did not close your account: ' || v_reason));
    insert into public.audit_log (actor_id, action, table_name, record_id, reason)
    values (v_uid, 'closure_declined', 'worker_requests', p_id::text, v_reason);
    return;
  end if;

  -- Approve: lock the account, then check again at this moment (a job or payment may have changed since the screen loaded).
  perform 1 from public.profiles where id = v_r.worker_id and role = 'worker' for no key update;
  if not found then
    raise exception 'no such worker';
  end if;
  if exists (select 1 from public.profiles where id = v_r.worker_id and account_status = 'suspended') then
    raise exception 'this account is already suspended; lift or keep that first';
  end if;
  v_facts := private.closure_facts(v_r.worker_id);
  if not (v_facts ->> 'can_approve')::boolean then
    raise exception 'cannot close yet: %', (select string_agg(case b
        when 'active_jobs' then (v_facts ->> 'active_jobs') || ' active job(s)'
        when 'dues_owed' then 'Rs ' || (v_facts ->> 'owed') || ' owed'
        else (v_facts ->> 'pending_payments') || ' payment(s) waiting for confirmation' end, ', ')
      from jsonb_array_elements_text(v_facts -> 'blockers') b);
  end if;

  update public.profiles
     set account_status = 'suspended', suspended_at = now(), suspended_until = null,
         suspension_reason = 'Closed at the worker''s request', closed_at = now()
   where id = v_r.worker_id;
  update public.worker_requests set status = 'approved', staff_reply = v_reason, decided_by = v_uid, decided_at = now() where id = p_id;
  perform private.notify(v_r.worker_id, 'staff_message', null,
    jsonb_build_object('text', 'DHA has closed your account as you asked.' || coalesce(' ' || v_reason, '')));
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, 'closure_approved', 'worker_requests', p_id::text,
          jsonb_build_object('worker_id', v_r.worker_id), jsonb_build_object('facts', v_facts - 'active_job_list' - 'open_report_list'), v_reason);
end;
$function$;

-- 8. A cancellation request that waits for staff ----------------------------------------------------------------------------------------
-- Called with the job row locked, which every function that opens or decides a request locks first.
create or replace function private.settle_pending_cancellation(p_job uuid, p_worker uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_x public.cancellation_requests;
begin
  select * into v_x from public.cancellation_requests where job_id = p_job and status = 'pending' for update;
  if not found then
    return;
  end if;
  if v_x.requester_id <> p_worker then
    raise exception 'the customer asked to cancel this job: wait until DHA staff decide';
  end if;
  update public.cancellation_requests set status = 'withdrawn', decided_at = now() where id = v_x.id;
  perform private.record(p_job, 'cancellation_withdrawn', p_worker);
end;
$$;
revoke all on function private.settle_pending_cancellation(uuid, uuid) from public, anon, authenticated, service_role;

create or replace function public.start_job(p_job_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('worker', false);
  v_job public.jobs;
begin
  perform private.lock_worker_jobs(v_uid);
  select * into v_job from public.jobs where id = p_job_id and accepted_worker_id = v_uid for update;
  if not found or v_job.status <> 'scheduled' then
    raise exception 'this job cannot be started';
  end if;
  -- Jobs of one customer on one day may run side by side; anything else waits until the current job is finished.
  if exists (
    select 1 from public.jobs o
     where o.accepted_worker_id = v_uid and o.status = 'in_progress' and o.id <> p_job_id
       and (o.resident_id <> v_job.resident_id
            or (o.scheduled_start at time zone 'Asia/Karachi')::date is distinct from (v_job.scheduled_start at time zone 'Asia/Karachi')::date)
  ) then
    raise exception 'finish your current job before starting a job for another customer or on another day';
  end if;
  perform private.settle_pending_cancellation(p_job_id, v_uid);
  update public.jobs set status = 'in_progress', started_at = now(), stuck_since = null, stuck_reason = null
  where id = p_job_id;
  perform private.record(p_job_id, 'started', v_uid);
  perform private.notify(v_job.resident_id, 'job_started', p_job_id, jsonb_build_object('title', v_job.title));
end;
$function$;

create or replace function public.complete_job(p_job_id uuid, p_bill_path text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('worker', false);
  v_job public.jobs;
  v_materials integer;
  v_quote_bill text;
  v_bill text := nullif(trim(p_bill_path), '');
begin
  select * into v_job from public.jobs where id = p_job_id and accepted_worker_id = v_uid for update;
  if not found or v_job.status <> 'in_progress' then
    raise exception 'this job cannot be completed';
  end if;
  select materials, material_bill_path into v_materials, v_quote_bill
    from public.quotes where id = v_job.accepted_quote_id;
  v_bill := coalesce(v_bill, v_quote_bill);
  if coalesce(v_materials, 0) > 0 and v_bill is null then
    raise exception 'upload the material bill';
  end if;
  if v_bill is not null and split_part(v_bill, '/', 1) <> v_uid::text then
    raise exception 'invalid bill path';
  end if;
  if v_bill is not null
     and not exists (select 1 from storage.objects o where o.bucket_id = 'job-media' and o.name = v_bill) then
    raise exception 'invalid bill path';
  end if;
  perform private.settle_pending_cancellation(p_job_id, v_uid);
  update public.jobs set status = 'completed', completed_at = now(), material_bill_path = v_bill,
    stuck_since = null, stuck_reason = null
  where id = p_job_id;
  if v_bill is not null then
    update public.quotes set material_bill_path = v_bill where id = v_job.accepted_quote_id;
  end if;
  perform private.record(p_job_id, 'completed', v_uid);
  perform private.notify(v_job.resident_id, 'job_completed', p_job_id, jsonb_build_object('title', v_job.title));
  -- Push trail: the worker is told to collect the cash and record it.
  perform private.notify(v_uid, 'cash_awaiting_you', p_job_id, jsonb_build_object('title', v_job.title));
end;
$function$;

create or replace function public.record_cash_worker(p_job_id uuid, p_amount integer, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('worker', false);
  v_job public.jobs;
  v_agreed integer;
begin
  select * into v_job from public.jobs where id = p_job_id and accepted_worker_id = v_uid for update;
  if not found or v_job.status <> 'completed' then
    raise exception 'record the cash after you mark the job completed';
  end if;
  if p_amount is null or p_amount < 0 then
    raise exception 'enter the amount you received';
  end if;
  select agreed_amount into v_agreed from public.cash_records where job_id = p_job_id;
  if p_amount <> v_agreed and coalesce(trim(p_reason), '') = '' then
    raise exception 'explain why the amount differs from the quote';
  end if;
  perform private.settle_pending_cancellation(p_job_id, v_uid);
  update public.cash_records set worker_amount = p_amount, worker_reason = nullif(trim(p_reason), ''),
    worker_recorded_at = now()
  where job_id = p_job_id and worker_amount is null;
  if not found then
    raise exception 'you have already recorded the amount';
  end if;
  perform private.record(p_job_id, 'cash_worker', v_uid);
  perform private.settle_cash(p_job_id);
end;
$function$;

create or replace function public.admin_decide_cancellation(p_request uuid, p_approve boolean, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_x public.cancellation_requests;
  v_job public.jobs;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_approve is null then
    raise exception 'choose approve or decline';
  end if;
  if v_note is not null and char_length(v_note) > 500 then
    raise exception 'the note is too long (500 characters at most)';
  end if;
  -- The job first, then the request: the order the worker's own actions use, so the two never wait for each other.
  perform 1 from public.jobs where id = (select c.job_id from public.cancellation_requests c where c.id = p_request) for update;
  select * into v_x from public.cancellation_requests where id = p_request for update;
  if not found or v_x.status <> 'pending' then
    raise exception 'this request is not waiting for a decision';
  end if;
  select * into v_job from public.jobs where id = v_x.job_id;

  if p_approve then
    perform private.cancel_job(v_x.job_id, v_uid,
      coalesce(v_note, 'Cancellation requested by the ' || case v_x.requester_role when 'resident' then 'customer' else 'worker' end));
    update public.cancellation_requests set decision_note = v_note where id = p_request and v_note is not null;
  else
    if v_note is null or char_length(v_note) < 3 then
      raise exception 'write a note the requester will see (3 to 500 characters)';
    end if;
    update public.cancellation_requests
       set status = 'declined', decided_by = v_uid, decided_at = now(), decision_note = v_note
     where id = p_request;
    insert into public.job_events (job_id, event_type, actor_id) values (v_x.job_id, 'cancellation_declined', v_uid);
    insert into public.audit_log (actor_id, action, table_name, record_id, reason)
    values (v_uid, 'cancellation_declined', 'cancellation_requests', p_request::text, v_note);
    perform private.notify(v_x.requester_id, 'cancellation_declined', v_x.job_id,
                           jsonb_build_object('title', v_job.title, 'message', v_note));
  end if;
end;
$function$;

-- 9. Sent twice, and limits -------------------------------------------------------------------------------------------------------------
create or replace function public.file_report(p_job_id uuid, p_kind report_kind, p_text text DEFAULT NULL::text, p_photo_paths text[] DEFAULT '{}'::text[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_job public.jobs;
  v_role public.user_role;
  v_against uuid;
  v_id uuid;
  v_window integer := private.setting_int('report_window_days', 7);
  v_paths text[];
begin
  select * into v_job from public.jobs where id = p_job_id;
  if not found then
    raise exception 'job not found';
  end if;
  if v_job.resident_id = v_uid then
    v_role := 'resident';
    v_against := v_job.accepted_worker_id;
  elsif v_job.accepted_worker_id = v_uid then
    v_role := 'worker';
    v_against := v_job.resident_id;
  else
    raise exception 'job not found';
  end if;
  if v_job.status not in ('scheduled', 'in_progress', 'completed', 'cash_collected', 'reviewed', 'disputed') then
    raise exception 'reports are possible once the job is scheduled';
  end if;
  if v_job.completed_at is not null and now() > v_job.completed_at + make_interval(days => v_window) then
    raise exception 'the reporting period for this job has ended';
  end if;
  if (select account_status from public.profiles where id = v_uid) <> 'active' then
    raise exception 'your account is suspended';
  end if;
  select coalesce(array_agg(distinct x.path), '{}') into v_paths
    from unnest(p_photo_paths) as x(path) where x.path like v_uid::text || '/%' and char_length(x.path) <= 300;
  if cardinality(v_paths) > 6 then
    raise exception 'attach at most 6 photos to one report';
  end if;
  -- One report of a person at a time: the limits below count right, and a second tap finds the first report.
  perform pg_advisory_xact_lock(hashtextextended('report:' || v_uid::text, 0));
  select r.id into v_id from public.reports r
   where r.job_id = p_job_id and r.reporter_id = v_uid and r.kind = p_kind and not r.system_generated
     and r.reason_text is not distinct from p_text and r.status in ('new', 'in_review') and r.created_at > now() - interval '10 minutes'
   order by r.created_at desc limit 1;
  if found then
    insert into public.report_photos (report_id, storage_path)
    select v_id, path from unnest(v_paths) path
     where not exists (select 1 from public.report_photos rp where rp.report_id = v_id);
    return v_id;
  end if;
  -- 0125: limits (unsafe reports are outside the per-job limit: never blocked, never counted)
  if p_kind <> 'unsafe' and (select count(*) from public.reports r
                              where r.job_id = p_job_id and r.reporter_id = v_uid and r.kind <> 'unsafe'
                                and r.status in ('new', 'in_review')) >= 3 then
    raise exception 'you already have 3 open reports on this job; DHA staff will look at them first';
  end if;
  if (select count(*) from public.reports r where r.reporter_id = v_uid and r.created_at > now() - interval '24 hours') >= 10 then
    raise exception 'too many reports today; please try again tomorrow or call DHA support';
  end if;

  insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text)
  values (p_job_id, v_uid, v_against, v_role, p_kind, p_text)
  returning id into v_id;
  insert into public.report_photos (report_id, storage_path)
  select v_id, path from unnest(v_paths) path;

  -- Safety and price reports flag the job for staff without changing its status.
  if p_kind in ('unsafe', 'cash_price') and v_job.under_review_reason is null then
    update public.jobs set under_review_reason = 'report_' || p_kind::text where id = p_job_id;
  end if;
  perform private.record(p_job_id, 'report_filed', v_uid, jsonb_build_object('kind', p_kind, 'report_id', v_id));
  perform private.notify_admins(case when p_kind = 'unsafe' then 'unsafe_report' else 'report_received' end,
    p_job_id, jsonb_build_object('report_id', v_id, 'kind', p_kind));
  return v_id;
end;
$function$;

create or replace function public.submit_support_request(p_subject text, p_body text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('worker', false);
  v_subject text := btrim(coalesce(p_subject, ''));
  v_body text := btrim(coalesce(p_body, ''));
  v_id uuid;
begin
  if char_length(v_subject) < 3 or char_length(v_subject) > 80 then
    raise exception 'write a short title of 3 to 80 characters';
  end if;
  if char_length(v_body) < 5 or char_length(v_body) > 1000 then
    raise exception 'describe the problem in 5 to 1000 characters';
  end if;
  -- The same message again within 10 minutes is the first one, sent twice.
  perform pg_advisory_xact_lock(hashtextextended('worker-requests:' || v_uid::text, 0));
  select r.id into v_id from public.worker_requests r
   where r.worker_id = v_uid and r.kind = 'support' and r.status = 'open' and r.subject = v_subject and r.body = v_body
     and r.created_at > now() - interval '10 minutes'
   order by r.created_at desc limit 1;
  if found then
    return v_id;
  end if;
  if (select count(*) from public.worker_requests where worker_id = v_uid and kind = 'support' and status = 'open') >= 3 then
    raise exception 'you already have 3 open messages; wait for DHA to answer';
  end if;
  if (select count(*) from public.worker_requests where worker_id = v_uid and kind = 'support' and created_at > now() - interval '1 day') >= 5 then
    raise exception 'you sent 5 messages today; try again tomorrow';
  end if;
  insert into public.worker_requests (worker_id, kind, subject, body) values (v_uid, 'support', v_subject, v_body) returning id into v_id;
  return v_id;
end;
$function$;

create or replace function public.submit_document_update(p_type document_type, p_path text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('worker', false);
  v_status public.verification_status;
  v_id uuid;
begin
  select verification_status into v_status from public.profiles where id = v_uid;
  if v_status is distinct from 'approved' then
    raise exception 'use the application screens until DHA staff approve you';
  end if;
  if p_path is null or p_path not like v_uid::text || '/update-%' or p_path like '%..%' or char_length(p_path) > 300 then
    raise exception 'invalid file path';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('worker-requests:' || v_uid::text, 0));
  -- the same file sent again (the answer of the first try got lost)
  select r.id into v_id from public.worker_requests r
   where r.worker_id = v_uid and r.kind = 'document' and r.status = 'open' and r.doc_type = p_type and r.storage_path = p_path;
  if found then
    return v_id;
  end if;
  -- counted in the audit log: a replaced request is deleted below, so counting the requests never reached the limit
  if (select count(*) from public.audit_log a
       where a.actor_id = v_uid and a.action = 'document_update_sent' and a.created_at > now() - interval '1 day') >= 6 then
    raise exception 'too many document updates today; try again tomorrow';
  end if;
  -- a newer file for the same document replaces the one still waiting
  delete from public.worker_requests where worker_id = v_uid and kind = 'document' and status = 'open' and doc_type = p_type;
  insert into public.worker_requests (worker_id, kind, doc_type, storage_path, subject)
  values (v_uid, 'document', p_type, p_path, p_type::text) returning id into v_id;
  insert into public.audit_log (actor_id, action, table_name, record_id, new_data)
  values (v_uid, 'document_update_sent', 'worker_requests', v_id::text, jsonb_build_object('doc_type', p_type));
  return v_id;
end;
$function$;

create index if not exists device_tokens_token_idx on public.device_tokens (push_token);
create or replace function public.register_device_token(p_token text, p_platform text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if coalesce(btrim(p_token), '') = '' or char_length(p_token) > 2000 then
    raise exception 'invalid push token';
  end if;
  -- A phone belongs to one account at a time.
  delete from public.device_tokens where push_token = p_token and user_id <> v_uid;
  insert into public.device_tokens (user_id, push_token, platform) values (v_uid, p_token, p_platform)
  on conflict (user_id, push_token) do update set updated_at = now(), platform = excluded.platform;
  -- At most 10 phones for one person: the ones not used for the longest time go.
  delete from public.device_tokens d
   where d.user_id = v_uid and d.push_token <> p_token
     and d.push_token not in (select k.push_token from public.device_tokens k
                               where k.user_id = v_uid and k.push_token <> p_token order by k.updated_at desc, k.push_token limit 9);
end;
$function$;
