-- Migration 0118: the customer may call the worker while the quote is waiting (owner, 16 Dec 2026, relaying Shariq).
--
-- Decision (docs/DECISIONS.md, 16 Dec): there is no counter-offer button. A customer who wants another price calls the worker,
-- and the worker changes the quote (once, before acceptance: revise_quote, quotes.price_revisions). Until now the customer only
-- got the worker's phone after accepting (resident_quotes.worker_phone, since 0010), so there was no number to call while the
-- price could still change.
--
-- Change: resident_quotes.worker_phone is also returned for the LIVE quote: status 'sent' while the job is 'quoted' (the
-- claim-and-lock stage: one worker, one waiting quote). Nothing else changes:
--   * a rejected, not-selected, withdrawn or expired quote still shows no phone, and neither does a 'sent' quote on a job that
--     is no longer 'quoted' (cancelled or expired jobs);
--   * a held busy-worker quote (busy_eta_pending) is still not in the view at all;
--   * the worker still sees NOTHING of the customer (name, phone, plot, address) before acceptance: worker_feed and
--     worker_jobs are untouched.
-- The view keeps every column, its order and security_invoker = false (see 0108); only the CASE for worker_phone changes.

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
            WHEN q.status = 'sent'::quote_status AND j.status = 'quoted'::job_status THEN p.phone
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
