-- Migration 0130: make the sign-in ticket hook (0129) work on a freshly built project (found by the TEST drill, 19 Dec 2026).
-- Supabase Auth runs the Custom Access Token hook as the database role supabase_auth_admin. That role needs USAGE on schema public
-- and EXECUTE on the hook function. The dashboard's "Create hook" button grants both, but a project rebuilt from migrations (such as the
-- TEST project after a reset) does not get them: every sign-in then fails with "Error running hook". The migration grants them itself so
-- the result does not depend on a dashboard click. On a project that already has the rights (DEV) this changes nothing.
-- It grants nothing to anon, authenticated or public, and it does not switch the hook on.
grant usage on schema public to supabase_auth_admin;
grant execute on function public.custom_access_token_hook(jsonb) to supabase_auth_admin;
