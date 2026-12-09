-- 0114: analytics exports keep free text out and have a fixed column order. Owner rule (9 Dec 2026): no free-text
-- reason in any export. The live check of 9 Dec found the dues export still carried worker_dues.waive_reason. The function
-- is the 0111 one otherwise; the reply now also has 'columns', the order in which the portal writes the CSV header.
-- Rollback: re-run the 0111 definition of public.admin_analytics_export.

create or replace function public.admin_analytics_export(p_kind text, p_range text default '30d')
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  w record;
  v_uid uuid := auth.uid();
  v_rows jsonb;
  v_n int;
  v_cut boolean;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('jobs', 'workers', 'residents', 'dues', 'payments', 'audit') then
    raise exception 'unknown export' using errcode = '22023';
  end if;
  select * into w from private.analytics_window(p_range, now());
  if (select count(*) from public.audit_log a
       where a.actor_id = v_uid and a.action = 'analytics_exported' and a.created_at > now() - interval '1 hour') >= 10 then
    raise exception 'export limit reached' using errcode = '54000';
  end if;

  case p_kind
    when 'jobs' then
      select jsonb_agg(to_jsonb(x) order by x.posted desc, x.code) into v_rows from (
        select j.code, j.status::text as status, c.name as category, j.phase, j.posted_at as posted, q.decided_at as booked,
               j.started_at as started, j.completed_at as completed,
               (select min(e.created_at) from public.job_events e where e.job_id = j.id
                  and e.event_type in ('cancelled', 'cancelled_by_staff', 'expired', 'closed_no_visit')) as closed,
               case when j.completed_at is not null then 'completed'
                    when j.status = 'cancelled' then 'cancelled'
                    when j.status = 'expired' and exists (select 1 from public.job_events e where e.job_id = j.id and e.event_type = 'closed_no_visit') then 'closed without a visit'
                    when j.status = 'expired' then 'expired without a booking'
                    when j.status = 'disputed' then 'disputed'
                    else 'open or in progress' end as outcome,
               q.total as accepted_value, wp.code as worker_code, wp.full_name as worker_name, rp.code as resident_code
          from public.jobs j
          join public.categories c on c.id = j.category_id
          left join public.quotes q on q.id = j.accepted_quote_id
          left join public.profiles wp on wp.id = j.accepted_worker_id
          left join public.profiles rp on rp.id = j.resident_id
         where j.status <> 'draft' and j.posted_at >= w.w_from and j.posted_at < w.w_to
         order by j.posted_at desc, j.code
         limit 10001) x;
    when 'workers' then
      select jsonb_agg(to_jsonb(x) order by x.registered desc, x.code) into v_rows from (
        select p.code, p.full_name as name, p.verification_status::text as verification, p.account_status::text as account,
               (select string_agg(c.name, '; ' order by c.name) from public.worker_categories wc
                  join public.categories c on c.id = wc.category_id where wc.worker_id = p.id) as categories,
               (select string_agg(wa.phase::text, '; ' order by wa.phase) from public.worker_areas wa where wa.worker_id = p.id) as phases,
               p.created_at as registered,
               (select min(v.decided_at) from public.verification_decisions v where v.profile_id = p.id and v.decision = 'approve') as first_approved,
               (select count(*) from public.jobs j where j.accepted_worker_id = p.id and j.completed_at is not null) as completed_jobs,
               wd.rating_avg as rating, wd.rating_count as reviews
          from public.profiles p
          left join public.worker_details wd on wd.profile_id = p.id
         where p.role = 'worker' and p.created_at >= w.w_from and p.created_at < w.w_to
         order by p.created_at desc, p.code
         limit 10001) x;
    when 'residents' then
      select jsonb_agg(to_jsonb(x) order by x.registered desc, x.code) into v_rows from (
        select p.code, p.full_name as name, p.verification_status::text as verification, p.account_status::text as account,
               p.created_at as registered,
               (select min(v.decided_at) from public.verification_decisions v where v.profile_id = p.id and v.decision = 'approve') as first_approved,
               (select count(*) from public.jobs j where j.resident_id = p.id and j.status <> 'draft') as jobs_posted
          from public.profiles p
         where p.role = 'resident' and p.created_at >= w.w_from and p.created_at < w.w_to
         order by p.created_at desc, p.code
         limit 10001) x;
    when 'dues' then
      select jsonb_agg(to_jsonb(x) order by x.accrued desc, x.job_code) into v_rows from (
        select p.code as worker_code, p.full_name as worker_name, j.code as job_code, d.amount, d.accrued_at as accrued,
               d.due_at as due, d.waived_at as waived
          from public.worker_dues d
          join public.profiles p on p.id = d.worker_id
          join public.jobs j on j.id = d.job_id
         where d.accrued_at >= w.w_from and d.accrued_at < w.w_to
         order by d.accrued_at desc, j.code
         limit 10001) x;
    when 'payments' then
      select jsonb_agg(to_jsonb(x) order by x.sent desc, x.worker_code) into v_rows from (
        select p.code as worker_code, p.full_name as worker_name, dp.amount, dp.method, dp.status, dp.created_at as sent,
               dp.decided_at as decided, sp.full_name as decided_by
          from public.dues_payments dp
          join public.profiles p on p.id = dp.worker_id
          left join public.profiles sp on sp.id = dp.decided_by
         where dp.created_at >= w.w_from and dp.created_at < w.w_to
         order by dp.created_at desc, p.code
         limit 10001) x;
    when 'audit' then
      select jsonb_agg(to_jsonb(x) order by x.time desc, x.id desc) into v_rows from (
        select a.id, a.created_at as time, coalesce(p.code, p.full_name, case when a.actor_id is null then 'System' else 'Former account' end) as who,
               p.role::text as role, a.action, a.table_name, a.record_id
          from public.audit_log a
          left join public.profiles p on p.id = a.actor_id
         where a.created_at >= w.w_from and a.created_at < w.w_to
         order by a.created_at desc, a.id desc
         limit 10001) x;
  end case;

  v_rows := coalesce(v_rows, '[]'::jsonb);
  v_n := jsonb_array_length(v_rows);
  v_cut := v_n > 10000;
  if v_cut then
    v_rows := v_rows - 10000;   -- drop the 10,001st row (it only proved there were more)
    v_n := 10000;
  end if;

  insert into public.audit_log (actor_id, action, table_name, record_id, new_data)
  values (v_uid, 'analytics_exported', null, p_kind,
          jsonb_build_object('kind', p_kind, 'range', coalesce(p_range, '30d'), 'rows', v_n, 'truncated', v_cut));

  return jsonb_build_object('kind', p_kind, 'range', coalesce(p_range, '30d'), 'day_from', w.day_from, 'day_to', w.day_to,
                            'columns', case p_kind
                              when 'jobs' then '["code","status","outcome","category","phase","posted","booked","started","completed","closed","accepted_value","worker_code","worker_name","resident_code"]'::jsonb
                              when 'workers' then '["code","name","verification","account","categories","phases","registered","first_approved","completed_jobs","rating","reviews"]'::jsonb
                              when 'residents' then '["code","name","verification","account","registered","first_approved","jobs_posted"]'::jsonb
                              when 'dues' then '["worker_code","worker_name","job_code","amount","accrued","due","waived"]'::jsonb
                              when 'payments' then '["worker_code","worker_name","amount","method","status","sent","decided","decided_by"]'::jsonb
                              when 'audit' then '["id","time","who","role","action","table_name","record_id"]'::jsonb
                            end,
                            'rows', v_rows, 'count', v_n, 'truncated', v_cut);
end;
$$;

revoke all on function public.admin_analytics_export(text, text) from public, anon;
grant execute on function public.admin_analytics_export(text, text) to authenticated;
