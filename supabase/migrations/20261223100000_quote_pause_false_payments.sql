-- 0143 (23 Dec 2026): two missing parts of the quote pause (0142). The switch overdue_dues_pause_quotes stays as it is (OFF).
--
-- 1. False payments. A waiting payment lifts the pause at once, so that a slow check by staff does not punish an honest worker. Sent
--    again and again, false payments would keep a worker unpaused for ever. Now: when staff have rejected two payments since the oldest
--    overdue due had to be paid, a waiting payment no longer lifts the pause. A confirmed payment or a waiver still does, at once.
-- 2. my_quote_pause(): the worker app asks before showing the price form, and shows the reason in My Dues.

create or replace function private.quotes_paused_for_dues(p_worker uuid)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_grace integer;
  v_min integer;
  v_overdue bigint;
  v_since timestamptz;
  v_pending bigint;
begin
  -- only the JSON value true switches it on
  if not coalesce((select s.value = 'true'::jsonb from public.app_settings s where s.key = 'overdue_dues_pause_quotes'), false) then
    return false;
  end if;
  v_grace := greatest(private.setting_int('overdue_dues_pause_grace_days', 2), 0);
  v_min := greatest(private.setting_int('overdue_dues_pause_min_amount', 0), 0);
  select coalesce(sum(r.remaining), 0), min(r.due_at) filter (where r.remaining > 0) into v_overdue, v_since
    from private.dues_rows(p_worker) r where r.due_at + make_interval(days => v_grace) < now();
  if v_overdue <= v_min then
    return false;
  end if;
  if (select count(*) from public.dues_payments dp where dp.worker_id = p_worker and dp.status = 'rejected' and dp.decided_at >= v_since) >= 2 then
    return true;
  end if;
  select coalesce(sum(dp.amount), 0) into v_pending from public.dues_payments dp where dp.worker_id = p_worker and dp.status = 'pending';
  return v_overdue - v_pending > v_min;
end;
$$;

create function public.my_quote_pause()
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid and p.role = 'worker') then
    raise exception 'not available' using errcode = '42501';
  end if;
  return private.quotes_paused_for_dues(v_uid);
end;
$$;
revoke all on function public.my_quote_pause() from public, anon;
grant execute on function public.my_quote_pause() to authenticated;
