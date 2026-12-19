-- Migration 0128: the dashboard can show failed sign-in codes (owner decision D, 19 Dec 2026; docs/ADMIN-SIGNIN-ABUSE-PROPOSAL.md).
--
-- Why: whoever holds an admin's PASSWORD can request emailed codes and burn the real admin's wrong-code allowance (10 wrong tries an hour
-- per account lock every session of that account; 5 codes an hour per account). That cannot let anybody in, but it can lock the real
-- admin out for up to an hour, and until now nothing showed it to the other staff. The facts already exist as audit rows
-- (admin_code_issued, admin_code_wrong, admin_code_locked, written by admin_issue_challenge and admin_verify_code); this function only reads them.
--
-- public.admin_signin_code_watch() returns counts for the last hour and the last 24 hours, how many staff accounts were hit and the last ten
-- wrong or locked events (when, what, and the staff member's name). Never a code, a guess, an email address, a phone number, an IP or a session id.
-- Read-only, code-verified staff only (is_admin()); no table or limit is changed, nothing is deleted.
-- It uses the existing index audit_log_action_created_idx (action, created_at desc).

create or replace function public.admin_signin_code_watch()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_hour timestamptz := now() - interval '1 hour';
  v_day timestamptz := now() - interval '24 hours';
  v_out jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;

  select jsonb_build_object(
           'wrong_1h',        count(*) filter (where a.action = 'admin_code_wrong'  and a.created_at > v_hour),
           'locked_1h',       count(*) filter (where a.action = 'admin_code_locked' and a.created_at > v_hour),
           'issued_1h',       count(*) filter (where a.action = 'admin_code_issued' and a.created_at > v_hour),
           'wrong_24h',       count(*) filter (where a.action = 'admin_code_wrong'),
           'locked_24h',      count(*) filter (where a.action = 'admin_code_locked'),
           'issued_24h',      count(*) filter (where a.action = 'admin_code_issued'),
           'accounts_hit_24h', count(distinct a.actor_id) filter (where a.action in ('admin_code_wrong', 'admin_code_locked')))
    into v_out
    from public.audit_log a
   where a.action in ('admin_code_wrong', 'admin_code_locked', 'admin_code_issued')
     and a.created_at > v_day;

  return v_out || jsonb_build_object('recent', coalesce((
    select jsonb_agg(jsonb_build_object('at', r.created_at, 'kind', r.action, 'who', coalesce(p.full_name, 'Unknown staff member'))
                     order by r.created_at desc, r.id desc)
      from (select e.id, e.actor_id, e.action, e.created_at
              from public.audit_log e
             where e.action in ('admin_code_wrong', 'admin_code_locked') and e.created_at > v_day
             order by e.created_at desc, e.id desc
             limit 10) r
      left join public.profiles p on p.id = r.actor_id), '[]'::jsonb));
end;
$$;

revoke all on function public.admin_signin_code_watch() from public, anon;
grant execute on function public.admin_signin_code_watch() to authenticated;
