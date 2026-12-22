-- Migration 0142: "no new quotes while DHA dues are overdue". SHIPS OFF: with the switch off nothing changes for anyone.
--
-- Source: docs/LATE-CHARGES-PROPOSAL.md section 0a (owner, 13 Dec 2026: try this first, NO late fee; the mentor still has to answer Q1 to Q6).
-- Nothing here adds money to a due, suspends anyone or touches a job.
--
-- Settings (app_settings; hidden from customers like the other fee settings of 0072):
--   overdue_dues_pause_quotes      false  the switch
--   overdue_dues_pause_grace_days  2      days (24 hours each) after a due's due date before it counts (Q3)
--   overdue_dues_pause_min_amount  0      Rs; an overdue amount up to this pauses nobody (Q6)
-- Staff change them with admin_dues_quote_pause_save() (audited; no screen yet).
--
-- Who is paused: dues past due date + grace, minus payments still waiting for staff, is more than the minimum. Worked out on read, nothing stored, so
-- a confirmed payment, a waiver, or a waiting payment that covers it (Q4) lifts the pause at once, and a rejected payment brings it back.
--
-- What is refused: a NEW quote (accept_job, submit_quote, any later path: the check sits on the insert into quotes, like the DHA fee of 0071).
-- Not refused: quotes already sent (changing one too), scheduled and running jobs, cash, cancelling, reports, support, paying dues.
--
-- Keep it off until workers have an app build that knows this refusal (an older build shows "Could not accept the job. Please try again.").

insert into public.app_settings (key, value, description) values
  ('overdue_dues_pause_quotes', 'false'::jsonb, 'Workers with overdue DHA dues cannot send new quotes. OFF by default; waiting for the mentor (docs/LATE-CHARGES-PROPOSAL.md).'),
  ('overdue_dues_pause_grace_days', '2'::jsonb, 'Days after the due date before an unpaid due pauses new quotes.'),
  ('overdue_dues_pause_min_amount', '0'::jsonb, 'An overdue amount (Rs) up to this does not pause new quotes.')
on conflict (key) do nothing;

drop policy app_settings_read on public.app_settings;
create policy app_settings_read on public.app_settings for select to authenticated
  using (
    key not in ('dha_fee_percent', 'dha_fee_min', 'dues_due_days', 'dues_pay_to',
                'overdue_dues_pause_quotes', 'overdue_dues_pause_grace_days', 'overdue_dues_pause_min_amount')
    or public.is_admin()
    or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'worker')
  );

create or replace function public.get_setting(p_key text)
returns jsonb
language sql stable security definer set search_path to 'public'
as $$
  select s.value
    from public.app_settings s
   where s.key = p_key
     and (s.key not in ('dha_fee_percent', 'dha_fee_min', 'dues_due_days', 'dues_pay_to',
                        'overdue_dues_pause_quotes', 'overdue_dues_pause_grace_days', 'overdue_dues_pause_min_amount')
          or public.is_admin()
          or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'worker'));
$$;

create function private.quotes_paused_for_dues(p_worker uuid)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_grace integer;
  v_min integer;
begin
  -- only the JSON value true switches it on
  if not coalesce((select s.value = 'true'::jsonb from public.app_settings s where s.key = 'overdue_dues_pause_quotes'), false) then
    return false;
  end if;
  v_grace := greatest(private.setting_int('overdue_dues_pause_grace_days', 2), 0);
  v_min := greatest(private.setting_int('overdue_dues_pause_min_amount', 0), 0);
  return coalesce((select sum(r.remaining) from private.dues_rows(p_worker) r where r.due_at + make_interval(days => v_grace) < now()), 0)
       - coalesce((select sum(dp.amount) from public.dues_payments dp where dp.worker_id = p_worker and dp.status = 'pending'), 0) > v_min;
end;
$$;

create function private.refuse_quote_while_dues_overdue()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if private.quotes_paused_for_dues(new.worker_id) then
    raise exception 'new quotes are paused until your overdue DHA dues are paid' using hint = 'overdue_dues_pause';
  end if;
  return new;
end;
$$;
create trigger quotes_dues_pause before insert on public.quotes for each row execute function private.refuse_quote_while_dues_overdue();

create function public.admin_dues_quote_pause_save(p_enabled boolean, p_grace_days integer, p_min_amount integer)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_old jsonb;
  v_new jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_enabled is null then
    raise exception 'say on or off';
  end if;
  if p_grace_days is null or p_grace_days not between 0 and 30 then
    raise exception 'the grace must be between 0 and 30 days';
  end if;
  if p_min_amount is null or p_min_amount not between 0 and 100000 then
    raise exception 'the smallest amount must be between 0 and 100000';
  end if;
  perform pg_advisory_xact_lock(hashtext('app_settings'));
  select jsonb_object_agg(s.key, s.value) into v_old from public.app_settings s
   where s.key in ('overdue_dues_pause_quotes', 'overdue_dues_pause_grace_days', 'overdue_dues_pause_min_amount');
  v_new := jsonb_build_object('overdue_dues_pause_quotes', p_enabled, 'overdue_dues_pause_grace_days', p_grace_days, 'overdue_dues_pause_min_amount', p_min_amount);
  if v_old is not distinct from v_new then
    return;
  end if;
  update public.app_settings s set value = v_new -> s.key, updated_by = v_uid where s.key in (select jsonb_object_keys(v_new));
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data)
  values (v_uid, 'dues_quote_pause_saved', 'app_settings', 'overdue_dues_pause', v_old, v_new);
end;
$$;

revoke all on function private.quotes_paused_for_dues(uuid), private.refuse_quote_while_dues_overdue() from public, anon, authenticated, service_role;
revoke all on function public.admin_dues_quote_pause_save(boolean, integer, integer) from public, anon;
grant execute on function public.admin_dues_quote_pause_save(boolean, integer, integer) to authenticated;
