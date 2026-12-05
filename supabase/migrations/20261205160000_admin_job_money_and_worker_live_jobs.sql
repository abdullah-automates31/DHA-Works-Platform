-- Migration 0102: two read-only staff functions for the admin portal (owner, 5 Dec 2026, items 1 and 2 of the audit checklist).
--
--   admin_job_money(p_job)          the money side of one job for the job page: EVERY quote on the job (accepted, rejected,
--                                   withdrawn, expired, not selected, still sent, held), each with its DHA fee snapshot, and the
--                                   DHA due of the accepted worker with what was paid and what is left.
--   admin_worker_live_jobs(p_worker) the jobs that suspending this worker flags for staff (the same rule as admin_set_account_status:
--                                   scheduled or in progress with the worker's accepted quote), so the Suspend box can list them first.
--
-- Nothing is changed: no table, no existing function, no rule. Both are STABLE, verified admin only (is_admin(), 42501 for everyone
-- else), SECURITY DEFINER with an empty search_path, and executable by signed-in users only (anon has no execute).
-- The DHA fee stays staff-only (migration 0072): the quotes.dha_fee column is still not readable by residents or workers; it is read
-- here inside a function that refuses everyone who is not a verified admin. Customer views, customer functions and the customer app
-- are untouched.

create function public.admin_job_money(p_job uuid)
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
    'quotes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', q.id, 'worker_id', q.worker_id, 'worker_name', p.full_name, 'status', q.status,
               'accepted', q.id = v_j.accepted_quote_id,
               'labour', q.labour, 'materials', q.materials, 'other_amount', q.other_amount, 'total', q.total,
               'dha_fee', q.dha_fee, 'held', q.busy_eta_pending, 'revisions', q.price_revisions,
               'sent_at', q.created_at, 'decided_at', q.decided_at, 'reject_reason', q.reject_reason)
             order by (q.id = v_j.accepted_quote_id) desc, q.created_at desc, q.id)
        from public.quotes q
        left join public.profiles p on p.id = q.worker_id
       where q.job_id = p_job), '[]'::jsonb),
    'due', (
      select jsonb_build_object(
               'id', r.due_id, 'worker_id', r.worker_id, 'amount', r.amount, 'paid', r.paid, 'remaining', r.remaining,
               'accrued_at', r.accrued_at, 'due_at', r.due_at, 'waived', r.waived,
               'waived_at', wd.waived_at, 'waive_reason', wd.waive_reason,
               'status', case when r.waived then 'waived' when r.remaining = 0 then 'paid'
                              when r.due_at < now() then 'overdue' else 'due' end)
        from private.dues_rows(v_j.accepted_worker_id) r
        join public.worker_dues wd on wd.id = r.due_id
       where r.job_id = p_job));
  return v_out;
end;
$$;

create function public.admin_worker_live_jobs(p_worker uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not exists (select 1 from public.profiles where id = p_worker and role = 'worker') then
    raise exception 'no such user';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', j.id, 'code', j.code, 'title', j.title, 'status', j.status,
             'scheduled_start', j.scheduled_start, 'started_at', j.started_at,
             'resident_name', (select full_name from public.profiles where id = j.resident_id),
             'already_flagged', j.under_review_reason is not null,
             'overdue', j.status = 'scheduled' and j.scheduled_start is not null and j.scheduled_start < now() - interval '2 hours')
           order by coalesce(j.scheduled_start, j.started_at, j.created_at), j.id)
      from (select * from public.jobs jj
             where jj.status in ('scheduled', 'in_progress')
               and exists (select 1 from public.quotes q where q.job_id = jj.id and q.worker_id = p_worker and q.status = 'accepted')
             order by coalesce(jj.scheduled_start, jj.started_at, jj.created_at), jj.id
             limit 50) j), '[]'::jsonb);
end;
$$;

revoke all on function public.admin_job_money(uuid), public.admin_worker_live_jobs(uuid) from public, anon;
grant execute on function public.admin_job_money(uuid), public.admin_worker_live_jobs(uuid) to authenticated;
