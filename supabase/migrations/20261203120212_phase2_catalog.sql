begin;

set local role smart_deadline_owner;

-- Use the same lock key as the renewal path. Catalog writes can change both
-- the authorization and the effective schedule of an existing deadline.
create function app_private.begin_catalog_write()
returns uuid
language plpgsql
set search_path = ''
as $$
begin
  if app_private.caller_role() is distinct from 'admin' then
    raise exception using errcode = '42501', message = 'Verified administrator required';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('smartdeadline.catalog', 0));
  return app_private.require_admin();
end;
$$;

create function app_private.write_catalog_names(
  p_kind text, p_id uuid, p_name_en text, p_name_fr text, p_name_ar text
)
returns void
language plpgsql
set search_path = ''
as $$
declare
  names text[] := array[p_name_en, p_name_fr, p_name_ar];
  locales text[] := array['en', 'fr', 'ar'];
  i integer;
begin
  for i in 1..3 loop
    names[i] := regexp_replace(names[i], '^[[:space:]]+|[[:space:]]+$', '', 'g');
    if names[i] is null or names[i] = '' then
      raise exception using errcode = '22023', message = 'English, French and Arabic names are required';
    end if;
  end loop;

  case p_kind
    when 'template' then
      insert into app_private.template_translations (template_id, locale, name)
      select p_id, l.locale, names[l.position::integer]
      from unnest(locales) with ordinality as l(locale, position)
      on conflict (template_id, locale) do update set name = excluded.name;
    when 'type' then
      insert into app_private.type_translations (type_id, locale, name)
      select p_id, l.locale, names[l.position::integer]
      from unnest(locales) with ordinality as l(locale, position)
      on conflict (type_id, locale) do update set name = excluded.name;
    when 'instance' then
      insert into app_private.instance_translations (instance_id, locale, name)
      select p_id, l.locale, names[l.position::integer]
      from unnest(locales) with ordinality as l(locale, position)
      on conflict (instance_id, locale) do update set name = excluded.name;
    else
      raise exception using errcode = '22023', message = 'Invalid catalog translation target';
  end case;
end;
$$;

create function app_private.materialize_deadline_slots(
  p_template_id uuid, p_owner_ids uuid[] default null
)
returns void
language sql
set search_path = ''
as $$
  insert into app_private.deadlines (user_id, template_id, instance_id, type_id)
  select i.user_id, i.template_id, i.id, t.id
  from app_private.category_instances i
  join app_private.category_assignments a on a.id = i.assignment_id
  join app_private.profiles p on p.user_id = i.user_id
  join app_private.category_templates c on c.id = i.template_id
  join app_private.deadline_types t on t.template_id = c.id
  where c.id = p_template_id
    and (p_owner_ids is null or i.user_id = any(p_owner_ids))
    and i.active and a.active and p.status = 'active'
    and c.status = 'published' and t.status = 'published'
  on conflict (instance_id, type_id) do nothing;
$$;

create function app_private.refresh_template_audience(p_template_id uuid)
returns void
language sql
set search_path = ''
as $$
  select app_private.mark_changed(a.user_id)
  from app_private.category_assignments a
  join app_private.profiles p on p.user_id = a.user_id
  where a.template_id = p_template_id and a.active and p.status = 'active';
$$;

create function app_private.save_category_template(
  p_template_id uuid, p_status text, p_icon text, p_sort_order integer,
  p_name_en text, p_name_fr text, p_name_ar text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := app_private.begin_catalog_write();
  saved_id uuid;
  previous app_private.category_templates%rowtype;
begin
  if p_template_id is null then
    insert into app_private.category_templates (status, icon, sort_order)
    values (p_status, p_icon, p_sort_order)
    returning id into saved_id;
  else
    select * into previous from app_private.category_templates where id = p_template_id for update;
    if not found then
      raise exception using errcode = 'P0002', message = 'Category template not found';
    end if;
    update app_private.category_templates
    set status = p_status, icon = p_icon, sort_order = p_sort_order
    where id = p_template_id;
    saved_id := p_template_id;
    if previous.status = 'published' and p_status <> 'published' then
      perform app_private.cancel_pending_reminders(d.id)
      from app_private.deadlines d where d.template_id = saved_id;
    end if;
  end if;

  perform app_private.write_catalog_names('template', saved_id, p_name_en, p_name_fr, p_name_ar);
  if p_status = 'published' and previous.status is distinct from p_status then
    perform app_private.materialize_deadline_slots(saved_id);
  end if;
  perform app_private.refresh_template_audience(saved_id);
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
  values (actor_id, 'catalog.template_saved', 'category_template', saved_id,
    jsonb_build_object('status', previous.status, 'sort_order', previous.sort_order),
    jsonb_build_object('status', p_status, 'sort_order', p_sort_order));
  return saved_id;
end;
$$;

create function app_private.save_deadline_type(
  p_type_id uuid, p_template_id uuid, p_status text, p_icon text, p_sort_order integer,
  p_name_en text, p_name_fr text, p_name_ar text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := app_private.begin_catalog_write();
  saved_id uuid;
  previous app_private.deadline_types%rowtype;
begin
  if p_type_id is null then
    insert into app_private.deadline_types (template_id, status, icon, sort_order)
    values (p_template_id, p_status, p_icon, p_sort_order)
    returning id into saved_id;
  else
    select * into previous from app_private.deadline_types where id = p_type_id for update;
    if not found then
      raise exception using errcode = 'P0002', message = 'Deadline type not found';
    end if;
    if p_template_id is distinct from previous.template_id then
      raise exception using errcode = '22023', message = 'A category move requires an instance map';
    end if;
    update app_private.deadline_types
    set status = p_status, icon = p_icon, sort_order = p_sort_order
    where id = p_type_id;
    saved_id := p_type_id;
    if previous.status = 'published' and p_status <> 'published' then
      perform app_private.cancel_pending_reminders(d.id)
      from app_private.deadlines d where d.type_id = saved_id;
    end if;
  end if;

  perform app_private.write_catalog_names('type', saved_id, p_name_en, p_name_fr, p_name_ar);
  if p_status = 'published' and previous.status is distinct from p_status then
    perform app_private.materialize_deadline_slots(p_template_id);
  end if;
  perform app_private.refresh_template_audience(p_template_id);
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
  values (actor_id, 'catalog.type_saved', 'deadline_type', saved_id,
    jsonb_build_object('status', previous.status, 'sort_order', previous.sort_order),
    jsonb_build_object('template_id', p_template_id, 'status', p_status, 'sort_order', p_sort_order));
  return saved_id;
end;
$$;

create function app_private.set_category_assignments(
  p_template_id uuid, p_user_ids uuid[], p_all boolean, p_active boolean, p_preview boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := app_private.begin_catalog_write();
  owner_ids uuid[];
  selected_count integer;
  result jsonb;
begin
  if p_all is null or p_active is null or p_preview is null or
     (p_all and coalesce(cardinality(p_user_ids), 0) <> 0) or
     (not p_all and coalesce(cardinality(p_user_ids), 0) = 0) or
     array_position(p_user_ids, null) is not null then
    raise exception using errcode = '22023', message = 'Choose either all eligible users or a nonempty list of users';
  end if;
  if not exists (select 1 from app_private.category_templates where id = p_template_id) then
    raise exception using errcode = 'P0002', message = 'Category template not found';
  end if;

  if p_active then
    select coalesce(array_agg(p.user_id order by p.user_id), array[]::uuid[]) into owner_ids
    from app_private.profiles p
    where p.status = 'active' and (p_all or p.user_id = any(p_user_ids));
  else
    select coalesce(array_agg(a.user_id order by a.user_id), array[]::uuid[]) into owner_ids
    from app_private.category_assignments a
    where a.template_id = p_template_id
      and ((p_all and a.active) or (not p_all and a.user_id = any(p_user_ids)));
  end if;
  if not p_all then
    select count(distinct id)::integer into selected_count from unnest(p_user_ids) as selected(id);
    if selected_count <> cardinality(owner_ids) then
      raise exception using errcode = '22023', message = 'A selected user is ineligible for this assignment change';
    end if;
  end if;

  result := jsonb_build_object(
    'owner_ids', owner_ids, 'affected_count', cardinality(owner_ids), 'active', p_active
  );
  if p_preview or cardinality(owner_ids) = 0 then
    return result;
  end if;

  if p_active then
    insert into app_private.category_assignments (user_id, template_id, active)
    select owner_id, p_template_id, true from unnest(owner_ids) as owners(owner_id)
    on conflict (user_id, template_id) do update set active = true;

    insert into app_private.category_instances (assignment_id, user_id, template_id)
    select a.id, a.user_id, a.template_id
    from app_private.category_assignments a
    where a.template_id = p_template_id and a.user_id = any(owner_ids)
      and not exists (select 1 from app_private.category_instances i where i.assignment_id = a.id);
    perform app_private.materialize_deadline_slots(p_template_id, owner_ids);
  else
    perform app_private.cancel_pending_reminders(d.id)
    from app_private.deadlines d
    join app_private.category_assignments a
      on a.user_id = d.user_id and a.template_id = d.template_id
    where a.template_id = p_template_id and a.user_id = any(owner_ids) and a.active;
    update app_private.category_assignments
    set active = false where template_id = p_template_id and user_id = any(owner_ids) and active;
  end if;

  perform app_private.mark_changed(owner_id) from unnest(owner_ids) as owners(owner_id);
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, after_data)
  values (actor_id, 'catalog.assignments_saved', 'category_template', p_template_id, result);
  return result;
end;
$$;

create function app_private.save_category_instance(
  p_instance_id uuid, p_assignment_id uuid, p_active boolean, p_sort_order integer,
  p_custom_name boolean, p_name_en text, p_name_fr text, p_name_ar text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := app_private.begin_catalog_write();
  target app_private.category_assignments%rowtype;
  previous app_private.category_instances%rowtype;
  saved_id uuid;
begin
  if p_custom_name is null or p_active is null or
     (not p_custom_name and (p_name_en is not null or p_name_fr is not null or p_name_ar is not null)) then
    raise exception using errcode = '22023', message = 'Choose either inherited or custom instance names';
  end if;
  select * into target from app_private.category_assignments where id = p_assignment_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Category assignment not found';
  end if;

  if p_instance_id is null then
    insert into app_private.category_instances (assignment_id, user_id, template_id, active, sort_order, custom_name)
    values (target.id, target.user_id, target.template_id, p_active, p_sort_order, p_custom_name)
    returning id into saved_id;
  else
    select * into previous from app_private.category_instances where id = p_instance_id for update;
    if not found then
      raise exception using errcode = 'P0002', message = 'Category instance not found';
    end if;
    if target.id <> previous.assignment_id then
      raise exception using errcode = '22023', message = 'An instance cannot be reassigned to another owner or category';
    end if;
    update app_private.category_instances
    set active = p_active, sort_order = p_sort_order, custom_name = p_custom_name
    where id = p_instance_id;
    saved_id := p_instance_id;
    if previous.active and not p_active then
      perform app_private.cancel_pending_reminders(d.id)
      from app_private.deadlines d where d.instance_id = saved_id;
    end if;
  end if;

  if p_custom_name then
    perform app_private.write_catalog_names('instance', saved_id, p_name_en, p_name_fr, p_name_ar);
  else
    delete from app_private.instance_translations where instance_id = saved_id;
  end if;
  if p_active and previous.active is distinct from p_active then
    perform app_private.materialize_deadline_slots(target.template_id, array[target.user_id]);
  end if;
  perform app_private.mark_changed(target.user_id);
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
  values (actor_id, 'catalog.instance_saved', 'category_instance', saved_id,
    jsonb_build_object('active', previous.active, 'custom_name', previous.custom_name, 'sort_order', previous.sort_order),
    jsonb_build_object('active', p_active, 'custom_name', p_custom_name, 'sort_order', p_sort_order));
  return saved_id;
end;
$$;

create function app_private.move_deadline_type(
  p_type_id uuid, p_target_template_id uuid, p_instance_map jsonb, p_preview boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := app_private.begin_catalog_write();
  source app_private.deadline_types%rowtype;
  mapped_count integer;
  required_count integer;
  unique_targets integer;
  result jsonb;
begin
  if jsonb_typeof(p_instance_map) is distinct from 'object' or p_preview is null then
    raise exception using errcode = '22023', message = 'An object mapping each source instance to a destination instance is required';
  end if;
  select * into source from app_private.deadline_types where id = p_type_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Deadline type not found';
  end if;
  if p_target_template_id is null or source.template_id = p_target_template_id then
    raise exception using errcode = '22023', message = 'Select a different destination template';
  end if;
  perform c.id from app_private.category_templates c
  where c.id in (source.template_id, p_target_template_id) order by c.id for update;
  if not exists (select 1 from app_private.category_templates where id = p_target_template_id) then
    raise exception using errcode = 'P0002', message = 'Destination category template not found';
  end if;

  select count(*)::integer into required_count from app_private.deadlines where type_id = p_type_id;
  select count(*)::integer into mapped_count from jsonb_object_keys(p_instance_map);
  if mapped_count <> required_count then
    raise exception using errcode = '22023', message = 'Every existing deadline requires exactly one destination instance';
  end if;
  select count(distinct e.value::uuid)::integer into unique_targets
  from jsonb_each_text(p_instance_map) as e;
  if unique_targets <> required_count or exists (
    select 1
    from app_private.deadlines d
    left join app_private.category_instances i on i.id = (p_instance_map ->> d.instance_id::text)::uuid
    where d.type_id = p_type_id
      and (i.id is null or i.user_id <> d.user_id or i.template_id <> p_target_template_id)
  ) then
    raise exception using errcode = '22023', message = 'Destination instances must be distinct and match each deadline owner and the destination template';
  end if;

  result := jsonb_build_object('type_id', p_type_id, 'old_template_id', source.template_id,
    'new_template_id', p_target_template_id, 'affected_count', required_count);
  if p_preview then
    return result;
  end if;

  perform app_private.cancel_pending_reminders(d.id)
  from app_private.deadlines d where d.type_id = p_type_id;
  set constraints app_private.deadline_instance_scope_fk, app_private.deadline_type_scope_fk deferred;
  update app_private.deadline_types set template_id = p_target_template_id where id = p_type_id;
  update app_private.deadlines d
  set template_id = p_target_template_id, instance_id = (p_instance_map ->> d.instance_id::text)::uuid
  where d.type_id = p_type_id;
  set constraints app_private.deadline_instance_scope_fk, app_private.deadline_type_scope_fk immediate;

  perform app_private.materialize_deadline_slots(p_target_template_id);
  perform app_private.refresh_template_audience(source.template_id);
  perform app_private.refresh_template_audience(p_target_template_id);
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, after_data)
  values (actor_id, 'catalog.type_moved', 'deadline_type', p_type_id, result);
  return result;
end;
$$;

-- Permanent removal is limited to archived structure and untouched slots.
-- The restrictive history/work foreign keys remain a final transaction guard.
create function app_private.remove_empty_deadline_slots(p_type_id uuid, p_instance_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
begin
  if exists (
    select 1 from app_private.deadlines d
    where (d.type_id = p_type_id or d.instance_id = p_instance_id)
      and (d.date_revision <> 0 or d.write_version <> 0 or d.amount_mad is not null or d.notes is not null)
  ) then
    raise exception using errcode = '23503', message = 'The catalog item has deadline data and must be retained';
  end if;
  delete from app_private.deadlines d
  where d.type_id = p_type_id or d.instance_id = p_instance_id;
end;
$$;

create function app_private.delete_catalog_item(p_kind text, p_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := app_private.begin_catalog_write();
  template app_private.category_templates%rowtype;
  deadline_type app_private.deadline_types%rowtype;
  instance app_private.category_instances%rowtype;
  target_type text;
  previous jsonb;
begin
  if p_kind is null or p_kind not in ('template', 'type', 'instance') or p_id is null then
    raise exception using errcode = '22023', message = 'Invalid catalog removal target';
  end if;

  case p_kind
    when 'template' then
      select * into template from app_private.category_templates where id = p_id for update;
      if not found then return false; end if;
      if template.status <> 'archived' then
        raise exception using errcode = '22023', message = 'Archive the template before permanently removing it';
      end if;
      if exists (select 1 from app_private.category_assignments where template_id = p_id)
         or exists (select 1 from app_private.deadline_types where template_id = p_id)
         or exists (select 1 from app_private.notification_rules where template_id = p_id) then
        raise exception using errcode = '23503', message = 'The template has dependencies and must be retained';
      end if;
      delete from app_private.template_translations where template_id = p_id;
      delete from app_private.category_templates where id = p_id;
      target_type := 'category_template';
      previous := jsonb_build_object('status', template.status);
    when 'type' then
      select * into deadline_type from app_private.deadline_types where id = p_id for update;
      if not found then return false; end if;
      if deadline_type.status <> 'archived' then
        raise exception using errcode = '22023', message = 'Archive the type before permanently removing it';
      end if;
      if exists (select 1 from app_private.notification_rules where type_id = p_id) then
        raise exception using errcode = '23503', message = 'Remove the type override before permanently removing the type';
      end if;
      perform app_private.remove_empty_deadline_slots(p_id, null);
      delete from app_private.type_translations where type_id = p_id;
      delete from app_private.deadline_types where id = p_id;
      perform app_private.refresh_template_audience(deadline_type.template_id);
      target_type := 'deadline_type';
      previous := jsonb_build_object('status', deadline_type.status, 'template_id', deadline_type.template_id);
    when 'instance' then
      select * into instance from app_private.category_instances where id = p_id for update;
      if not found then return false; end if;
      if instance.active then
        raise exception using errcode = '22023', message = 'Deactivate the instance before permanently removing it';
      end if;
      perform app_private.remove_empty_deadline_slots(null, p_id);
      delete from app_private.instance_translations where instance_id = p_id;
      delete from app_private.category_instances where id = p_id;
      perform app_private.mark_changed(instance.user_id);
      target_type := 'category_instance';
      previous := jsonb_build_object('active', instance.active, 'assignment_id', instance.assignment_id);
  end case;

  insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data)
  values (actor_id, 'catalog.item_removed', target_type, p_id, previous);
  return true;
end;
$$;

create function app_private.validate_rule_scope(p_scope text, p_scope_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
begin
  if p_scope is null or p_scope not in ('global', 'template', 'type') or
     (p_scope = 'global') <> (p_scope_id is null) then
    raise exception using errcode = '22023', message = 'Invalid notification rule scope';
  end if;
end;
$$;

create function app_private.resolve_notification_rule(p_template_id uuid, p_type_id uuid)
returns app_private.notification_rules
language sql stable
set search_path = ''
as $$
  select r.*
  from app_private.notification_rules r
  where r.type_id = p_type_id or r.template_id = p_template_id or r.scope = 'global'
  order by case r.scope when 'type' then 1 when 'template' then 2 else 3 end
  limit 1;
$$;

create function app_private.effective_deadline_rule(p_deadline_id uuid)
returns table (
  scope text, lead_days integer, local_minute integer, repeat_daily boolean,
  overdue_days integer, priority text
)
language sql stable security definer
set search_path = ''
as $$
  select r.scope, r.lead_days, r.local_minute, r.repeat_daily, r.overdue_days, r.priority
  from app_private.deadlines d
  join app_private.category_instances i on i.id = d.instance_id
  join app_private.category_templates c on c.id = d.template_id
  join app_private.deadline_types t on t.id = d.type_id
  cross join lateral app_private.resolve_notification_rule(d.template_id, d.type_id) r
  where d.id = p_deadline_id and (
    (select app_private.caller_role()) = 'admin'
    or (d.user_id = (select app_private.request_user_id()) and i.active and c.status = 'published'
      and t.status = 'published' and app_private.has_assignment(d.template_id))
  );
$$;

-- Use the same resolver as the read path, so broader rules never cancel
-- deadlines that currently use a more specific override.
create function app_private.reconcile_rule_scope(p_rule app_private.notification_rules)
returns void
language plpgsql
set search_path = ''
as $$
declare
  target record;
begin
  for target in
    select d.user_id, array_agg(d.id order by d.id) as deadline_ids
    from app_private.deadlines d
    where (p_rule.template_id is null or d.template_id = p_rule.template_id)
      and (p_rule.type_id is null or d.type_id = p_rule.type_id)
      and (app_private.resolve_notification_rule(d.template_id, d.type_id)).id = p_rule.id
    group by d.user_id order by d.user_id
  loop
    perform app_private.cancel_pending_reminders(s.id) from unnest(target.deadline_ids) as s(id);
    perform app_private.mark_changed(target.user_id);
  end loop;
end;
$$;

create function app_private.save_notification_rule(
  p_scope text, p_scope_id uuid, p_lead_days integer, p_local_minute integer,
  p_repeat_daily boolean, p_overdue_days integer, p_priority text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := app_private.begin_catalog_write();
  previous app_private.notification_rules%rowtype;
  saved app_private.notification_rules%rowtype;
begin
  perform app_private.validate_rule_scope(p_scope, p_scope_id);
  select * into previous from app_private.notification_rules r
  where r.scope = p_scope and coalesce(r.template_id, r.type_id) is not distinct from p_scope_id
  for update;

  if found then
    if (previous.lead_days, previous.local_minute, previous.repeat_daily, previous.overdue_days, previous.priority)
       is not distinct from (p_lead_days, p_local_minute, p_repeat_daily, p_overdue_days, p_priority) then
      return previous.id;
    end if;
    update app_private.notification_rules
    set lead_days = p_lead_days, local_minute = p_local_minute, repeat_daily = p_repeat_daily,
        overdue_days = p_overdue_days, priority = p_priority, version = version + 1
    where id = previous.id
    returning * into saved;
  else
    insert into app_private.notification_rules (
      scope, template_id, type_id, lead_days, local_minute, repeat_daily, overdue_days, priority
    )
    values (p_scope, case when p_scope = 'template' then p_scope_id end,
      case when p_scope = 'type' then p_scope_id end, p_lead_days, p_local_minute,
      p_repeat_daily, p_overdue_days, p_priority)
    returning * into saved;
  end if;
  perform app_private.reconcile_rule_scope(saved);
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
  values (actor_id, 'notification.rule_saved', 'notification_rule', saved.id,
    case when previous.id is not null then to_jsonb(previous) end, to_jsonb(saved));
  return saved.id;
end;
$$;

create function app_private.remove_notification_rule(p_scope text, p_scope_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := app_private.begin_catalog_write();
  removed app_private.notification_rules%rowtype;
begin
  perform app_private.validate_rule_scope(p_scope, p_scope_id);
  if p_scope = 'global' then
    raise exception using errcode = '22023', message = 'The global rule cannot be removed';
  end if;
  select * into removed from app_private.notification_rules r
  where r.scope = p_scope and coalesce(r.template_id, r.type_id) = p_scope_id
  for update;
  if not found then
    return false;
  end if;

  perform app_private.reconcile_rule_scope(removed);
  delete from app_private.notification_rules where id = removed.id;
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data)
  values (actor_id, 'notification.rule_removed', 'notification_rule', removed.id, to_jsonb(removed));
  return true;
end;
$$;

create function api.save_category_template(
  p_template_id uuid, p_status text, p_icon text, p_sort_order integer,
  p_name_en text, p_name_fr text, p_name_ar text
)
returns uuid language sql security invoker set search_path = ''
as $$
  select app_private.save_category_template(p_template_id, p_status, p_icon, p_sort_order, p_name_en, p_name_fr, p_name_ar);
$$;

create function api.save_deadline_type(
  p_type_id uuid, p_template_id uuid, p_status text, p_icon text, p_sort_order integer,
  p_name_en text, p_name_fr text, p_name_ar text
)
returns uuid language sql security invoker set search_path = ''
as $$
  select app_private.save_deadline_type(p_type_id, p_template_id, p_status, p_icon, p_sort_order, p_name_en, p_name_fr, p_name_ar);
$$;

create function api.set_category_assignments(
  p_template_id uuid, p_user_ids uuid[], p_all boolean, p_active boolean, p_preview boolean
)
returns jsonb language sql security invoker set search_path = ''
as $$
  select app_private.set_category_assignments(p_template_id, p_user_ids, p_all, p_active, p_preview);
$$;

create function api.save_category_instance(
  p_instance_id uuid, p_assignment_id uuid, p_active boolean, p_sort_order integer,
  p_custom_name boolean, p_name_en text, p_name_fr text, p_name_ar text
)
returns uuid language sql security invoker set search_path = ''
as $$
  select app_private.save_category_instance(p_instance_id, p_assignment_id, p_active, p_sort_order,
    p_custom_name, p_name_en, p_name_fr, p_name_ar);
$$;

create function api.move_deadline_type(
  p_type_id uuid, p_target_template_id uuid, p_instance_map jsonb, p_preview boolean
)
returns jsonb language sql security invoker set search_path = ''
as $$
  select app_private.move_deadline_type(p_type_id, p_target_template_id, p_instance_map, p_preview);
$$;

create function api.delete_catalog_item(p_kind text, p_id uuid)
returns boolean language sql security invoker set search_path = ''
as $$
  select app_private.delete_catalog_item(p_kind, p_id);
$$;

create function api.effective_deadline_rule(p_deadline_id uuid)
returns table (
  scope text, lead_days integer, local_minute integer, repeat_daily boolean,
  overdue_days integer, priority text
)
language sql stable security invoker set search_path = ''
as $$
  select * from app_private.effective_deadline_rule(p_deadline_id);
$$;

create function api.save_notification_rule(
  p_scope text, p_scope_id uuid, p_lead_days integer, p_local_minute integer,
  p_repeat_daily boolean, p_overdue_days integer, p_priority text
)
returns uuid language sql security invoker set search_path = ''
as $$
  select app_private.save_notification_rule(p_scope, p_scope_id, p_lead_days, p_local_minute,
    p_repeat_daily, p_overdue_days, p_priority);
$$;

create function api.remove_notification_rule(p_scope text, p_scope_id uuid)
returns boolean language sql security invoker set search_path = ''
as $$
  select app_private.remove_notification_rule(p_scope, p_scope_id);
$$;

grant execute on function
  api.save_category_template(uuid, text, text, integer, text, text, text),
  app_private.save_category_template(uuid, text, text, integer, text, text, text),
  api.save_deadline_type(uuid, uuid, text, text, integer, text, text, text),
  app_private.save_deadline_type(uuid, uuid, text, text, integer, text, text, text),
  api.set_category_assignments(uuid, uuid[], boolean, boolean, boolean),
  app_private.set_category_assignments(uuid, uuid[], boolean, boolean, boolean),
  api.save_category_instance(uuid, uuid, boolean, integer, boolean, text, text, text),
  app_private.save_category_instance(uuid, uuid, boolean, integer, boolean, text, text, text),
  api.move_deadline_type(uuid, uuid, jsonb, boolean),
  app_private.move_deadline_type(uuid, uuid, jsonb, boolean),
  api.delete_catalog_item(text, uuid),
  app_private.delete_catalog_item(text, uuid),
  api.effective_deadline_rule(uuid),
  app_private.effective_deadline_rule(uuid),
  api.save_notification_rule(text, uuid, integer, integer, boolean, integer, text),
  app_private.save_notification_rule(text, uuid, integer, integer, boolean, integer, text),
  api.remove_notification_rule(text, uuid),
  app_private.remove_notification_rule(text, uuid)
to authenticated;

commit;
