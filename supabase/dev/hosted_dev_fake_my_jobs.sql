-- Twenty FAKE jobs for ONE worker on hosted DEV, to test the My jobs tabs and "Show more" paging (28 Nov 2026, owner request).
-- DEV only. It adds jobs, interests, quotes and cash rows; it never touches users, auth, dues or settings. Every job title
-- starts with "[FAKE] MJ-" so the jobs are easy to find and remove (cleanup at the bottom).
--
--   supabase db query --linked -f supabase/dev/hosted_dev_fake_my_jobs.sql        (repo root; DEV is the linked project)
--
-- Who: the worker with the phone below. The jobs belong to the resident and address of that worker's existing test jobs.
-- Mix: 5 interested + 4 quoted + 6 scheduled = 15 for the Active tab, and 5 finished (cash collected) for the Completed tab.
-- The 5 interested and 4 quoted jobs are open jobs: like every open job they expire after 24 hours (job_expiry_hours), so run
-- this shortly before testing. Run it again for a fresh set (it first removes its own earlier rows).

do $$
declare
  v_phone constant text := '+923323524005';
  v_worker uuid;
  v_resident uuid;
  v_address uuid;
  v_phase smallint;
  v_lane text;
  v_resident_phone text;
  v_job uuid;
  v_quote uuid;
  v_i int;
  v_kind text;
  v_status text;
  v_day timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi');
  v_start timestamptz;
  v_labour int;
  v_posted timestamptz;
  v_titles text[] := array[
    'Geyser pilot light keeps going off', 'Kitchen tap leaking', 'Ceiling fan not turning', 'AC not cooling',
    'Bathroom drain blocked', 'Socket sparking in lounge', 'Fix door handle and lock', 'Flush tank running',
    'Two lights not working', 'Wardrobe needs assembling', 'Water pump noisy', 'Replace bedroom switches',
    'AC gas refill', 'Paint one bedroom wall', 'Curtain rods to hang', 'Washing machine hose leaking',
    'Install two ceiling fans', 'Sink trap replacement', 'Gate hinge repair', 'Shower mixer replacement'];
begin
  select id into v_worker from public.profiles where role = 'worker' and phone = v_phone;
  if v_worker is null then raise exception 'no worker with that phone on this project'; end if;

  select j.resident_id, j.address_id, j.phase, j.lane into v_resident, v_address, v_phase, v_lane
    from public.jobs j where j.accepted_worker_id = v_worker and j.address_id is not null
    group by 1, 2, 3, 4 order by count(*) desc limit 1;
  if v_resident is null then raise exception 'this worker has no earlier job to copy a resident and address from'; end if;
  select phone into v_resident_phone from public.profiles where id = v_resident;

  -- an earlier run of this script
  update public.jobs set accepted_quote_id = null where title like '[FAKE] MJ-%';
  delete from public.notifications where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
  delete from public.cash_records where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
  delete from public.job_events where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
  delete from public.quotes where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
  delete from public.job_interests where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
  delete from public.job_private where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
  delete from public.jobs where title like '[FAKE] MJ-%';

  for v_i in 1..20 loop
    v_kind := case when v_i <= 5 then 'interested' when v_i <= 9 then 'quoted' when v_i <= 15 then 'scheduled' else 'finished' end;
    v_status := case v_kind when 'interested' then 'interested' when 'quoted' then 'quoted' when 'scheduled' then 'scheduled' else 'cash_collected' end;
    v_labour := 1000 + v_i * 150;
    -- open jobs were posted a few hours ago (they expire 24 hours after posting); the others earlier
    v_posted := case when v_kind in ('interested', 'quoted') then now() - (v_i || ' hours')::interval else now() - ((v_i - 9) || ' days')::interval end;
    -- scheduled: one visit a day from the day after tomorrow, 10:00 to 11:00 Karachi time; finished: one a day, going back
    v_start := case when v_kind = 'scheduled' then v_day + ((v_i - 8) || ' days')::interval + interval '10 hours'
                    when v_kind = 'finished' then v_day - ((v_i - 15) || ' days')::interval + interval '10 hours'
                    else v_day + ((v_i + 6) || ' days')::interval + interval '10 hours' end;

    insert into public.jobs (resident_id, category_id, address_id, phase, lane, title, description, urgency, status, posted_at,
                             scheduled_start, scheduled_end, started_at, completed_at)
    values (v_resident, ((v_i - 1) % 8 + 1)::smallint, v_address, v_phase, v_lane,
            '[FAKE] MJ-' || lpad(v_i::text, 2, '0') || ' ' || v_titles[v_i], 'Fake job to test My jobs paging. Safe to ignore.', 'asap', v_status::public.job_status, v_posted,
            case when v_kind in ('scheduled', 'finished') then v_start end,
            case when v_kind in ('scheduled', 'finished') then v_start + interval '1 hour' end,
            case when v_kind = 'finished' then v_start end,
            case when v_kind = 'finished' then v_start + interval '1 hour' end)
    returning id into v_job;

    insert into public.job_private (job_id, plot_no, floor, resident_phone) values (v_job, '118-C', 'Ground', v_resident_phone);
    insert into public.job_interests (job_id, worker_id, created_at) values (v_job, v_worker, v_posted + interval '20 minutes');

    if v_kind <> 'interested' then
      insert into public.quotes (job_id, worker_id, labour, materials, other_amount, visit_start, visit_end, status, created_at, decided_at)
      values (v_job, v_worker, v_labour, 0, 0, v_start, v_start + interval '1 hour',
              case when v_kind = 'quoted' then 'sent' else 'accepted' end::public.quote_status,
              v_posted + interval '40 minutes', case when v_kind = 'quoted' then null else v_posted + interval '70 minutes' end)
      returning id into v_quote;
      if v_kind in ('scheduled', 'finished') then
        update public.jobs set accepted_worker_id = v_worker, accepted_quote_id = v_quote where id = v_job;
      end if;
      if v_kind = 'finished' then
        insert into public.cash_records (job_id, agreed_amount, worker_amount, worker_recorded_at, resident_amount, resident_confirmed_at, matched, quote_difference)
        values (v_job, v_labour, v_labour, v_start + interval '2 hours', v_labour, v_start + interval '2 hours', true, 0);
      end if;
    end if;
  end loop;
end $$;

select code, status, title, scheduled_start from public.jobs where title like '[FAKE] MJ-%' order by title;

-- To remove them later (run by hand, in this order):
--   update public.jobs set accepted_quote_id = null where title like '[FAKE] MJ-%';
--   delete from public.cash_records where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
--   delete from public.quotes where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
--   delete from public.job_interests where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
--   delete from public.job_private where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
--   delete from public.job_events where job_id in (select id from public.jobs where title like '[FAKE] MJ-%');
--   delete from public.jobs where title like '[FAKE] MJ-%';
