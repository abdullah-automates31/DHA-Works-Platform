-- Migration 0117: stronger warnings for DHA dues that stay unpaid (owner, 13 Dec 2026).
--
-- Policy (owner chose "reminders and warnings only"; NO automatic suspension, the 22 Nov decision stands):
--   day 1 overdue   the daily reminder (unchanged: 10:00 Karachi, once a day) now also says how many days overdue
--   day 3 overdue   ONE stronger warning to the worker (a 'dues_warning' notice with a ready-made message) and ONE audit row
--                   'dues_overdue_3_days' so staff see it in Settings > Audit log
--   day 5 overdue   ONE audit row 'dues_overdue_5_days': the point at which staff may decide to suspend by hand
--   no extra money at any age: nothing here touches an amount (no late fee, no interest)
--   a suspended worker gets nothing (same rule as the daily reminder); nobody is suspended or has a job touched
-- "Days overdue" counts from the OLDEST unpaid due that is past its due date (private.dues_workers.overdue_since), database time.
-- Each step happens once per overdue spell: the spell is identified by that oldest overdue date.
--
-- The function keeps its name, signature and return value (the number of daily reminders sent), so the 10:00 cron job and
-- the existing pgTAP file keep working. No new notice type, so notification switches and send-push are unchanged:
-- the warning text lives in the notice payload ('message'), which send-push already shows for 'dues_warning'.

create or replace function private.dues_reminders()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  v_n integer := 0;
  v_today timestamptz := date_trunc('day', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi';
  v_days integer;
  v_since text;
begin
  -- 1. the daily reminder (as before), now with the number of days overdue in the payload
  for r in
    select w.worker_id, w.owed, w.overdue, w.next_due_at, w.overdue_since
      from private.dues_workers(null) w
      join public.profiles p on p.id = w.worker_id and p.role = 'worker' and p.account_status = 'active'
     where w.owed > 0
       and (w.overdue > 0 or w.next_due_at < now() + interval '24 hours')
       and not exists (select 1 from public.notifications n
                        where n.user_id = w.worker_id and n.type = 'dues_reminder' and n.created_at >= v_today)
  loop
    perform private.notify(r.worker_id, 'dues_reminder', null,
      jsonb_build_object('owed', r.owed, 'overdue', r.overdue, 'due_at', r.next_due_at,
                         'days_overdue', case when r.overdue_since is null then 0
                                              else floor(extract(epoch from (now() - r.overdue_since)) / 86400)::integer end));
    v_n := v_n + 1;
  end loop;

  -- 2. escalation, once per overdue spell
  for r in
    select w.worker_id, w.owed, w.overdue, w.overdue_since, p.account_status
      from private.dues_workers(null) w
      join public.profiles p on p.id = w.worker_id and p.role = 'worker'
     where w.overdue > 0 and w.overdue_since is not null and w.overdue_since <= now() - interval '3 days'
  loop
    v_days := floor(extract(epoch from (now() - r.overdue_since)) / 86400)::integer;
    v_since := to_jsonb(r.overdue_since) #>> '{}';

    -- day 3: one stronger warning to an active worker, one audit row for staff
    if not exists (select 1 from public.audit_log a
                    where a.action = 'dues_overdue_3_days' and a.record_id = r.worker_id::text and a.new_data ->> 'overdue_since' = v_since) then
      if r.account_status = 'active' then
        perform private.notify(r.worker_id, 'dues_warning', null,
          jsonb_build_object('message',
            format('You are %s days overdue on DHA dues (Rs %s). Please pay in My Dues now. If it stays unpaid, DHA may suspend your account.', v_days, r.overdue),
            'owed', r.owed, 'overdue', r.overdue, 'auto', true, 'overdue_since', v_since));
      end if;
      insert into public.audit_log (actor_id, action, table_name, record_id, new_data)
      values (null, 'dues_overdue_3_days', 'profiles', r.worker_id::text,
              jsonb_build_object('owed', r.owed, 'overdue', r.overdue, 'days_overdue', v_days, 'overdue_since', v_since,
                                 'account_status', r.account_status, 'note', 'warning sent to the worker; staff may follow up'));
    end if;

    -- day 5: one audit row, the point where staff may decide to suspend by hand (nothing is suspended automatically)
    if v_days >= 5 and not exists (select 1 from public.audit_log a
                    where a.action = 'dues_overdue_5_days' and a.record_id = r.worker_id::text and a.new_data ->> 'overdue_since' = v_since) then
      insert into public.audit_log (actor_id, action, table_name, record_id, new_data)
      values (null, 'dues_overdue_5_days', 'profiles', r.worker_id::text,
              jsonb_build_object('owed', r.owed, 'overdue', r.overdue, 'days_overdue', v_days, 'overdue_since', v_since,
                                 'account_status', r.account_status, 'note', 'five days overdue: staff decide whether to suspend; nothing happens automatically'));
    end if;
  end loop;

  return v_n;
end;
$$;
revoke all on function private.dues_reminders() from public, anon, authenticated;
