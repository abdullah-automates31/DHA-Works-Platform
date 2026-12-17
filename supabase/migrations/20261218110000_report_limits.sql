-- 0125 (18 Dec 2026): limits on filing reports.
--
-- Found in the worker-app audit of 18 Dec: file_report (0007) had no limit, so one worker or resident could file dozens of
-- reports on the same job and flood the staff queue (each one also notifies every admin). Support requests already had limits
-- (0067: 3 open, 5 a day); reports had none.
--
-- New rules, for workers and residents alike (both apps call this function):
--   * per job: at most 3 reports from the same person that staff have not resolved yet (status new or in_review).
--     "I feel unsafe" is outside this limit (never blocked, and never counted): a person in danger can always tell DHA.
--   * per person: at most 10 reports in 24 hours, every kind counted (far above any real need; stops a flood).
-- Everything else is exactly as in 0007 (who may report, from which stage, the reporting window, photos, flags, notices).

create or replace function public.file_report(
  p_job_id uuid, p_kind public.report_kind, p_text text default null, p_photo_paths text[] default '{}'
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_job public.jobs;
  v_role public.user_role;
  v_against uuid;
  v_id uuid;
  v_window integer := private.setting_int('report_window_days', 7);
begin
  select * into v_job from public.jobs where id = p_job_id;
  if not found then
    raise exception 'job not found';
  end if;
  if v_job.resident_id = v_uid then
    v_role := 'resident';
    v_against := v_job.accepted_worker_id;
  elsif v_job.accepted_worker_id = v_uid then
    v_role := 'worker';
    v_against := v_job.resident_id;
  else
    raise exception 'job not found';
  end if;
  if v_job.status not in ('scheduled', 'in_progress', 'completed', 'cash_collected', 'reviewed', 'disputed') then
    raise exception 'reports are possible once the job is scheduled';
  end if;
  if v_job.completed_at is not null and now() > v_job.completed_at + make_interval(days => v_window) then
    raise exception 'the reporting period for this job has ended';
  end if;
  if (select account_status from public.profiles where id = v_uid) <> 'active' then
    raise exception 'your account is suspended';
  end if;
  -- 0125: limits (unsafe reports are outside the per-job limit: never blocked, never counted)
  if p_kind <> 'unsafe' and (select count(*) from public.reports r
                              where r.job_id = p_job_id and r.reporter_id = v_uid and r.kind <> 'unsafe'
                                and r.status in ('new', 'in_review')) >= 3 then
    raise exception 'you already have 3 open reports on this job; DHA staff will look at them first';
  end if;
  if (select count(*) from public.reports r where r.reporter_id = v_uid and r.created_at > now() - interval '24 hours') >= 10 then
    raise exception 'too many reports today; please try again tomorrow or call DHA support';
  end if;

  insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text)
  values (p_job_id, v_uid, v_against, v_role, p_kind, p_text)
  returning id into v_id;
  insert into public.report_photos (report_id, storage_path)
  select v_id, path from unnest(p_photo_paths) path where path like v_uid::text || '/%';

  -- Safety and price reports flag the job for staff without changing its status.
  if p_kind in ('unsafe', 'cash_price') and v_job.under_review_reason is null then
    update public.jobs set under_review_reason = 'report_' || p_kind::text where id = p_job_id;
  end if;
  perform private.record(p_job_id, 'report_filed', v_uid, jsonb_build_object('kind', p_kind, 'report_id', v_id));
  perform private.notify_admins(case when p_kind = 'unsafe' then 'unsafe_report' else 'report_received' end,
    p_job_id, jsonb_build_object('report_id', v_id, 'kind', p_kind));
  return v_id;
end;
$$;
