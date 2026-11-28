-- Migration 0082: the helpline can be shown in one app only, and an unused service category can be deleted
-- (admin portal improvement list, 28 Nov 2026, points 1 and 2).
--
-- 1. Helpline per app. Until now one switch (app_settings.helpline_enabled) showed the number in BOTH apps. That key now
--    belongs to the CUSTOMER app only (the customer app already reads it, so it needs no change), and a new key,
--    helpline_worker_enabled, belongs to the WORKER app. The new key starts with the value the old one has today, so
--    nothing changes on screen when this migration is applied.
-- 2. Delete a category. Only when nothing uses it: no job and no worker has it, and it is not the last category (or the
--    last one that is on). A category that is in use can still be hidden. Written to the audit log.
-- 3. admin_save_settings keeps its old 4-argument form (it sets both switches to the same value) so nothing that calls it
--    breaks; the portal uses the new 5-argument form.

-- 1. The worker switch ---------------------------------------------------------------------------------------------
insert into public.app_settings (key, value, description)
select 'helpline_worker_enabled',
       coalesce((select value from public.app_settings where key = 'helpline_enabled'), 'false'::jsonb),
       'Show the helpline number in the WORKER app. (helpline_enabled is the same switch for the customer app.)'
on conflict (key) do nothing;

update public.app_settings
   set description = 'Show the helpline number in the CUSTOMER app. (helpline_worker_enabled is the same switch for the worker app.)'
 where key = 'helpline_enabled';

-- Settings read: the two switches and, per category, how many jobs use it (the portal offers Delete only at 0 jobs and 0 workers).
create or replace function public.admin_settings_get()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'categories', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'subtitle', c.subtitle, 'active', c.active,
                                                               'workers', (select count(*) from public.worker_categories wc where wc.category_id = c.id),
                                                               'jobs', (select count(*) from public.jobs j where j.category_id = c.id))
                                             order by c.sort, c.id), '[]'::jsonb)
                     from public.categories c),
    'phases', (select coalesce(jsonb_agg(jsonb_build_object('phase', phase, 'active', active) order by phase), '[]'::jsonb) from public.service_areas),
    'helpline_number', coalesce((select value #>> '{}' from public.app_settings where key = 'helpline_number'), ''),
    'helpline_enabled', coalesce((select (value #>> '{}')::boolean from public.app_settings where key = 'helpline_enabled'), false),
    'helpline_worker_enabled', coalesce((select (value #>> '{}')::boolean from public.app_settings where key = 'helpline_worker_enabled'), false),
    'report_window_days', private.setting_int('report_window_days', 7),
    'review_window_days', private.setting_int('review_window_days', 7));
end;
$$;

-- Save: the number, one switch per app, and the two windows.
create function public.admin_save_settings(
  p_helpline_number text, p_helpline_customer_enabled boolean, p_helpline_worker_enabled boolean,
  p_report_window_days integer, p_review_window_days integer
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_number text := btrim(coalesce(p_helpline_number, ''));
  v_old jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if v_number <> '' and v_number !~ '^[0-9+ -]{3,20}$' then
    raise exception 'the helpline number can only have digits, spaces, + and - (3 to 20 characters)';
  end if;
  if p_helpline_customer_enabled is null or p_helpline_worker_enabled is null then
    raise exception 'choose whether to show the helpline';
  end if;
  if (p_helpline_customer_enabled or p_helpline_worker_enabled) and v_number = '' then
    raise exception 'enter the helpline number before showing it in the apps';
  end if;
  if p_report_window_days is null or p_report_window_days not between 1 and 30 then
    raise exception 'the report window must be 1 to 30 days';
  end if;
  if p_review_window_days is null or p_review_window_days not between 1 and 30 then
    raise exception 'the review window must be 1 to 30 days';
  end if;

  v_old := public.admin_settings_get() - 'categories' - 'phases';
  update public.app_settings set value = to_jsonb(v_number), updated_by = v_uid where key = 'helpline_number';
  update public.app_settings set value = to_jsonb(p_helpline_customer_enabled), updated_by = v_uid where key = 'helpline_enabled';
  update public.app_settings set value = to_jsonb(p_helpline_worker_enabled), updated_by = v_uid where key = 'helpline_worker_enabled';
  update public.app_settings set value = to_jsonb(p_report_window_days), updated_by = v_uid where key = 'report_window_days';
  update public.app_settings set value = to_jsonb(p_review_window_days), updated_by = v_uid where key = 'review_window_days';
  insert into public.audit_log (actor_id, action, table_name, old_data, new_data)
  values (v_uid, 'settings_saved', 'app_settings', v_old,
          jsonb_build_object('helpline_number', v_number, 'helpline_enabled', p_helpline_customer_enabled,
                             'helpline_worker_enabled', p_helpline_worker_enabled,
                             'report_window_days', p_report_window_days, 'review_window_days', p_review_window_days));
end;
$$;

-- The old 4-argument form: one switch for both apps, as before.
create or replace function public.admin_save_settings(p_helpline_number text, p_helpline_enabled boolean, p_report_window_days integer, p_review_window_days integer)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform public.admin_save_settings(p_helpline_number, p_helpline_enabled, p_helpline_enabled, p_report_window_days, p_review_window_days);
end;
$$;

-- 2. Delete a category ----------------------------------------------------------------------------------------------
create function public.admin_delete_category(p_id smallint)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_c public.categories;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  select * into v_c from public.categories where id = p_id for update;
  if not found then
    raise exception 'no such category';
  end if;
  if exists (select 1 from public.jobs where category_id = p_id) then
    raise exception 'jobs use this category, so it cannot be deleted; hide it instead';
  end if;
  if exists (select 1 from public.worker_categories where category_id = p_id) then
    raise exception 'workers use this category, so it cannot be deleted; hide it instead';
  end if;
  if v_c.active and (select count(*) from public.categories where active and id <> p_id) = 0 then
    raise exception 'at least one category must stay on';
  end if;
  delete from public.categories where id = p_id;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data)
  values (auth.uid(), 'category_deleted', 'categories', p_id::text,
          jsonb_build_object('name', v_c.name, 'subtitle', v_c.subtitle, 'active', v_c.active));
end;
$$;

-- Grants: staff only (the functions check is_admin() themselves; nobody else may even call them).
revoke all on function
  public.admin_save_settings(text, boolean, boolean, integer, integer),
  public.admin_save_settings(text, boolean, integer, integer),
  public.admin_delete_category(smallint)
from public, anon;
grant execute on function
  public.admin_save_settings(text, boolean, boolean, integer, integer),
  public.admin_save_settings(text, boolean, integer, integer),
  public.admin_delete_category(smallint)
to authenticated;
