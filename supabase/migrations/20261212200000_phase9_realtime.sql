begin;

-- Phase 9: private Realtime refresh signals.
--
-- Every committed change that can alter what an account sees sends an empty
-- "refresh" broadcast to the private topic `user:<id>` of each affected
-- account and of every active administrator. Signals carry no data: clients
-- refetch through the API, so RLS and the live account checks still decide
-- what they can see. Broadcasts are rows in realtime.messages, so a rolled
-- back transaction sends nothing.

grant usage on schema realtime to smart_deadline_owner;
grant insert on realtime.messages to smart_deadline_owner;

-- Subscribers may only join their own topic while their account is active.
-- There is no insert policy, so clients cannot publish refresh signals.
drop policy if exists smart_deadline_own_refresh_topic on realtime.messages;
create policy smart_deadline_own_refresh_topic on realtime.messages
  for select to authenticated
  using (
    extension = 'broadcast'
    and (select realtime.topic()) = 'user:' || (select app_private.request_user_id())::text
    and (select app_private.caller_role()) is not null
  );

-- Only the application owner (inside the definer trigger) may publish, and
-- only empty refresh signals to account topics.
drop policy if exists smart_deadline_publish_refresh on realtime.messages;
create policy smart_deadline_publish_refresh on realtime.messages
  for insert to smart_deadline_owner
  with check (
    extension = 'broadcast' and private and event = 'refresh'
    and topic ~ '^user:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    and payload - 'id' = '{}'::jsonb
  );

set local role smart_deadline_owner;

create function app_private.refresh_audience(p_mode text, p_rows jsonb)
returns uuid[]
language sql stable
set search_path = ''
as $$
  with keyed as (
    select r.value as row_data from pg_catalog.jsonb_array_elements(p_rows) as r(value)
  ),
  targets as (
    -- Rows that belong to one account.
    select (k.row_data ->> 'user_id')::uuid as user_id
    from keyed k where p_mode = 'user' and k.row_data ? 'user_id'
    union
    -- Template-level catalog rows reach every account holding an instance.
    select i.user_id
    from keyed k
    join app_private.category_instances i
      on i.template_id = (k.row_data ->> case when p_mode = 'template_row' then 'id' else 'template_id' end)::uuid
    where p_mode in ('template', 'template_row')
    union
    select i.user_id
    from keyed k
    join app_private.deadline_types t on t.id = (k.row_data ->> 'type_id')::uuid
    join app_private.category_instances i on i.template_id = t.template_id
    where p_mode = 'type'
    union
    select i.user_id
    from keyed k
    join app_private.category_instances i on i.id = (k.row_data ->> 'instance_id')::uuid
    where p_mode = 'instance'
    union
    -- Rules: the global rule reaches everyone, overrides only their template.
    select p.user_id
    from app_private.profiles p
    where p_mode = 'rule'
      and exists (select 1 from keyed k where k.row_data ->> 'scope' = 'global')
    union
    select i.user_id
    from keyed k
    left join app_private.deadline_types t on t.id = (k.row_data ->> 'type_id')::uuid
    join app_private.category_instances i
      on i.template_id = coalesce((k.row_data ->> 'template_id')::uuid, t.template_id)
    where p_mode = 'rule' and k.row_data ->> 'scope' in ('template', 'type')
    union
    -- Administrators see every change.
    select p.user_id
    from app_private.profiles p
    join app_private.user_roles r using (user_id)
    where p.status = 'active' and r.role = 'admin'
  )
  select coalesce(pg_catalog.array_agg(distinct user_id), '{}') from targets where user_id is not null;
$$;

create function app_private.send_refresh(p_users uuid[])
returns void
language plpgsql
set search_path = ''
as $$
declare
  target uuid;
begin
  foreach target in array p_users loop
    perform realtime.send('{}'::jsonb, 'refresh', 'user:' || target::text, true);
  end loop;
end;
$$;

create function app_private.refresh_after_change()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  changed jsonb;
begin
  if tg_op = 'INSERT' then
    select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(n)), '[]') into changed from new_rows n;
  elsif tg_op = 'DELETE' then
    select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(o)), '[]') into changed from old_rows o;
  else
    select coalesce(pg_catalog.jsonb_agg(r.value), '[]') into changed
    from (
      select pg_catalog.to_jsonb(o) as value from old_rows o
      union all
      select pg_catalog.to_jsonb(n) from new_rows n
    ) r;
  end if;
  if changed <> '[]'::jsonb then
    perform app_private.send_refresh(app_private.refresh_audience(tg_argv[0], changed));
  end if;
  return null;
end;
$$;

revoke all on function app_private.refresh_audience(text, jsonb) from public;
revoke all on function app_private.send_refresh(uuid[]) from public;
revoke all on function app_private.refresh_after_change() from public;

-- Statement-level triggers, one per event, so a bulk change sends one signal
-- per affected account.
do $$
declare
  spec record;
begin
  for spec in
    select * from (values
      ('profiles', 'user'),
      ('user_roles', 'user'),
      ('category_assignments', 'user'),
      ('category_instances', 'user'),
      ('deadlines', 'user'),
      ('reminder_ledger', 'user'),
      ('category_templates', 'template_row'),
      ('template_translations', 'template'),
      ('deadline_types', 'template'),
      ('type_translations', 'type'),
      ('instance_translations', 'instance'),
      ('notification_rules', 'rule'),
      ('audit_logs', 'admins')
    ) as s(table_name, mode)
  loop
    execute pg_catalog.format(
      'create trigger refresh_signal_insert after insert on app_private.%I
         referencing new table as new_rows
         for each statement execute function app_private.refresh_after_change(%L)',
      spec.table_name, spec.mode);
    execute pg_catalog.format(
      'create trigger refresh_signal_update after update on app_private.%I
         referencing old table as old_rows new table as new_rows
         for each statement execute function app_private.refresh_after_change(%L)',
      spec.table_name, spec.mode);
    execute pg_catalog.format(
      'create trigger refresh_signal_delete after delete on app_private.%I
         referencing old table as old_rows
         for each statement execute function app_private.refresh_after_change(%L)',
      spec.table_name, spec.mode);
  end loop;
end;
$$;

reset role;

commit;
