-- Migration 0134 (review of 22 Dec 2026): two admins at the same moment.
-- 1. admin_remove_staff: two admins could remove each other, because each removal locked only the other person's row. If they were the
--    only two, nobody could sign in any more. Removals now wait for each other, and the second one is refused if its caller was removed.
-- 2. admin_dues_waive: two admins could waive the same due (both were told it worked, two audit rows), or waive a due while its payment
--    was being confirmed. Waiving, deciding and recording a payment now take the lock "dues:<worker>", the one the worker's own payment
--    already takes (0071), so the second one sees what the first one did.
-- Only the locks and the second check are new. Grants are unchanged (create or replace keeps them).

CREATE OR REPLACE FUNCTION public.admin_remove_staff(p_profile uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_profile = v_uid then
    raise exception 'you cannot remove your own account';
  end if;
  if v_reason is null or char_length(v_reason) < 3 or char_length(v_reason) > 500 then
    raise exception 'write a reason (3 to 500 characters)';
  end if;
  -- One removal at a time. After waiting, ask again whether the caller is still an admin: the other removal may have been of them.
  perform pg_advisory_xact_lock(hashtext('admin_staff'));
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  select * into v_p from public.profiles where id = p_profile and role = 'admin' for update;
  if not found then
    raise exception 'no such admin';
  end if;
  if v_p.account_status <> 'active' then
    raise exception 'this admin is already removed';
  end if;
  if (select count(*) from public.profiles where role = 'admin' and account_status = 'active' and id <> p_profile) = 0 then
    raise exception 'the last active admin cannot be removed';
  end if;
  update public.profiles set account_status = 'suspended', suspended_at = now(), suspension_reason = v_reason where id = p_profile;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, 'staff_removed', 'profiles', p_profile::text, jsonb_build_object('account_status', 'active'),
          jsonb_build_object('account_status', 'suspended'), v_reason);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_dues_waive(p_due uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_d public.worker_dues;
  v_remaining integer;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if v_reason is null or char_length(v_reason) < 3 or char_length(v_reason) > 300 then
    raise exception 'give a reason (3 to 300 characters)';
  end if;
  -- One change to this worker's dues at a time, then read the due as it is now.
  perform pg_advisory_xact_lock(hashtextextended('dues:' || (select d.worker_id from public.worker_dues d where d.id = p_due)::text, 0));
  select * into v_d from public.worker_dues where id = p_due for update;
  if not found then
    raise exception 'this due does not exist';
  end if;
  if v_d.waived_at is not null then
    raise exception 'this due was already waived';
  end if;
  select r.remaining into v_remaining from private.dues_rows(v_d.worker_id) r where r.due_id = p_due;
  if coalesce(v_remaining, 0) = 0 then
    raise exception 'this due is already paid';
  end if;
  update public.worker_dues set waived_at = now(), waived_by = v_uid, waive_reason = v_reason
   where id = p_due and waived_at is null;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, 'dues_waived', 'worker_dues', p_due::text,
          jsonb_build_object('worker_id', v_d.worker_id, 'amount', v_d.amount, 'remaining', v_remaining),
          jsonb_build_object('waived', true), v_reason);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_dues_payment_decide(p_payment uuid, p_confirm boolean, p_amount integer DEFAULT NULL::integer, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_old public.dues_payments;
  v_row public.dues_payments;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_confirm is null then
    raise exception 'choose confirm or reject';
  end if;
  if not p_confirm and (v_reason is null or char_length(v_reason) < 3 or char_length(v_reason) > 300) then
    raise exception 'give the worker a reason (3 to 300 characters)';
  end if;
  if p_confirm and v_reason is not null and char_length(v_reason) > 300 then
    raise exception 'the note is too long';
  end if;
  if p_confirm and p_amount is not null and (p_amount < 1 or p_amount > 10000000) then
    raise exception 'enter the amount that arrived';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('dues:' || (select dp.worker_id from public.dues_payments dp where dp.id = p_payment)::text, 0));
  select * into v_old from public.dues_payments where id = p_payment;
  update public.dues_payments
     set status = case when p_confirm then 'confirmed' else 'rejected' end,
         amount = case when p_confirm then coalesce(p_amount, amount) else amount end,
         decided_by = v_uid, decided_at = now(), decision_reason = v_reason
   where id = p_payment and status = 'pending'
  returning * into v_row;
  if not found then
    raise exception 'this payment was already decided, or does not exist';
  end if;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, case when p_confirm then 'dues_payment_confirmed' else 'dues_payment_rejected' end, 'dues_payments', p_payment::text,
          jsonb_build_object('amount', v_old.amount, 'status', 'pending'),
          jsonb_build_object('amount', v_row.amount, 'status', v_row.status), v_reason);
  perform private.notify(v_row.worker_id, 'dues_payment_decided', null,
    jsonb_build_object('status', v_row.status, 'amount', v_row.amount, 'reason', v_reason));
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_dues_record_payment(p_worker uuid, p_amount integer, p_method text, p_reference text DEFAULT NULL::text, p_note text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_ref text := nullif(btrim(coalesce(p_reference, '')), '');
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_id uuid;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.profiles p where p.id = p_worker and p.role = 'worker') then
    raise exception 'worker not found';
  end if;
  if p_method is null or p_method not in ('jazzcash', 'easypaisa', 'bank', 'sadapay', 'nayapay', 'other', 'office_cash') then
    raise exception 'choose how the payment was made';
  end if;
  if p_amount is null or p_amount < 1 or p_amount > 10000000 then
    raise exception 'enter the amount received';
  end if;
  if p_method <> 'office_cash' and (v_ref is null or char_length(v_ref) < 3 or char_length(v_ref) > 60) then
    raise exception 'enter the transaction ID (3 to 60 characters)';
  end if;
  if v_ref is not null and char_length(v_ref) > 60 then
    raise exception 'the reference is too long';
  end if;
  if v_note is not null and char_length(v_note) > 300 then
    raise exception 'the note is too long';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('dues:' || p_worker::text, 0));
  begin
    insert into public.dues_payments (worker_id, amount, method, reference, note, status, created_by, decided_by, decided_at)
    values (p_worker, p_amount, p_method, v_ref, v_note, 'confirmed', v_uid, v_uid, now())
    returning id into v_id;
  exception when unique_violation then
    raise exception 'this transaction ID was already used';
  end;
  insert into public.audit_log (actor_id, action, table_name, record_id, new_data, reason)
  values (v_uid, 'dues_payment_recorded', 'dues_payments', v_id::text,
          jsonb_build_object('worker_id', p_worker, 'amount', p_amount, 'method', p_method, 'reference', v_ref), v_note);
  perform private.notify(p_worker, 'dues_payment_decided', null,
    jsonb_build_object('status', 'confirmed', 'amount', p_amount, 'reason', null));
  return v_id;
end;
$function$;
