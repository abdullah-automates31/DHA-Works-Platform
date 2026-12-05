-- 0097: an admin sign-in lasts until the admin signs out. NO EXPIRY, NO AGE LIMIT. (OWNER RULE, hard-coded 5 Dec 2026.)
--
-- Migration 0095 (5 Dec) ended a verified admin session 12 hours after the emailed code. The owner did not want that:
-- "make it hard code that admin portal sign in will last forever until they sign out". This migration removes the limit
-- and puts is_admin() and private.admin_fresh() back to exactly what they were in 0051 / 0060: the account must be an
-- active admin and the session must have been verified by the emailed code once. Nothing about the age of that
-- verification is ever checked.
--
-- DO NOT ADD AN EXPIRY, A MAX AGE OR AN IDLE TIMEOUT to these functions or to the portal. This rule is guarded in three
-- places so a future change cannot slip in unnoticed:
--   * pgTAP admin_step_up and admin_second_factor assert that a verification 13 hours and 400 days old still counts;
--   * scripts/admin-session-rule.test.mjs fails if the newest definition of is_admin() or admin_fresh() mentions
--     verified_at, fresh_at or now(), or if the portal's idle limit is not infinite;
--   * CLAUDE.md "Hard rules" and the saved memory say the same.
-- How a session still ends: the admin signs out (the verification row is deleted with the session), staff remove or
-- suspend the account, or "Sign out other admins" is used. A stolen session is limited by those, by the emailed code
-- needed at sign-in, and by keeping the admin's mailbox and devices safe (2-Step Verification, no untrusted downloads).

create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select private.is_admin_account()
     and exists (
       select 1 from public.admin_verified_sessions v
       where v.session_id = nullif((select auth.jwt()) ->> 'session_id', '')::uuid
         and v.user_id = (select auth.uid())
     );
$$;

create or replace function private.admin_fresh(p_minutes integer default 15)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.admin_verified_sessions v
    where v.session_id = nullif((select auth.jwt()) ->> 'session_id', '')::uuid
      and v.user_id = (select auth.uid())
  );
$$;
revoke all on function private.admin_fresh(integer) from public, anon, authenticated;

drop function if exists private.admin_session_max_age();
