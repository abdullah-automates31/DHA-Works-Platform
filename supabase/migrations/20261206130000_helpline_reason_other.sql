-- Migration 0109 (owner, 6 Dec 2026): the helpline "Log a call" form gets an "Other" reason next to Question, Unsafe,
-- Cash and price and Complaint, for calls that fit none of them. Only the allowed list changes: the table check and the
-- same list inside admin_log_call. Everything else in the function is copied unchanged from migration 0041; the grants
-- stay because the signature is the same.

alter table public.helpline_calls drop constraint helpline_calls_reason_check;
alter table public.helpline_calls add constraint helpline_calls_reason_check
  check (reason in ('question', 'unsafe', 'cash_price', 'complaint', 'other'));

create or replace function public.admin_log_call(
  p_name text, p_phone text, p_role text, p_reason text, p_outcome text, p_notes text, p_report_code text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_name text := btrim(coalesce(p_name, ''));
  v_phone text := btrim(coalesce(p_phone, ''));
  v_notes text := nullif(btrim(coalesce(p_notes, '')), '');
  v_code text := upper(nullif(btrim(coalesce(p_report_code, '')), ''));
  v_report uuid;
  v_id uuid;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if char_length(v_name) not between 2 and 100 then
    raise exception 'enter the caller''s name';
  end if;
  if v_phone !~ '^[0-9+() -]{5,20}$' then
    raise exception 'enter the caller''s phone number (digits, 5 to 20 characters)';
  end if;
  if p_role is null or p_role not in ('resident', 'worker', 'other') then
    raise exception 'choose who is calling';
  end if;
  if p_reason is null or p_reason not in ('question', 'unsafe', 'cash_price', 'complaint', 'other') then
    raise exception 'choose the reason for the call';
  end if;
  if p_outcome is null or p_outcome not in ('answered', 'advised', 'callback_pending') then
    raise exception 'choose the outcome';
  end if;
  if v_notes is not null and char_length(v_notes) > 1000 then
    raise exception 'the notes are too long (1000 characters at most)';
  end if;
  if v_code is not null then
    select id into v_report from public.reports where code = v_code;
    if v_report is null then
      raise exception 'there is no case with that number';
    end if;
  end if;
  insert into public.helpline_calls (caller_name, caller_phone, caller_role, reason, outcome, notes, report_id, logged_by)
  values (v_name, v_phone, p_role, p_reason, p_outcome, v_notes, v_report, v_uid)
  returning id into v_id;
  insert into public.audit_log (actor_id, action, table_name, record_id)
  values (v_uid, 'helpline_call_logged', 'helpline_calls', v_id::text);
  return v_id;
end;
$$;

