-- Fourteen more FAKE scheduled jobs for ONE resident on hosted DEV, to test the customer app's My jobs tabs and "Show more"
-- (28 Nov 2026, owner request: at least 20 cards in Active, Completed and All). DEV only. It adds jobs, interests and accepted
-- quotes; it never touches users, auth, dues or settings. Every title starts with "[FAKE] RJ-" so it is easy to find and remove.
--
--   supabase db query --linked -f supabase/dev/hosted_dev_fake_resident_jobs.sql        (repo root; DEV is the linked project)
--
-- Scheduled jobs do not expire (open jobs expire after 24 hours), so these keep the Active tab above 20 for good. The jobs
-- are won by the worker below, so they also show in that worker's Active tab. One visit a day from 6 Dec, 10:00 to 11:00 Karachi
-- time. Run it again for a fresh set (it first removes its own earlier rows).

do $$
declare
  v_resident_phone constant text := '+923000000101';
  v_worker_phone constant text := '+923323524005';
  v_resident uuid;
  v_worker uuid;
  v_address uuid;
  v_phase smallint;
  v_lane text;
  v_job uuid;
  v_quote uuid;
  v_i int;
  v_start timestamptz;
  v_day timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi');
  v_titles text[] := array[
    'Kitchen exhaust fan noisy', 'Replace tap washers', 'Fix leaking bathroom pipe', 'Install two wall lights',
    'AC service before summer', 'Hang a shelf and two mirrors', 'Door lock keeps jamming', 'Water tank float valve',
    'Paint the gate', 'Swap four switches', 'Unblock the kitchen sink', 'Repair the balcony railing',
    'Fit a new ceiling fan', 'Check the geyser thermostat'];
begin
  select id into v_resident from public.profiles where role = 'resident' and phone = v_resident_phone;
  select id into v_worker from public.profiles where role = 'worker' and phone = v_worker_phone;
  if v_resident is null or v_worker is null then raise exception 'resident or worker not found on this project'; end if;
  select a.id, a.phase, a.lane into v_address, v_phase, v_lane from public.addresses a where a.resident_id = v_resident
    order by a.is_default desc nulls last, a.created_at limit 1;
  if v_address is null then raise exception 'this resident has no address'; end if;

  -- an earlier run of this script
  update public.jobs set accepted_quote_id = null where title like '[FAKE] RJ-%';
  delete from public.notifications where job_id in (select id from public.jobs where title like '[FAKE] RJ-%');
  delete from public.job_events where job_id in (select id from public.jobs where title like '[FAKE] RJ-%');
  delete from public.quotes where job_id in (select id from public.jobs where title like '[FAKE] RJ-%');
  delete from public.job_interests where job_id in (select id from public.jobs where title like '[FAKE] RJ-%');
  delete from public.job_private where job_id in (select id from public.jobs where title like '[FAKE] RJ-%');
  delete from public.jobs where title like '[FAKE] RJ-%';

  for v_i in 1..14 loop
    v_start := v_day + ((v_i + 7) || ' days')::interval + interval '10 hours';
    insert into public.jobs (resident_id, category_id, address_id, phase, lane, title, description, urgency, status, posted_at,
                             scheduled_start, scheduled_end)
    values (v_resident, ((v_i - 1) % 8 + 1)::smallint, v_address, v_phase, v_lane,
            '[FAKE] RJ-' || lpad(v_i::text, 2, '0') || ' ' || v_titles[v_i], 'Fake job to test My jobs paging. Safe to ignore.', 'asap',
            'scheduled', now() - ((v_i) || ' hours')::interval, v_start, v_start + interval '1 hour')
    returning id into v_job;
    insert into public.job_private (job_id, plot_no, floor, resident_phone) values (v_job, '118-C', 'Ground', v_resident_phone);
    insert into public.job_interests (job_id, worker_id, created_at) values (v_job, v_worker, now() - (v_i || ' hours')::interval + interval '20 minutes');
    insert into public.quotes (job_id, worker_id, labour, materials, other_amount, visit_start, visit_end, status, created_at, decided_at)
    values (v_job, v_worker, 1200 + v_i * 100, 0, 0, v_start, v_start + interval '1 hour', 'accepted',
            now() - (v_i || ' hours')::interval + interval '40 minutes', now() - (v_i || ' hours')::interval + interval '70 minutes')
    returning id into v_quote;
    update public.jobs set accepted_worker_id = v_worker, accepted_quote_id = v_quote where id = v_job;
  end loop;
end $$;

select code, status, title, scheduled_start from public.jobs where title like '[FAKE] RJ-%' order by title;

-- To remove them later (run by hand, in this order):
--   update public.jobs set accepted_quote_id = null where title like '[FAKE] RJ-%';
--   delete from public.quotes where job_id in (select id from public.jobs where title like '[FAKE] RJ-%');
--   delete from public.job_interests where job_id in (select id from public.jobs where title like '[FAKE] RJ-%');
--   delete from public.job_private where job_id in (select id from public.jobs where title like '[FAKE] RJ-%');
--   delete from public.job_events where job_id in (select id from public.jobs where title like '[FAKE] RJ-%');
--   delete from public.jobs where title like '[FAKE] RJ-%';
