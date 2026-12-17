-- 0126 (18 Dec 2026): app errors are recorded in our own database (crash logging).
--
-- Found in the worker-app audit of 18 Dec: when the app hit an error in production nobody at DHA learned about it unless the
-- worker tapped "Report this problem" on the error screen. The owner's rule is no third-party service (no Sentry and the
-- like), so errors go to a private table here.
--
--   * public.client_errors: one row per error the app caught (the error screen, or an uncaught JavaScript error). No app role
--     can read or write the table directly; only log_client_error writes and only staff read (admin_client_errors).
--   * log_client_error(...): signed-in users only. Every text is cut to a fixed length. It never raises for a full quota, it just
--     skips: at most 30 rows per user per hour, and the same message from the same user only once per 10 minutes, so a crash
--     loop cannot fill the table. Returns true when the row was stored.
--   * admin_client_errors(days, app, limit, offset): staff only (is_admin), newest first, with the person's code and role.
--     Never a phone number, CNIC or name.
--   * Rows older than 90 days are deleted every night (cron dw-client-errors-cleanup).
--
-- Privacy: the app sends the error text and the stack, the screen path (it can contain a job id, never personal data), the app
-- version, platform and build variant. Error texts are written by code, not by people, but are still treated as staff-only.

create table public.client_errors (
  id bigint generated always as identity primary key,
  user_id uuid references public.profiles (id) on delete set null,
  app text not null check (app in ('worker', 'customer')),
  kind text not null check (kind in ('render', 'js', 'fatal')),
  message text not null check (length(message) between 1 and 500),
  stack text check (length(stack) <= 4000),
  route text check (length(route) <= 200),
  app_version text check (length(app_version) <= 40),
  platform text check (length(platform) <= 20),
  variant text check (length(variant) <= 20),
  created_at timestamptz not null default now()
);
create index client_errors_created_idx on public.client_errors (created_at desc);
create index client_errors_user_idx on public.client_errors (user_id, created_at desc);
alter table public.client_errors enable row level security;
revoke all on public.client_errors from public, anon, authenticated;

create function public.log_client_error(
  p_app text, p_kind text, p_message text, p_stack text default null, p_route text default null,
  p_version text default null, p_platform text default null, p_variant text default null
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_message text := left(nullif(btrim(coalesce(p_message, '')), ''), 500);
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_app not in ('worker', 'customer') or p_kind not in ('render', 'js', 'fatal') then
    raise exception 'unknown error kind';
  end if;
  v_message := coalesce(v_message, 'Unknown error');
  -- quotas: skip quietly, the app must never get an error from its own error logging
  if (select count(*) from public.client_errors e where e.user_id = v_uid and e.created_at > now() - interval '1 hour') >= 30 then
    return false;
  end if;
  if exists (select 1 from public.client_errors e
              where e.user_id = v_uid and e.message = v_message and e.created_at > now() - interval '10 minutes') then
    return false;
  end if;
  insert into public.client_errors (user_id, app, kind, message, stack, route, app_version, platform, variant)
  values (v_uid, p_app, p_kind, v_message, left(p_stack, 4000), left(p_route, 200), left(p_version, 40), left(p_platform, 20),
          left(p_variant, 20));
  return true;
end;
$$;
revoke execute on function public.log_client_error(text, text, text, text, text, text, text, text) from public, anon;
grant execute on function public.log_client_error(text, text, text, text, text, text, text, text) to authenticated;

create function public.admin_client_errors(
  p_days integer default 7, p_app text default null, p_limit integer default 25, p_offset integer default 0
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_days integer := least(greatest(coalesce(p_days, 7), 1), 90);
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 100);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_app text := nullif(btrim(coalesce(p_app, '')), '');
  v_total integer;
  v_rows jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  with m as (
    select e.* from public.client_errors e
     where e.created_at > now() - make_interval(days => v_days)
       and (v_app is null or e.app = v_app)
  )
  select (select count(*) from m),
         coalesce((select jsonb_agg(jsonb_build_object(
                     'id', x.id, 'created_at', x.created_at, 'app', x.app, 'kind', x.kind, 'message', x.message,
                     'stack', x.stack, 'route', x.route, 'app_version', x.app_version, 'platform', x.platform,
                     'variant', x.variant, 'user_code', p.code, 'user_role', p.role) order by x.created_at desc, x.id desc)
                     from (select * from m order by created_at desc, id desc limit v_limit offset v_offset) x
                     left join public.profiles p on p.id = x.user_id), '[]'::jsonb)
    into v_total, v_rows;
  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$$;
revoke execute on function public.admin_client_errors(integer, text, integer, integer) from public, anon;
grant execute on function public.admin_client_errors(integer, text, integer, integer) to authenticated;

create function private.cleanup_client_errors()
returns void
language sql security definer set search_path = ''
as $$
  delete from public.client_errors where created_at < now() - interval '90 days';
$$;
select cron.schedule('dw-client-errors-cleanup', '30 21 * * *', 'select private.cleanup_client_errors();');
