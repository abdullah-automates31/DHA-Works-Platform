-- Migration 0104: reactivating a worker clears the "worker suspended" flags that the suspension put on their jobs (owner, 5 Dec 2026).
--
-- Before: suspending a worker flags their live jobs for staff (jobs.under_review_reason = 'worker_suspended'), but reactivating the worker left
-- every flag in place and staff had to press Resume on each job one by one (admin_job_resume).
--
-- Now both ways of ending a suspension clear those flags in the same transaction:
--   * staff press Reactivate (public.admin_set_account_status with p_suspend = false), and
--   * a timed suspension ends by itself (private.lift_expired_suspensions, cron dw-lift-suspensions).
--
-- What is cleared (private.clear_worker_suspension_flags), and nothing else:
--   * only the reason 'worker_suspended'. A 'report_unsafe' or 'report_cash_price' flag is never touched, and neither is any other reason;
--   * only jobs that are still live (scheduled or in progress) and whose ACCEPTED quote belongs to this worker (the same set the suspension flagged);
--   * a job that has an open report (status new or in_review) keeps its flag, so staff still decide it;
--   * cancelled, expired, completed and other closed jobs are never resumed.
-- Each job gets a 'review_cleared' event and an audit row ('worker_reactivated'); the reactivation audit row lists the job codes it cleared
-- (new_data.jobs_cleared), so one row answers "which jobs did that reactivation release".
--
-- Not changed: the signatures and grants of admin_set_account_status and lift_expired_suspensions, the suspension itself, admin_job_resume (staff
-- can still resume a job by hand), and what a job under review means for anyone. A job whose worker is suspended again later is flagged again
-- by the suspension, as before. Reactivation never cancels, resumes or reassigns anything else.

create function private.clear_worker_suspension_flags(p_worker uuid, p_actor uuid)
returns text[]
language plpgsql security definer set search_path = ''
as $$
declare
  v_job record;
  v_codes text[] := '{}';
begin
  for v_job in
    select j.id, j.code
      from public.jobs j
     where j.under_review_reason = 'worker_suspended'
       and j.status in ('scheduled', 'in_progress')
       and exists (select 1 from public.quotes q where q.job_id = j.id and q.worker_id = p_worker and q.status = 'accepted')
       and not exists (select 1 from public.reports r where r.job_id = j.id and r.status <> 'resolved')
     order by j.code
       for update of j
  loop
    update public.jobs set under_review_reason = null where id = v_job.id;
    perform private.record(v_job.id, 'review_cleared', p_actor, jsonb_build_object('reason', 'worker_reactivated'));
    v_codes := v_codes || v_job.code;
  end loop;
  return v_codes;
end;
$$;

revoke all on function private.clear_worker_suspension_flags(uuid, uuid) from public, anon, authenticated;

-- The same function as 0053 with one change: the reactivation branch clears the flags and the audit row lists the jobs.
create or replace function public.admin_set_account_status(p_profile uuid, p_suspend boolean, p_reason text, p_days integer default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_job uuid;
  v_cleared text[] := '{}';
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_profile = v_uid then
    raise exception 'you cannot change your own account';
  end if;
  select * into v_p from public.profiles where id = p_profile for update;
  if not found or v_p.role not in ('worker', 'resident') then
    raise exception 'no such user';
  end if;
  if v_reason is null or char_length(v_reason) < 3 or char_length(v_reason) > 500 then
    raise exception 'write a reason (3 to 500 characters)';
  end if;
  if p_days is not null and (not p_suspend or p_days < 1 or p_days > 365) then
    raise exception 'a suspension lasts 1 to 365 days (leave it empty to suspend until staff lift it)';
  end if;

  if p_suspend then
    if v_p.account_status = 'suspended' then
      raise exception 'this account is already suspended';
    end if;
    update public.profiles
       set account_status = 'suspended', suspended_at = now(), suspension_reason = v_reason,
           suspended_until = case when p_days is null then null else now() + make_interval(days => p_days) end
     where id = p_profile;
    if v_p.role = 'worker' then
      for v_job in
        select j.id from public.jobs j
         where j.status in ('scheduled', 'in_progress')
           and exists (select 1 from public.quotes q where q.job_id = j.id and q.worker_id = p_profile and q.status = 'accepted')
           and j.under_review_reason is null
         for update
      loop
        update public.jobs set under_review_reason = 'worker_suspended' where id = v_job;
        perform private.record(v_job, 'under_review', v_uid, jsonb_build_object('reason', 'worker_suspended'));
      end loop;
    end if;
  else
    if v_p.account_status <> 'suspended' then
      raise exception 'this account is not suspended';
    end if;
    update public.profiles
       set account_status = 'active', suspended_at = null, suspended_until = null, suspension_reason = null
     where id = p_profile;
    if v_p.role = 'worker' then
      v_cleared := private.clear_worker_suspension_flags(p_profile, v_uid);
    end if;
  end if;

  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, case when p_suspend then 'account_suspended' else 'account_reactivated' end, 'profiles', p_profile::text,
          jsonb_build_object('account_status', v_p.account_status),
          jsonb_build_object('account_status', case when p_suspend then 'suspended' else 'active' end, 'days', p_days)
            || case when p_suspend then '{}'::jsonb else jsonb_build_object('jobs_cleared', to_jsonb(v_cleared)) end,
          v_reason);
end;
$$;

revoke all on function public.admin_set_account_status(uuid, boolean, text, integer) from public, anon;
grant execute on function public.admin_set_account_status(uuid, boolean, text, integer) to authenticated;

-- A timed suspension that ends by itself behaves the same way. The account trigger still sends the "active again" notice.
create or replace function private.lift_expired_suspensions() returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_ids uuid[];
  v_id uuid;
  v_role public.user_role;
  v_codes text[];
begin
  with lifted as (
    update public.profiles
       set account_status = 'active', suspended_at = null, suspended_until = null, suspension_reason = null
     where account_status = 'suspended' and suspended_until is not null and suspended_until <= now()
    returning id
  )
  select coalesce(array_agg(id), '{}'::uuid[]) into v_ids from lifted;

  foreach v_id in array v_ids loop
    select role into v_role from public.profiles where id = v_id;
    v_codes := case when v_role = 'worker' then private.clear_worker_suspension_flags(v_id, null) else '{}'::text[] end;
    insert into public.audit_log (actor_id, action, table_name, record_id, new_data)
    values (null, 'account_reactivated', 'profiles', v_id::text,
            jsonb_build_object('account_status', 'active', 'reason', 'suspension ended', 'jobs_cleared', to_jsonb(v_codes)));
  end loop;
  return coalesce(cardinality(v_ids), 0);
end;
$$;
