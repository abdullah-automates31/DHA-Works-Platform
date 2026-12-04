-- 0095: a verified admin session ends 12 hours after the emailed code (owner request, 5 Dec 2026).
--
-- Why: a session cookie or token is already past the password and the emailed code. If an infostealer or a copied
-- browser profile takes it, the thief acts as the admin for as long as the session lives. Since 0051 (14 Nov) a
-- verified session never ran out, and the portal's own idle logout is off, so a stolen session lasted until the
-- admin signed out. A cookie-based limit would not help (the thief holds that cookie too), so the limit is enforced
-- here, in the database, for the portal and for any direct call to Supabase with a stolen token.
--
-- What changes: public.is_admin() and private.admin_fresh() (the only two tests of "this is a verified admin session")
-- also require verified_at to be less than 12 hours old. After that every admin function refuses, the portal's
-- admin_session_status() answers 'needs_code', and the admin is sent to the code page. They press "Send a new code",
-- type the emailed code, and admin_verify_code renews verified_at on the same session (already how it works).
-- The thief cannot do this: the code goes to the admin's mailbox.
--
-- Not changed: the account must still be an active admin; password-only sessions and other roles are refused as
-- before; the code check is still asked only at sign-in and after these 12 hours (0060 stays).
-- To change the limit later, change private.admin_session_max_age() only.

create or replace function private.admin_session_max_age()
returns interval
language sql immutable set search_path = ''
as $$ select interval '12 hours' $$;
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
