-- FAKE jobs at the stages the other seed scripts do not cover, for ONE resident on hosted DEV, to test the customer app's
-- UI in the new colours (12 Dec 2026, owner request). DEV only. It adds jobs, interests, quotes and cash rows; it never
-- touches users, auth, dues or settings. Every title starts with "[FAKE] UI-" so it is easy to find and remove.
--
--   supabase db query --linked -f supabase/dev/hosted_dev_fake_stage_jobs.sql        (repo root; DEV is the linked project)
--
-- Stages (stage names as the customer app shows them): Posted (no worker yet), a worker is interested, Quote received (two
-- jobs), Scheduled for tomorrow, Scheduled but overdue (visit 3 hours ago), In progress, Work completed (cash not yet
-- recorded), Cash collected (waiting for the customer's review).
-- Open jobs (posted, interested, quoted) expire 24 hours after posting (job_expiry_hours), so run this shortly before testing.
-- Run it again for a fresh set (it first removes its own earlier rows).

do $$
declare
  v_resident_phone constant text := '+923000000101';
  v_worker_phone constant text := '+923323524004';
  v_resident uuid;
  v_worker uuid;
  v_address uuid;
  v_phase smallint;
  v_lane text;
  v_job uuid;
  v_quote uuid;
  v_i int;
  v_kind text;
  v_status text;
  v_start timestamptz;
  v_posted timestamptz;
  v_labour int;
  v_now timestamptz := now();
  v_kinds text[] := array['posted', 'interested', 'quoted', 'quoted', 'scheduled', 'overdue', 'in_progress', 'completed', 'cash'];
  v_titles text[] := array[
    'Kitchen tap dripping', 'Bedroom fan wobbling', 'Geyser not heating', 'Two sockets not working',
    'Fix the main gate lock', 'Bathroom light flickering', 'AC filter cleaning and gas check',
    'Replace the toilet seat and flush', 'Water pump pressure low'];
begin
  select id into v_resident from public.profiles where role = 'resident' and phone = v_resident_phone;
  select id into v_worker from public.profiles where role = 'worker' and phone = v_worker_phone;
  if v_resident is null or v_worker is null then raise exception 'resident or worker not found on this project'; end if;
  select a.id, a.phase, a.lane into v_address, v_phase, v_lane from public.addresses a where a.resident_id = v_resident
    order by a.is_default desc nulls last, a.created_at limit 1;
  if v_address is null then raise exception 'this resident has no address'; end if;

  -- an earlier run of this script
  update public.jobs set accepted_quote_id = null where title like '[FAKE] UI-%';
  delete from public.notifications where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
  delete from public.cash_records where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
  delete from public.job_events where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
  delete from public.quotes where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
  delete from public.job_interests where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
  delete from public.job_private where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
  delete from public.jobs where title like '[FAKE] UI-%';

  for v_i in 1..9 loop
    v_kind := v_kinds[v_i];
    v_status := case v_kind when 'posted' then 'open' when 'interested' then 'interested' when 'quoted' then 'quoted'
                            when 'scheduled' then 'scheduled' when 'overdue' then 'scheduled' when 'in_progress' then 'in_progress'
                            when 'completed' then 'completed' else 'cash_collected' end;
    v_labour := 900 + v_i * 250;
    v_posted := case when v_kind in ('posted', 'interested', 'quoted') then v_now - (v_i || ' hours')::interval
                     else v_now - ((v_i + 1) || ' days')::interval end;
    -- visit times: scheduled tomorrow 10:00 Karachi; overdue 3 hours ago; in progress started an hour ago; completed and cash earlier today
    v_start := case v_kind
      when 'scheduled' then (date_trunc('day', v_now at time zone 'Asia/Karachi') at time zone 'Asia/Karachi') + interval '1 day 10 hours'
      when 'overdue' then v_now - interval '3 hours'
      when 'in_progress' then v_now - interval '1 hour'
      when 'completed' then v_now - interval '5 hours'
      when 'cash' then v_now - interval '8 hours'
      else v_now + interval '2 days' end;

    insert into public.jobs (resident_id, category_id, address_id, phase, lane, title, description, urgency, status, posted_at,
                             scheduled_start, scheduled_end, started_at, completed_at)
    values (v_resident, ((v_i - 1) % 8 + 1)::smallint, v_address, v_phase, v_lane,
            '[FAKE] UI-' || lpad(v_i::text, 2, '0') || ' ' || v_titles[v_i], 'Fake job to test the customer app screens. Safe to ignore.', 'asap',
            v_status::public.job_status, v_posted,
            case when v_kind in ('scheduled', 'overdue', 'in_progress', 'completed', 'cash') then v_start end,
            case when v_kind in ('scheduled', 'overdue', 'in_progress', 'completed', 'cash') then v_start + interval '1 hour' end,
            case when v_kind in ('in_progress', 'completed', 'cash') then v_start end,
            case when v_kind = 'completed' then v_start + interval '1 hour' when v_kind = 'cash' then v_start + interval '1 hour' end)
    returning id into v_job;

    insert into public.job_private (job_id, plot_no, floor, resident_phone) values (v_job, '118-C', 'Ground', v_resident_phone);

    if v_kind <> 'posted' then
      insert into public.job_interests (job_id, worker_id, created_at) values (v_job, v_worker, v_posted + interval '20 minutes');
    end if;

    if v_kind not in ('posted', 'interested') then
      insert into public.quotes (job_id, worker_id, labour, materials, other_amount, visit_start, visit_end, status, created_at, decided_at)
      values (v_job, v_worker, v_labour, case when v_kind = 'quoted' then 300 else 0 end, 0, v_start, v_start + interval '1 hour',
              case when v_kind = 'quoted' then 'sent' else 'accepted' end::public.quote_status,
              v_posted + interval '40 minutes', case when v_kind = 'quoted' then null else v_posted + interval '70 minutes' end)
      returning id into v_quote;
      if v_kind <> 'quoted' then
        update public.jobs set accepted_worker_id = v_worker, accepted_quote_id = v_quote where id = v_job;
      end if;
      if v_kind = 'cash' then
        insert into public.cash_records (job_id, agreed_amount, worker_amount, worker_recorded_at, resident_amount, resident_confirmed_at, matched, quote_difference)
        values (v_job, v_labour, v_labour, v_start + interval '2 hours', v_labour, v_start + interval '2 hours', true, 0);
      end if;
    end if;
  end loop;
end $$;

select code, status, title, scheduled_start from public.jobs where title like '[FAKE] UI-%' order by title;

-- To remove them later (run by hand, in this order):
--   update public.jobs set accepted_quote_id = null where title like '[FAKE] UI-%';
--   delete from public.notifications where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
--   delete from public.cash_records where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
--   delete from public.quotes where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
--   delete from public.job_interests where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
--   delete from public.job_private where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
--   delete from public.job_events where job_id in (select id from public.jobs where title like '[FAKE] UI-%');
--   delete from public.jobs where title like '[FAKE] UI-%';
