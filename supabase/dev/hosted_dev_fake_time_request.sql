-- Plays the CUSTOMER asking for another arrival time on the FAKE test jobs (29 Nov 2026), so the worker app shows its answer card.
-- DEV only. Run it AFTER the worker has sent a quote on the job(s) made by hosted_dev_fake_time_jobs.sql:
--
--   supabase db query --linked -f supabase/dev/hosted_dev_fake_time_request.sql        (repo root; DEV is the linked project)
--
-- It calls the real function request_another_time as the test resident, so every rule applies (same day, 8 AM to 9 PM, 30 minutes
-- ahead, not the time already offered). TIME-01 and TIME-03 ask for one exact time (5 PM); TIME-02 and TIME-04 ask for a window (4 PM to 6 PM).
-- A job the worker has not quoted yet is skipped with a notice.

do $$
declare
  v_resident uuid;
  r record;
  v_from timestamptz;
  v_to timestamptz;
begin
  select id into v_resident from public.profiles where role = 'resident' and phone = '+923000000101';
  if v_resident is null then raise exception 'test resident not found'; end if;

  for r in
    select j.title, j.preferred_date, q.id as quote_id, q.visit_start
      from public.jobs j join public.quotes q on q.job_id = j.id and q.status = 'sent'
     where j.title like '[FAKE] TIME-%' and j.resident_id = v_resident
     order by j.title
  loop
    if r.title like '[FAKE] TIME-01%' or r.title like '[FAKE] TIME-03%' then
      v_from := ((r.preferred_date + time '17:00') at time zone 'Asia/Karachi'); v_to := null;
    else
      v_from := ((r.preferred_date + time '16:00') at time zone 'Asia/Karachi'); v_to := ((r.preferred_date + time '18:00') at time zone 'Asia/Karachi');
    end if;
    perform set_config('request.jwt.claims', json_build_object('sub', v_resident, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    perform public.request_another_time(r.quote_id, v_from, v_to);
    execute 'reset role';
    raise notice 'asked for another time on %', r.title;
  end loop;
end $$;

select j.title, r.round, r.status, r.window_from, r.window_to
  from public.quote_time_requests r join public.quotes q on q.id = r.quote_id join public.jobs j on j.id = q.job_id
 where j.title like '[FAKE] TIME-%' order by j.title, r.round;
