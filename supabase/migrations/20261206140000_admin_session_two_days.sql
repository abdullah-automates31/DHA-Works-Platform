-- Migration 0110 (owner, 6 Dec 2026): an admin sign-in lasts 2 days, then the admin signs in again with the emailed code.
-- This replaces the earlier owner rule "until sign-out" (0051, 0097), which the owner changed in chat on 6 Dec 2026 and chose
-- the fixed form: 2 days (48 hours) after the emailed code, whatever the activity. It is not an idle timeout.
--
-- How: public.is_admin() and private.admin_fresh() (the only two tests of "this is a verified admin session") also require
-- admin_verified_sessions.verified_at to be less than private.admin_session_max_age() old. The limit is enforced here, in
-- the database, so it holds for the portal and for any direct call to Supabase with a stolen token (a cookie-based limit
-- would not help, the thief holds that cookie too). After 2 days every admin function refuses, admin_session_status() answers
-- 'needs_code', and the portal sends the admin to the code page; "Send a new code" and the emailed code renew verified_at on the
-- same session (admin_verify_code already does that). A thief cannot: the code goes to the admin's mailbox.
--
-- Effect on the day it is applied: every verification older than 2 days stops counting at once, so every admin (and the owner)
-- is asked for a new emailed code on the next page load.
-- Not changed: the account must still be an active admin; password-only sessions and other roles are refused as before; the
-- code is asked at sign-in and after these 2 days (0060 stays); the portal's idle logout stays OFF (IDLE_LIMIT_MS = Infinity).
-- To change the limit later, change private.admin_session_max_age() only (and the guard test and the docs with it).

create or replace function private.admin_session_max_age()
returns interval
language sql immutable set search_path = ''
as $$ select interval '2 days' $$;
revoke all on function private.admin_session_max_age() from public, anon, authenticated;

create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select private.is_admin_account()
     and exists (
       select 1 from public.admin_verified_sessions v
       where v.session_id = nullif((select auth.jwt()) ->> 'session_id', '')::uuid
         and v.user_id = (select auth.uid())
         and v.verified_at > now() - private.admin_session_max_age()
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
      and v.verified_at > now() - private.admin_session_max_age()
  );
$$;
revoke all on function private.admin_fresh(integer) from public, anon, authenticated;
