-- Migration 0133 (review of 22 Dec 2026, items 11 and 12).
-- 1. admin_report_decide: suspending a worker from a report left the reported job without any flag. Suspending skips a job that is
--    already flagged (report_*), and closing the case then removed that flag. Now a live job of a suspended worker keeps the flag
--    "worker_suspended", which reactivating the worker clears as usual (0104). Everything else is unchanged.
-- 2. my_dues: the helpline on My Dues follows the WORKER app switch (helpline_worker_enabled, 0082), not the customer app switch.
-- Grants are unchanged (create or replace keeps them).

create or replace function public.admin_report_decide(p_report uuid, p_choice text, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_r public.reports;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_action public.report_action;
  v_held boolean;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_choice is null or p_choice not in ('keep_open', 'warning', 'suspend', 'close') then
    raise exception 'choose what to do with this case';
  end if;
  select * into v_r from public.reports where id = p_report for update;
  if not found then
    raise exception 'no such case';
  end if;
  if v_r.status = 'resolved' then
    raise exception 'this case is already resolved';
  end if;
  if v_reason is not null and char_length(v_reason) > 500 then
    raise exception 'the reason is too long (500 characters at most)';
  end if;

  if p_choice = 'keep_open' then
    update public.reports set status = 'in_review', assigned_to = coalesce(assigned_to, v_uid) where id = p_report;
    insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
    values (v_uid, 'report_in_review', 'reports', p_report::text, jsonb_build_object('status', v_r.status),
            jsonb_build_object('status', 'in_review'), v_reason);
    return;
  end if;

  if v_reason is null or char_length(v_reason) < 3 then
    raise exception 'write a reason for this decision (3 to 500 characters)';
  end if;
  v_action := (case p_choice when 'warning' then 'warning' when 'suspend' then 'suspend' else 'no_action' end)::public.report_action;

  if p_choice = 'suspend' and (select account_status from public.profiles where id = v_r.against_id) = 'active' then
    perform public.admin_set_account_status(v_r.against_id, true, v_reason);
  end if;

  update public.reports
     set status = 'resolved', action = v_action, action_reason = v_reason, resolved_at = now(),
         assigned_to = coalesce(assigned_to, v_uid)
   where id = p_report;

  if p_choice = 'warning' then
    perform private.notify(v_r.against_id, 'report_warning', v_r.job_id, jsonb_build_object('message', v_reason));
  end if;

  -- The job was flagged for staff when an unsafe or price report came in; unflag it when no such report is left open.
  -- A live job whose worker is suspended stays flagged, as "worker_suspended": suspending skips a job that already has a flag.
  v_held := exists (select 1 from public.jobs j
                      join public.quotes q on q.job_id = j.id and q.status = 'accepted'
                      join public.profiles p on p.id = q.worker_id and p.account_status = 'suspended'
                     where j.id = v_r.job_id and j.status in ('scheduled', 'in_progress'));
  update public.jobs set under_review_reason = case when v_held then 'worker_suspended' end
   where id = v_r.job_id and under_review_reason like 'report\_%'
     and not exists (select 1 from public.reports o
                      where o.job_id = v_r.job_id and o.id <> p_report and o.status <> 'resolved' and o.kind in ('unsafe', 'cash_price'));
  if found and v_held then
    perform private.record(v_r.job_id, 'under_review', v_uid, jsonb_build_object('reason', 'worker_suspended'));
  end if;

  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, 'report_resolved', 'reports', p_report::text, jsonb_build_object('status', v_r.status),
          jsonb_build_object('status', 'resolved', 'action', v_action), v_reason);
end;
$$;

create or replace function public.my_dues(p_limit integer default 50)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 50);
  v_p public.profiles;
begin
  select * into v_p from public.profiles p where p.id = v_uid and p.role = 'worker';
  if not found then
    raise exception 'not available' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'account', jsonb_build_object('status', v_p.account_status, 'reason', v_p.suspension_reason, 'until', v_p.suspended_until),
    'summary', private.dues_summary(v_uid),
    'pay_to', coalesce((select s.value #>> '{}' from public.app_settings s where s.key = 'dues_pay_to'), ''),
    'pay_accounts', coalesce((select jsonb_agg(jsonb_build_object('method', x.method, 'label', x.label, 'title', x.account_title, 'number', x.account_number) order by x.position)
                                from public.dues_pay_accounts x), '[]'::jsonb),
    'helpline', case when coalesce((select (s.value #>> '{}')::boolean from public.app_settings s where s.key = 'helpline_worker_enabled'), false)
                     then nullif(coalesce((select s.value #>> '{}' from public.app_settings s where s.key = 'helpline_number'), ''), '') end,
    'dues', private.due_items(v_uid, null, v_limit),
    'payments', private.payment_items(v_uid, null, 30));
end;
$$;
