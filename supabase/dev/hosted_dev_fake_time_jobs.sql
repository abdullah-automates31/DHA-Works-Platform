-- Four FAKE open jobs that have only a DAY (no time), to test the new booking-time flow (migration 0085, 29 Nov 2026).
-- DEV only. Titles start with "[FAKE] TIME-" so they are easy to find and remove. Run again for a fresh pair (it removes its own earlier rows).
--
--   supabase db query --linked -f supabase/dev/hosted_dev_fake_time_jobs.sql        (repo root; DEV is the linked project)
--
-- The resident is +923000000101 (test account) and the worker is +923323524005 (the owner's test worker). The jobs are tomorrow in Karachi
-- time, in the worker's own category and area, so they appear in the worker's Open jobs. No notification is sent to anyone.
-- Then: the worker quotes with an arrival time (iPhone, Expo). To see "the customer asked for another time", run
-- supabase/dev/hosted_dev_fake_time_request.sql.

do $$
declare
  v_resident_phone constant text := '+923000000101';
  v_worker_phone constant text := '+923323524005';
  v_resident uuid;
  v_worker uuid;
  v_address uuid;
  v_phase smallint;
  v_lane text;
  v_category smallint;
  v_job uuid;
  v_i int;
  v_day date := (now() at time zone 'Asia/Karachi')::date + 1;
  v_titles text[] := array['Kitchen tap dripping (day only)', 'Bathroom light not working (day only)', 'Fan makes a noise (day only)', 'Door handle loose (day only)'];
begin
  select id into v_resident from public.profiles where role = 'resident' and phone = v_resident_phone;
  select id into v_worker from public.profiles where role = 'worker' and phone = v_worker_phone;
  if v_resident is null or v_worker is null then raise exception 'resident or worker not found on this project'; end if;
  select a.id, a.phase, a.lane into v_address, v_phase, v_lane from public.addresses a where a.resident_id = v_resident
    order by a.is_default desc nulls last, a.created_at limit 1;
  if v_address is null then raise exception 'this resident has no address'; end if;
  if not exists (select 1 from public.worker_areas where worker_id = v_worker and phase = v_phase) then
    raise exception 'the worker does not serve phase % (the resident address)', v_phase;
  end if;
  select category_id into v_category from public.worker_categories where worker_id = v_worker order by category_id limit 1;
  if v_category is null then raise exception 'the worker has no category'; end if;

  -- an earlier run of this script
  update public.jobs set accepted_quote_id = null where title like '[FAKE] TIME-%';
  delete from public.notifications where job_id in (select id from public.jobs where title like '[FAKE] TIME-%');
  delete from public.job_events where job_id in (select id from public.jobs where title like '[FAKE] TIME-%');
  delete from public.quote_time_requests where quote_id in (select q.id from public.quotes q join public.jobs j on j.id = q.job_id where j.title like '[FAKE] TIME-%');
  delete from public.quotes where job_id in (select id from public.jobs where title like '[FAKE] TIME-%');
  delete from public.job_interests where job_id in (select id from public.jobs where title like '[FAKE] TIME-%');
  delete from public.job_private where job_id in (select id from public.jobs where title like '[FAKE] TIME-%');
  delete from public.jobs where title like '[FAKE] TIME-%';

  for v_i in 1..4 loop
    insert into public.jobs (resident_id, category_id, address_id, phase, lane, title, description, urgency, status, posted_at, preferred_date)
    values (v_resident, v_category, v_address, v_phase, v_lane, '[FAKE] TIME-0' || v_i || ' ' || v_titles[v_i],
            'Fake job with only a day, to test the arrival-time flow. Safe to ignore.', 'scheduled', 'open', now(), v_day)
    returning id into v_job;
    insert into public.job_private (job_id, plot_no, floor, resident_phone) values (v_job, '118-C', 'Ground', v_resident_phone);
  end loop;
  raise notice 'created 4 day-only jobs for %', v_day;
end $$;

select code, title, status, preferred_date, window_from from public.jobs where title like '[FAKE] TIME-%' order by title;
