-- Migration 0129: one-time sign-in tickets for admin password sign-ins (owner decision A, 19 Dec 2026; plan: docs/ADMIN-SIGNIN-TICKET-PLAN.md).
--
-- Why: the Cloudflare Turnstile check lives in the portal. Someone who holds an admin's password can call Supabase's own sign-in address and
-- skip it, then ask for emailed codes and burn the real admin's wrong-code allowance (a lock-out of up to one hour, never a way in).
-- Supabase's CAPTCHA switch is project-wide (it would also block the worker and customer apps), so it stays off. Instead:
--   1. a small public Edge Function (admin-signin-ticket) checks Turnstile with Cloudflare ITSELF and then calls admin_signin_ticket_issue,
--      which writes a one-time ticket valid for 60 seconds, keyed by a hash of the e-mail address;
--   2. public.custom_access_token_hook (Supabase "Custom Access Token" hook) refuses a PASSWORD sign-in of an ADMIN account unless a live
--      ticket for that address exists, and uses the ticket up.
-- Every other sign-in is untouched: workers and customers (phone code), token refresh, recovery, magic link, and any account that is not an admin.
--
-- THIS MIGRATION SWITCHES NOTHING ON. The hook function does nothing until the hook is enabled in the Supabase dashboard (Auth, Hooks,
-- Custom Access Token, "public.custom_access_token_hook"); until then it is never called. Rollback = switch the hook off (instant);
-- the portal only asks for tickets when its server setting ADMIN_SIGNIN_TICKETS is on. Order and drills: docs/ADMIN-SIGNIN-TICKET-PLAN.md.
--
-- Failure policy (stated, tested): an unexpected internal error inside the hook lets the sign-in through, because breaking worker or
-- customer sign-in is worse and an admin password sign-in alone still opens nothing (the emailed code is still required). A confirmed admin
-- password sign-in WITHOUT a live ticket is refused with a 403.
--
-- What is stored: only the SHA-256 of the lower-cased e-mail address, the times, and whether it was used. Never the address, a password, an IP.
-- Rows older than one day are deleted whenever a new ticket is issued.

create table public.admin_signin_tickets (
  id uuid primary key default gen_random_uuid(),
  email_hash text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  used_at timestamptz
);
create index admin_signin_tickets_email_idx on public.admin_signin_tickets (email_hash, created_at desc);
alter table public.admin_signin_tickets enable row level security;
revoke all on table public.admin_signin_tickets from public, anon, authenticated;

-- Issue: called only by the Edge Function (service role) AFTER Cloudflare said the visitor passed the check.
-- 'ok' | 'limit' (20 tickets an hour for one address) | 'bad'. The same answer for any address: it never says whether the address is an admin.
create or replace function public.admin_signin_ticket_issue(p_email text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_hash text;
begin
  if v_email = '' or char_length(v_email) > 254 then
    return 'bad';
  end if;
  v_hash := encode(extensions.digest(convert_to(v_email, 'utf8'), 'sha256'), 'hex');
  delete from public.admin_signin_tickets where created_at < now() - interval '1 day';
  if (select count(*) from public.admin_signin_tickets where email_hash = v_hash and created_at > now() - interval '1 hour') >= 20 then
    return 'limit';
  end if;
  insert into public.admin_signin_tickets (email_hash, expires_at) values (v_hash, now() + interval '60 seconds');
  return 'ok';
end;
$$;
revoke all on function public.admin_signin_ticket_issue(text) from public, anon, authenticated;
grant execute on function public.admin_signin_ticket_issue(text) to service_role;

-- The Custom Access Token hook (Supabase passes the event; whatever is returned becomes the token claims, or an error stops the sign-in).
-- Only a password sign-in of an account whose profile role is 'admin' is checked. Everything else returns the event unchanged.
create or replace function public.custom_access_token_hook(event jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid;
  v_email text;
  v_hash text;
  v_ticket uuid;
begin
  if coalesce(event ->> 'authentication_method', '') <> 'password' then
    return event;
  end if;
  begin
    v_uid := nullif(event ->> 'user_id', '')::uuid;
  exception when others then
    return event;
  end;
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid and p.role = 'admin') then
    return event;
  end if;

  select lower(btrim(u.email)) into v_email from auth.users u where u.id = v_uid;
  if v_email is null or v_email = '' then
    return event;
  end if;
  v_hash := encode(extensions.digest(convert_to(v_email, 'utf8'), 'sha256'), 'hex');

  select t.id into v_ticket
    from public.admin_signin_tickets t
   where t.email_hash = v_hash and t.used_at is null and t.expires_at > now()
   order by t.created_at
   limit 1
   for update skip locked;

  if v_ticket is null then
    insert into public.audit_log (actor_id, action, table_name, record_id)
    values (v_uid, 'admin_signin_refused_no_ticket', 'profiles', v_uid::text);
    return jsonb_build_object('error', jsonb_build_object('http_code', 403, 'message', 'Sign in through the admin portal, with the security check.'));
  end if;

  update public.admin_signin_tickets set used_at = now() where id = v_ticket;
  return event;
exception when others then
  return event; -- see "Failure policy" above
end;
$$;
revoke all on function public.custom_access_token_hook(jsonb) from public, anon, authenticated;
grant execute on function public.custom_access_token_hook(jsonb) to supabase_auth_admin;
