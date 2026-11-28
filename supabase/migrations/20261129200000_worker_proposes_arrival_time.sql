-- Migration 0085 (29 Nov, owner flow): the WORKER proposes the arrival time; the customer can ask for another one.
-- Supersedes 0059 ("the customer picks the visiting time"). Decisions and defaults: docs/DECISIONS.md, 29 Nov.
--
--   1. The customer posts a job with a preferred DAY (no exact time).
--   2. The worker quotes a price AND an arrival time on that day (accept_job p_visit_start).
--   3. The customer accepts the quote (which books that time) or asks for another time (request_another_time): an exact time or a
--      window on the same day.
--   4. The worker answers (respond_time_request): accept (an exact time, or any time inside the window), suggest another time, or
--      decline to proceed (the quote is withdrawn, the job goes back to open, and that worker cannot quote it again).
--   5. While a request waits the quote cannot be accepted (the customer can still reject it). Every change of time or price raises
--      quotes.revision, so accept_quote(p_revision) still refuses a quote the customer did not see.
--
-- There is no end time anywhere: visit_end stays a placeholder (start + 1 hour) and is never shown.
-- A job that already has a customer-chosen time (window_from, posted before this change) keeps working: a quote without a time books
-- the customer's time, as in 0059. A job with no day at all (an old "as soon as possible" job) has no time to negotiate.

-- Settings (all in app_settings, so they can be changed without a release) ------------------------------------------------------------
insert into public.app_settings (key, value, description) values
  ('visit_first_hour', '8'::jsonb, 'Earliest arrival time a worker can propose or a customer can ask for (hour of the day, Karachi time).'),
  ('visit_last_hour', '21'::jsonb, 'Latest arrival time (hour of the day, Karachi time).'),
  ('time_request_max_rounds', '3'::jsonb, 'How many times a customer may ask for another time on one quote.'),
  ('time_request_max_window_hours', '6'::jsonb, 'The widest time window a customer may ask for.')
on conflict (key) do nothing;

-- Quotes: one price change as before, counted on its own; revision goes up on EVERY change --------------------------------------------
-- revision counts every change (a price change or a time change), so the old 0..1 limit no longer fits; the one-price-change rule moves to price_revisions.
alter table public.quotes drop constraint quotes_revision_check;
alter table public.quotes add constraint quotes_revision_check check (revision between 0 and 20);
alter table public.quotes add column price_revisions smallint not null default 0;
alter table public.quotes add constraint quotes_price_revisions_check check (price_revisions between 0 and 1);
update public.quotes set price_revisions = revision;

-- The customer's requests for another time -------------------------------------------------------------------------------------------
create table public.quote_time_requests (
  id uuid primary key default gen_random_uuid(),
  quote_id uuid not null references public.quotes (id) on delete cascade,
  round smallint not null,
  window_from timestamptz not null,
  window_to timestamptz,                                   -- null = one exact time
  status text not null default 'pending' check (status in ('pending', 'accepted', 'countered', 'declined')),
  response_time timestamptz,                               -- the time the worker settled on (accepted / countered)
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  constraint quote_time_requests_order check (window_to is null or window_to > window_from),
  unique (quote_id, round)
);
create unique index quote_time_requests_one_pending on public.quote_time_requests (quote_id) where status = 'pending';
alter table public.quote_time_requests enable row level security;
-- No policy and no grant: only the security-definer functions and the views below touch this table.

-- Is this a time a visit can start? (on the customer's day, in the future, during the day) ---------------------------------------------------
create function private.check_arrival_time(p_job public.jobs, p_start timestamptz)
returns void
language plpgsql stable set search_path = ''
as $$
declare
  v_local timestamp := p_start at time zone 'Asia/Karachi';
  v_first integer := private.setting_int('visit_first_hour', 8);
  v_last integer := private.setting_int('visit_last_hour', 21);
begin
  if p_start is null then
    raise exception 'choose a time';
  end if;
  if p_job.preferred_date is not null and v_local::date <> p_job.preferred_date then
    raise exception 'the time must be on the day the customer chose (%)', to_char(p_job.preferred_date, 'DD Mon');
  end if;
  if p_start < now() + interval '30 minutes' then
    raise exception 'choose a time at least 30 minutes from now';
  end if;
  if v_local::time < make_time(v_first, 0, 0) or v_local::time > make_time(v_last, 0, 0) then
    raise exception 'choose a time between % and %', to_char(make_time(v_first, 0, 0), 'HH24:MI'), to_char(make_time(v_last, 0, 0), 'HH24:MI');
  end if;
end;
$$;
revoke all on function private.check_arrival_time(public.jobs, timestamptz) from public, anon, authenticated;

-- accept_job: the worker proposes the arrival time -------------------------------------------------------------------------------------------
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
  if v_job.posted_at + make_interval(hours => v_expiry) < now() then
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

-- revise_quote: the price can still be changed once; the TIME now changes only through the request flow, so it is kept as it is --------------
CREATE OR REPLACE FUNCTION public.revise_quote(p_quote_id uuid, p_labour integer, p_materials integer DEFAULT 0, p_materials_note text DEFAULT NULL::text, p_note text DEFAULT NULL::text, p_visit_start timestamp with time zone DEFAULT NULL::timestamp with time zone, p_visit_end timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('worker');
  v_job_id uuid;
  v_job public.jobs;
  v_old public.quotes;
  v_total integer;
begin
  select job_id into v_job_id from public.quotes where id = p_quote_id and worker_id = v_uid;
  if v_job_id is null then
    raise exception 'quote not found';
  end if;
  -- Same lock order as accept_quote (job, then quote), so a revise and an accept never deadlock; whichever runs
  -- second sees the other's result.
  select * into v_job from public.jobs where id = v_job_id for update;
  select * into v_old from public.quotes where id = p_quote_id for update;
  if v_old.status <> 'sent' or v_job.status <> 'quoted' then
    raise exception 'the customer already decided on your quote';
  end if;
  if v_old.busy_eta_pending then
    raise exception 'tell the customer how long your current job will take first';
  end if;
  if v_old.price_revisions >= 1 then
    raise exception 'you have already changed this quote once';
  end if;
  if exists (select 1 from public.quote_time_requests where quote_id = p_quote_id and status = 'pending') then
    raise exception 'answer the customer''s request for another time first';
  end if;
  if coalesce(p_labour, 0) < 0 or coalesce(p_materials, 0) < 0 then
    raise exception 'amounts cannot be negative';
  end if;
  if coalesce(p_labour, 0) + coalesce(p_materials, 0) <= 0 then
    raise exception 'enter a price';
  end if;

  update public.quotes
     set labour = p_labour, materials = coalesce(p_materials, 0), materials_note = p_materials_note, note = p_note,
         revision = revision + 1, price_revisions = 1, revised_at = now()
   where id = p_quote_id
  returning total into v_total;

  perform private.record(v_job_id, 'quote_revised', v_uid, jsonb_build_object(
    'old_total', v_old.total, 'total', v_total, 'visit_start', v_old.visit_start, 'visit_end', v_old.visit_end), true);
  perform private.notify(v_job.resident_id, 'quote_revised', v_job_id,
    jsonb_build_object('title', v_job.title, 'quote_id', p_quote_id));
end;
$function$;

-- accept_quote: not while the customer's own request for another time is waiting for the worker ---------------------------------------------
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

-- request_another_time: the customer asks for a different time or window on the same day ------------------------------------------------------
create function public.request_another_time(p_quote_id uuid, p_from timestamptz, p_to timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := private.me('resident');
  v_job_id uuid;
  v_job public.jobs;
  v_quote public.quotes;
  v_rounds integer;
  v_max integer := private.setting_int('time_request_max_rounds', 3);
  v_max_window integer := private.setting_int('time_request_max_window_hours', 6);
  v_id uuid;
begin
  select job_id into v_job_id from public.quotes where id = p_quote_id;
  select * into v_job from public.jobs where id = v_job_id and resident_id = v_uid for update;
  if not found then
    raise exception 'quote not found';
  end if;
  select * into v_quote from public.quotes where id = p_quote_id for update;
  if v_job.status not in ('interested', 'quoted') or v_quote.status <> 'sent' or v_quote.busy_eta_pending then
    raise exception 'this quote is no longer open';
  end if;
  if v_job.preferred_date is null then
    raise exception 'this job has no day, so there is no time to change';
  end if;
  if exists (select 1 from public.quote_time_requests where quote_id = p_quote_id and status = 'pending') then
    raise exception 'you already asked for another time: wait for the worker to answer';
  end if;
  select count(*) into v_rounds from public.quote_time_requests where quote_id = p_quote_id;
  if v_rounds >= v_max then
    raise exception 'you can ask for another time % times on one quote: accept this one or choose another worker', v_max;
  end if;
  perform private.check_arrival_time(v_job, p_from);
  if p_to is not null then
    if p_to <= p_from then
      raise exception 'the end of the window must be after its start';
    end if;
    if (p_to at time zone 'Asia/Karachi')::date <> (p_from at time zone 'Asia/Karachi')::date
       or (p_to at time zone 'Asia/Karachi')::time > make_time(private.setting_int('visit_last_hour', 21), 0, 0) then
      raise exception 'the window must end on the same day, before %:00', private.setting_int('visit_last_hour', 21);
    end if;
    if p_to - p_from > make_interval(hours => v_max_window) then
      raise exception 'ask for a window of at most % hours', v_max_window;
    end if;
  elsif p_from = v_quote.visit_start then
    raise exception 'that is the time the worker already offered';
  end if;

  insert into public.quote_time_requests (quote_id, round, window_from, window_to)
  values (p_quote_id, v_rounds + 1, p_from, p_to)
  returning id into v_id;

  perform private.record(v_job_id, 'time_change_requested', v_uid,
    jsonb_build_object('quote_id', p_quote_id, 'round', v_rounds + 1, 'from', p_from, 'to', p_to), true);
  perform private.notify(v_quote.worker_id, 'time_change_requested', v_job_id,
    jsonb_build_object('title', v_job.title, 'quote_id', p_quote_id, 'request_id', v_id, 'from', p_from, 'to', p_to));
  return v_id;
end;
$$;

-- respond_time_request: the worker accepts (an exact time, or one inside the window), suggests another time, or declines to proceed ------------
create function public.respond_time_request(p_request_id uuid, p_action text, p_time timestamptz default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := private.me('worker');
  v_req public.quote_time_requests;
  v_quote public.quotes;
  v_job public.jobs;
  v_time timestamptz;
begin
  select * into v_req from public.quote_time_requests where id = p_request_id;
  if not found then
    raise exception 'request not found';
  end if;
  select * into v_job from public.jobs where id = (select job_id from public.quotes where id = v_req.quote_id) for update;
  select * into v_quote from public.quotes where id = v_req.quote_id and worker_id = v_uid for update;
  if not found then
    raise exception 'request not found';
  end if;
  select * into v_req from public.quote_time_requests where id = p_request_id for update;
  if v_req.status <> 'pending' or v_quote.status <> 'sent' or v_job.status <> 'quoted' then
    raise exception 'the customer already decided on your quote';
  end if;

  if p_action = 'accept' then
    if v_req.window_to is null then
      v_time := v_req.window_from;
    else
      if p_time is null or p_time < v_req.window_from or p_time > v_req.window_to then
        raise exception 'choose a time inside the window the customer asked for';
      end if;
      v_time := p_time;
    end if;
    perform private.check_arrival_time(v_job, v_time);
    update public.quotes set visit_start = v_time, visit_end = v_time + interval '1 hour', revision = revision + 1 where id = v_quote.id;
    update public.quote_time_requests set status = 'accepted', response_time = v_time, responded_at = now() where id = v_req.id;
    perform private.record(v_job.id, 'time_change_accepted', v_uid, jsonb_build_object('quote_id', v_quote.id, 'time', v_time), true);
    perform private.notify(v_job.resident_id, 'time_change_accepted', v_job.id,
      jsonb_build_object('title', v_job.title, 'quote_id', v_quote.id, 'time', v_time));

  elsif p_action = 'counter' then
    perform private.check_arrival_time(v_job, p_time);
    update public.quotes set visit_start = p_time, visit_end = p_time + interval '1 hour', revision = revision + 1 where id = v_quote.id;
    update public.quote_time_requests set status = 'countered', response_time = p_time, responded_at = now() where id = v_req.id;
    perform private.record(v_job.id, 'time_change_countered', v_uid, jsonb_build_object('quote_id', v_quote.id, 'time', p_time), true);
    perform private.notify(v_job.resident_id, 'time_change_countered', v_job.id,
      jsonb_build_object('title', v_job.title, 'quote_id', v_quote.id, 'time', p_time));

  elsif p_action = 'decline' then
    update public.quote_time_requests set status = 'declined', responded_at = now() where id = v_req.id;
    update public.quotes set status = 'withdrawn', decided_at = now() where id = v_quote.id;
    perform private.recompute_job_stage(v_job.id);
    perform private.record(v_job.id, 'time_change_declined', v_uid, jsonb_build_object('quote_id', v_quote.id), true);
    perform private.notify(v_job.resident_id, 'time_change_declined', v_job.id,
      jsonb_build_object('title', v_job.title, 'quote_id', v_quote.id));

  else
    raise exception 'choose accept, counter or decline';
  end if;
end;
$$;

-- my_time_requests: the requests waiting for the signed-in worker --------------------------------------------------------------------------------
create function public.my_time_requests()
returns table (request_id uuid, quote_id uuid, job_id uuid, job_code text, job_title text, round smallint,
               window_from timestamptz, window_to timestamptz, current_start timestamptz, created_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := private.me('worker', false);
begin
  return query
    select r.id, q.id, j.id, j.code, j.title, r.round, r.window_from, r.window_to, q.visit_start, r.created_at
      from public.quote_time_requests r
      join public.quotes q on q.id = r.quote_id
      join public.jobs j on j.id = q.job_id
     where q.worker_id = v_uid and r.status = 'pending' and q.status = 'sent'
     order by r.created_at;
end;
$$;

-- The customer's view of a quote: the latest request and how many are left (appended columns; the existing ones are unchanged) -----------------
create or replace view public.resident_quotes with (security_invoker = false) as
SELECT q.id,
    q.job_id,
    q.status,
    q.labour,
    q.materials,
    q.materials_note,
    q.other_amount,
    q.other_note,
    q.total,
    q.visit_start,
    q.visit_end,
    q.note,
    q.created_at,
    q.worker_id,
    p.full_name AS worker_name,
    p.avatar_path,
    wd.rating_avg,
    wd.rating_count,
    wd.jobs_done,
    wd.experience_years,
    wd.visit_fee,
    wd.voice_intro_path,
    wd.jobs_done >= private.setting_int('top_rated_min_jobs'::text, 10) AND wd.rating_avg >= ((get_setting('top_rated_min_rating'::text) #>> '{}'::text[])::numeric) AS is_top_rated,
        CASE
            WHEN q.status = 'accepted'::quote_status THEN p.phone
            ELSE NULL::text
        END AS worker_phone,
    wd.about AS worker_about,
    q.material_bill_path,
    q.revision,
    q.busy_eta_minutes,
    (select r.status from public.quote_time_requests r where r.quote_id = q.id order by r.round desc limit 1) AS time_request_status,
    (select r.window_from from public.quote_time_requests r where r.quote_id = q.id order by r.round desc limit 1) AS time_request_from,
    (select r.window_to from public.quote_time_requests r where r.quote_id = q.id order by r.round desc limit 1) AS time_request_to,
    (select r.response_time from public.quote_time_requests r where r.quote_id = q.id order by r.round desc limit 1) AS time_request_response,
    greatest(0, private.setting_int('time_request_max_rounds', 3) - (select count(*) from public.quote_time_requests r where r.quote_id = q.id)::integer) AS time_requests_left
   FROM quotes q
     JOIN jobs j ON j.id = q.job_id
     JOIN profiles p ON p.id = q.worker_id
     JOIN worker_details wd ON wd.profile_id = q.worker_id
  WHERE j.resident_id = (( SELECT auth.uid() AS uid)) AND NOT q.busy_eta_pending AND (q.status = ANY (ARRAY['sent'::quote_status, 'accepted'::quote_status, 'rejected'::quote_status, 'not_selected'::quote_status]));

-- Push switches: the customer's new notices belong to "quotes"; a worker must always hear that the customer asked for another time ---------------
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

-- Grants ---------------------------------------------------------------------------------------------------------------------------------------------
revoke all on function public.request_another_time(uuid, timestamptz, timestamptz) from public, anon;
revoke all on function public.respond_time_request(uuid, text, timestamptz) from public, anon;
revoke all on function public.my_time_requests() from public, anon;
grant execute on function public.request_another_time(uuid, timestamptz, timestamptz) to authenticated;
grant execute on function public.respond_time_request(uuid, text, timestamptz) to authenticated;
grant execute on function public.my_time_requests() to authenticated;
