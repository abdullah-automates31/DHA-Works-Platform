-- Migration 0086 (29 Nov): two more hidden rules become editable in Settings > Jobs and booking, and asking for another time can be switched off.
--   time_request_max_rounds       how many times a customer can ask for another arrival time on one quote (0 = switched off). The customer app
--                                 reads what is left from resident_quotes.time_requests_left, so it follows this value at once.
--   busy_estimate_window_hours    a busy worker must say how long the current job will take when the visit is this soon (was fixed at 6).
-- The arrival hours (8 AM to 9 PM) and the widest window (6 hours) stay fixed: the apps show the same limits.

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
    ('top_rated_min_jobs',       'workers', 'Completed jobs needed for Top rated',                 10::numeric,  1::numeric, 500::numeric, true,  1),
    ('top_rated_min_rating',     'workers', 'Average rating needed for Top rated',                4.5::numeric,  1::numeric,   5::numeric, false, 2),
    ('dha_fee_percent',          'dues',    'DHA fee (% of the worker''s labour price)',           20::numeric,  0::numeric,  60::numeric, false, 1),
    ('dha_fee_min',              'dues',    'Smallest DHA fee per job (Rs)',                       50::numeric,  0::numeric, 5000::numeric, true,  2),
    ('dues_due_days',            'dues',    'Days a worker has to pay a due',                       5::numeric,  1::numeric,  30::numeric, true,  3)
  ) as t(key, grp, label, def, lo, hi, is_int, ord);
$$;

create or replace function public.request_another_time(p_quote_id uuid, p_from timestamptz, p_to timestamptz default null)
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
  if v_max <= 0 then
    raise exception 'asking for another time is switched off';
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
