-- Migration 0105: what the job page needs to explain a visit time (owner, 5 Dec 2026). Read-only, staff only; no table, rule or workflow changes.
--
-- public.admin_job_schedule(p_job) returns one object:
--   requested   what the customer asked for: preferred_date, window_from, window_to, urgency (the customer picks only the DAY since 0085)
--   agreed      the final visit time on the job: scheduled_start, scheduled_end (null until a quote is accepted)
--   overdue     null, or { since, minutes } when the job is scheduled and its agreed start was more than 2 hours ago (the same 2-hour rule as
--               private.overdue_visits(), both apps and the dashboard). Unlike the dashboard list, this is a plain time check: the dashboard leaves out a
--               job that is already listed as stuck, or has a pending cancellation request or an open report, so that a job is listed once; the job
--               page shows all of those anyway, so it says "overdue" whenever the time has passed.
--   quotes      one entry per quote on the job (accepted first), each with the worker, its state, the time the worker FIRST proposed (from the
--               quote_sent event), the time now on the quote, and every request for another time (round, the window the customer asked for, the
--               answer: pending, accepted, countered or declined, the time the worker settled on, and when each step happened)
--
-- Why a function: the portal's timeline only prints the name of each event; the times live in quote_time_requests (no policy and no grant, by design)
-- and in the event payloads. Staff and nobody else can read them through this function (is_admin(), a code-verified session).

create or replace function public.admin_job_schedule(p_job uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_j public.jobs;
  v_out jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  select * into v_j from public.jobs where id = p_job and status <> 'draft';
  if not found then
    raise exception 'no such job';
  end if;

  v_out := jsonb_build_object(
    'requested', jsonb_build_object(
      'preferred_date', v_j.preferred_date, 'window_from', v_j.window_from, 'window_to', v_j.window_to, 'urgency', v_j.urgency),
    'agreed', jsonb_build_object('start', v_j.scheduled_start, 'end', v_j.scheduled_end),
    'overdue', case
                 when v_j.status = 'scheduled' and v_j.scheduled_start is not null and v_j.scheduled_start + interval '2 hours' < now()
                 then jsonb_build_object('since', v_j.scheduled_start + interval '2 hours',
                                         'minutes', floor(extract(epoch from (now() - v_j.scheduled_start)) / 60)::integer)
                 else null
               end,
    'quotes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', q.id, 'worker_name', p.full_name, 'status', q.status, 'accepted', coalesce(q.id = v_j.accepted_quote_id, false),
               'proposed_start', (select e.payload ->> 'visit_start' from public.job_events e
                                   where e.job_id = q.job_id and e.event_type = 'quote_sent' and e.actor_id = q.worker_id
                                   order by e.created_at, e.id limit 1),
               'proposed_end', (select e.payload ->> 'visit_end' from public.job_events e
                                 where e.job_id = q.job_id and e.event_type = 'quote_sent' and e.actor_id = q.worker_id
                                 order by e.created_at, e.id limit 1),
               'visit_start', q.visit_start, 'visit_end', q.visit_end, 'revision', q.revision,
               'requests', coalesce((
                 select jsonb_agg(jsonb_build_object(
                          'round', r.round, 'from', r.window_from, 'to', r.window_to, 'status', r.status,
                          'response_time', r.response_time, 'asked_at', r.created_at, 'answered_at', r.responded_at)
                        order by r.round)
                   from public.quote_time_requests r where r.quote_id = q.id), '[]'::jsonb))
             order by coalesce(q.id = v_j.accepted_quote_id, false) desc, q.created_at desc, q.id)
        from public.quotes q
        left join public.profiles p on p.id = q.worker_id
       where q.job_id = p_job), '[]'::jsonb));
  return v_out;
end;
$$;

revoke all on function public.admin_job_schedule(uuid) from public, anon;
grant execute on function public.admin_job_schedule(uuid) to authenticated;
