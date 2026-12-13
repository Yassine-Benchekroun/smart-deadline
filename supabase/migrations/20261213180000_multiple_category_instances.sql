begin;

set local role smart_deadline_owner;

-- Several named copies of a category for regular users: two cars ("Clio",
-- "Dad's car"), two houses, a second university, and so on. Each copy is a
-- category instance with its own deadline slot for every published section of
-- the category, so dates, notes, reminders and history stay independent.
--
-- Existing data needs no move: every account already has one instance per
-- assigned category, and that instance simply stays the first copy.

-- Who added a copy. Null means it came from an administrator assignment.
-- "What's new" leaves out the copies the user added themselves.
alter table app_private.category_instances
  add column created_by uuid references app_private.profiles(user_id) on delete set null;

create index category_instances_template_owner_idx
  on app_private.category_instances (user_id, template_id, active);

-- A user names a copy once; the same text is used in all three languages.
create function app_private.clean_instance_name(p_name text)
returns text
language plpgsql immutable
set search_path = ''
as $$
declare
  cleaned text := pg_catalog.regexp_replace(
    pg_catalog.regexp_replace(coalesce(p_name, ''), '[[:space:]]+', ' ', 'g'),
    '^ | $', '', 'g');
begin
  if cleaned = '' then
    raise exception using errcode = '22023', message = 'A name is required';
  end if;
  if pg_catalog.char_length(cleaned) > 60 then
    raise exception using errcode = '22023', message = 'The name is too long';
  end if;
  return cleaned;
end;
$$;

-- Rejects a second active copy with the same name in the same category.
create function app_private.check_instance_name_free(
  p_user_id uuid, p_template_id uuid, p_name text, p_except uuid
)
returns void
language plpgsql stable
set search_path = ''
as $$
begin
  if exists (
    select 1 from app_private.category_instances i
    where i.user_id = p_user_id and i.template_id = p_template_id and i.active
      and i.id is distinct from p_except
      and exists (
        select 1 from pg_catalog.jsonb_each_text(app_private.instance_names(i.id)) n
        where pg_catalog.lower(n.value) = pg_catalog.lower(p_name)
      )
  ) then
    raise exception using errcode = '23505', message = 'This name is already used in this category';
  end if;
end;
$$;

create function app_private.begin_instance_write()
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  actor uuid;
begin
  -- Same gate as deadline writes: catalog administration waits for us.
  perform pg_catalog.pg_advisory_xact_lock_shared(pg_catalog.hashtextextended('smartdeadline.catalog', 0));
  actor := app_private.require_actor();
  if app_private.caller_role() is distinct from 'user' then
    raise exception using errcode = '42501', message = 'Only regular users manage their own copies';
  end if;
  perform 1 from app_private.profiles p where p.user_id = actor and p.status = 'active';
  if not found then
    raise exception using errcode = '42501', message = 'Active account required';
  end if;
  return actor;
end;
$$;

-- Adds a named copy of a category the user already has.
create function app_private.create_category_instance(p_template_id uuid, p_name text)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.begin_instance_write();
  clean text := app_private.clean_instance_name(p_name);
  assignment app_private.category_assignments%rowtype;
  next_order integer;
  saved_id uuid;
begin
  select a.* into assignment
  from app_private.category_assignments a
  join app_private.category_templates t on t.id = a.template_id and t.status = 'published'
  where a.user_id = actor and a.template_id = p_template_id and a.active
  for update of a;
  if not found then
    raise exception using errcode = '42501', message = 'Category is unavailable';
  end if;

  if (select count(*) from app_private.category_instances i
      where i.assignment_id = assignment.id and i.active) >= 20 then
    raise exception using errcode = '54000', message = 'This category already has 20 copies';
  end if;
  perform app_private.check_instance_name_free(actor, p_template_id, clean, null);

  select coalesce(max(i.sort_order), 0) + 1 into next_order
  from app_private.category_instances i where i.assignment_id = assignment.id;

  insert into app_private.category_instances
    (assignment_id, user_id, template_id, active, sort_order, custom_name, created_by)
  values (assignment.id, actor, p_template_id, true, next_order, true, actor)
  returning id into saved_id;
  insert into app_private.instance_translations (instance_id, locale, name)
  select saved_id, l.locale, clean from pg_catalog.unnest(array['en', 'fr', 'ar']) as l(locale);

  perform app_private.materialize_deadline_slots(p_template_id, array[actor]);
  perform app_private.mark_changed(actor);
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, after_data)
  values (actor, 'instance.created_by_user', 'category_instance', saved_id,
    pg_catalog.jsonb_build_object('template_id', p_template_id, 'name', clean));
  return saved_id;
end;
$$;

-- Renames one of the user's copies, including the first one.
create function app_private.rename_category_instance(p_instance_id uuid, p_name text)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.begin_instance_write();
  clean text := app_private.clean_instance_name(p_name);
  instance app_private.category_instances%rowtype;
  previous jsonb;
begin
  select * into instance from app_private.category_instances i
  where i.id = p_instance_id and i.user_id = actor and i.active
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'Category is unavailable';
  end if;
  perform app_private.check_instance_name_free(actor, instance.template_id, clean, instance.id);
  previous := app_private.instance_names(instance.id);

  update app_private.category_instances set custom_name = true where id = instance.id;
  insert into app_private.instance_translations (instance_id, locale, name)
  select instance.id, l.locale, clean from pg_catalog.unnest(array['en', 'fr', 'ar']) as l(locale)
  on conflict (instance_id, locale) do update set name = excluded.name;

  perform app_private.mark_changed(actor);
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
  values (actor, 'instance.renamed_by_user', 'category_instance', instance.id,
    pg_catalog.jsonb_build_object('names', previous),
    pg_catalog.jsonb_build_object('name', clean));
  return instance.id;
end;
$$;

-- Removes a copy from the user's screens. The last copy of a category stays
-- (it can be hidden instead). Dates and renewal history are kept on the server,
-- pending reminders are cancelled and no new ones are planned.
create function app_private.remove_category_instance(p_instance_id uuid)
returns boolean
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.begin_instance_write();
  instance app_private.category_instances%rowtype;
begin
  select * into instance from app_private.category_instances i
  where i.id = p_instance_id and i.user_id = actor and i.active
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'Category is unavailable';
  end if;
  -- Serialize removals of copies of the same category.
  perform 1 from app_private.category_assignments a where a.id = instance.assignment_id for update;
  if not exists (
    select 1 from app_private.category_instances i
    where i.assignment_id = instance.assignment_id and i.active and i.id <> instance.id
  ) then
    raise exception using errcode = '22023', message = 'The last copy of a category cannot be removed';
  end if;

  perform app_private.cancel_pending_reminders(d.id)
  from app_private.deadlines d where d.instance_id = instance.id;
  update app_private.category_instances set active = false where id = instance.id;
  delete from app_private.hidden_categories h
  where h.user_id = actor and h.instance_id = instance.id;

  perform app_private.mark_changed(actor);
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data)
  values (actor, 'instance.removed_by_user', 'category_instance', instance.id,
    pg_catalog.jsonb_build_object('names', app_private.instance_names(instance.id),
      'template_id', instance.template_id));
  return true;
end;
$$;

revoke all on function app_private.clean_instance_name(text) from public;
revoke all on function app_private.check_instance_name_free(uuid, uuid, text, uuid) from public;
revoke all on function app_private.begin_instance_write() from public;
revoke all on function app_private.create_category_instance(uuid, text) from public;
revoke all on function app_private.rename_category_instance(uuid, text) from public;
revoke all on function app_private.remove_category_instance(uuid) from public;
grant execute on function app_private.create_category_instance(uuid, text) to authenticated;
grant execute on function app_private.rename_category_instance(uuid, text) to authenticated;
grant execute on function app_private.remove_category_instance(uuid) to authenticated;

create function api.create_category_instance(p_template_id uuid, p_name text)
returns uuid language sql set search_path = ''
as $$ select app_private.create_category_instance(p_template_id, p_name); $$;

create function api.rename_category_instance(p_instance_id uuid, p_name text)
returns uuid language sql set search_path = ''
as $$ select app_private.rename_category_instance(p_instance_id, p_name); $$;

create function api.remove_category_instance(p_instance_id uuid)
returns boolean language sql set search_path = ''
as $$ select app_private.remove_category_instance(p_instance_id); $$;

revoke all on function api.create_category_instance(uuid, text) from public, anon;
revoke all on function api.rename_category_instance(uuid, text) from public, anon;
revoke all on function api.remove_category_instance(uuid) from public, anon;
grant execute on function api.create_category_instance(uuid, text) to authenticated;
grant execute on function api.rename_category_instance(uuid, text) to authenticated;
grant execute on function api.remove_category_instance(uuid) to authenticated;

-- Both read models now say which category each copy belongs to, with the
-- category's own names, so the app can group copies, show "Clio · Vehicle"
-- and offer "Add another". Copies of one category are listed together.
create or replace function api.catalog_snapshot()
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'id', instance.id,
      'template_id', template.id,
      'icon', template.icon,
      'custom_name', instance.custom_name,
      'hidden', exists (
        select 1 from app_private.hidden_categories h
        where h.instance_id = instance.id and h.user_id = instance.user_id
      ),
      'names', coalesce(
        case when instance.custom_name then (
          select pg_catalog.jsonb_object_agg(n.locale, n.name)
          from api.instance_translations n where n.instance_id = instance.id
        ) else (
          select pg_catalog.jsonb_object_agg(n.locale, n.name)
          from api.template_translations n where n.template_id = template.id
        ) end,
        '{}'::jsonb
      ),
      'category_names', coalesce((
        select pg_catalog.jsonb_object_agg(n.locale, n.name)
        from api.template_translations n where n.template_id = template.id
      ), '{}'::jsonb),
      'types', coalesce((
        select pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'id', deadline_type.id,
            'deadline_id', slot.id,
            'icon', deadline_type.icon,
            'names', coalesce((
              select pg_catalog.jsonb_object_agg(n.locale, n.name)
              from api.type_translations n where n.type_id = deadline_type.id
            ), '{}'::jsonb)
          )
          order by deadline_type.sort_order, deadline_type.id
        )
        from api.deadlines slot
        join api.deadline_types deadline_type on deadline_type.id = slot.type_id
        where slot.instance_id = instance.id and slot.user_id = instance.user_id
      ), '[]'::jsonb)
    )
    order by template.sort_order, template.id, instance.sort_order, instance.id
  ), '[]'::jsonb)
  from api.category_instances instance
  join api.category_templates template on template.id = instance.template_id
  where (select app_private.caller_role()) = 'user'
    and instance.user_id = (select app_private.request_user_id())
    and instance.active and template.status = 'published';
$$;

create or replace function api.dashboard_snapshot(p_owner_id uuid default null)
returns jsonb
language plpgsql stable security invoker
set search_path = ''
as $$
declare
  actor uuid := app_private.request_user_id();
  actor_role text := app_private.caller_role();
  server_now timestamptz := pg_catalog.statement_timestamp();
  today date := app_private.casablanca_date(server_now);
  owner_id uuid := coalesce(p_owner_id, actor);
begin
  if actor is null or actor_role is null
    or (actor_role = 'user' and owner_id <> actor)
    or (actor_role = 'admin' and p_owner_id is null) then
    raise exception using errcode = '42501', message = 'Dashboard scope is unavailable';
  end if;

  return (
    select pg_catalog.jsonb_build_object(
      'today', today,
      'server_now', pg_catalog.to_char(server_now at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'next_day_at', pg_catalog.to_char(
        ((today + 1)::timestamp at time zone 'Africa/Casablanca') at time zone 'UTC',
        'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'
      ),
      'groups', coalesce(pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'id', instance.id,
          'template_id', category.id,
          'icon', category.icon,
          'custom_name', instance.custom_name,
          'hidden', exists (
            select 1 from app_private.hidden_categories h
            where h.instance_id = instance.id and h.user_id = owner_id
          ),
          'names', coalesce(
            case when instance.custom_name then (
              select pg_catalog.jsonb_object_agg(n.locale, n.name)
              from api.instance_translations n where n.instance_id = instance.id
            ) else (
              select pg_catalog.jsonb_object_agg(n.locale, n.name)
              from api.template_translations n where n.template_id = category.id
            ) end,
            '{}'::jsonb
          ),
          'category_names', coalesce((
            select pg_catalog.jsonb_object_agg(n.locale, n.name)
            from api.template_translations n where n.template_id = category.id
          ), '{}'::jsonb),
          'types', coalesce((
            select pg_catalog.jsonb_agg(
              pg_catalog.jsonb_build_object(
                'id', deadline_type.id,
                'deadline_id', slot.id,
                'icon', deadline_type.icon,
                'names', coalesce((
                  select pg_catalog.jsonb_object_agg(n.locale, n.name)
                  from api.type_translations n where n.type_id = deadline_type.id
                ), '{}'::jsonb),
                'start_date', slot.start_date,
                'end_date', slot.end_date,
                'date_revision', slot.date_revision,
                'write_version', slot.write_version,
                'notes', slot.notes,
                'amount_mad', slot.amount_mad::text,
                'lead_days', rule.lead_days
              ) order by deadline_type.sort_order, deadline_type.id
            )
            from api.deadlines slot
            join api.deadline_types deadline_type on deadline_type.id = slot.type_id
              and deadline_type.status = 'published'
            cross join lateral api.effective_deadline_rule(slot.id) rule
            where slot.instance_id = instance.id and slot.user_id = owner_id
          ), '[]'::jsonb)
        ) order by category.sort_order, category.id, instance.sort_order, instance.id
      ), '[]'::jsonb)
    )
    from api.category_instances instance
    join api.category_templates category on category.id = instance.template_id and category.status = 'published'
    join api.category_assignments assignment on assignment.id = instance.assignment_id and assignment.active
    join api.profiles profile on profile.user_id = instance.user_id and profile.status = 'active'
    where instance.user_id = owner_id and instance.active
  );
end;
$$;

-- "What's new" no longer lists a copy the user just added themselves.
create or replace function app_private.whats_new()
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
  since timestamptz;
begin
  select s.seen_at into since from app_private.whats_new_seen s where s.user_id = actor;
  if since is null then
    insert into app_private.whats_new_seen (user_id, seen_at)
      values (actor, pg_catalog.now())
      on conflict (user_id) do nothing;
    return pg_catalog.jsonb_build_object('items', '[]'::jsonb);
  end if;

  return pg_catalog.jsonb_build_object('items', coalesce((
    select pg_catalog.jsonb_agg(news.item order by news.created_at desc)
    from (
     select u.item, u.created_at from (
      select pg_catalog.jsonb_build_object(
        'kind', 'feature',
        'id', a.id,
        'created_at', a.created_at,
        'title', a.title,
        'body', a.body
      ) as item, a.created_at
      from app_private.announcements a
      where a.created_at > since

      union all

      select pg_catalog.jsonb_build_object(
        'kind', 'category',
        'id', i.id,
        'instance_id', i.id,
        'created_at', i.created_at,
        'icon', c.icon,
        'hidden', exists (
          select 1 from app_private.hidden_categories h
          where h.instance_id = i.id and h.user_id = actor
        ),
        'names', app_private.instance_names(i.id)
      ), i.created_at
      from app_private.category_instances i
      join app_private.category_templates c on c.id = i.template_id and c.status = 'published'
      join app_private.category_assignments a on a.id = i.assignment_id and a.active
      where (select app_private.caller_role()) = 'user'
        and i.user_id = actor and i.active and i.created_at > since
        and i.created_by is distinct from actor

      union all

      select pg_catalog.jsonb_build_object(
        'kind', 'section',
        'id', d.id,
        'instance_id', i.id,
        'created_at', d.created_at,
        'icon', t.icon,
        'hidden', exists (
          select 1 from app_private.hidden_categories h
          where h.instance_id = i.id and h.user_id = actor
        ),
        'names', coalesce((
          select pg_catalog.jsonb_object_agg(n.locale, n.name)
          from app_private.type_translations n where n.type_id = t.id
        ), '{}'::jsonb),
        'category_names', app_private.instance_names(i.id)
      ), d.created_at
      from app_private.deadlines d
      join app_private.deadline_types t on t.id = d.type_id and t.status = 'published'
      join app_private.category_instances i on i.id = d.instance_id and i.active
      join app_private.category_templates c on c.id = i.template_id and c.status = 'published'
      join app_private.category_assignments a on a.id = i.assignment_id and a.active
      where (select app_private.caller_role()) = 'user'
        and d.user_id = actor and d.created_at > since
        -- A section of a brand new category is listed with that category.
        and i.created_at <= since
     ) u
     order by u.created_at desc
     limit 100
    ) news
  ), '[]'::jsonb));
end;
$$;

insert into app_private.announcements (title, body) values (
  '{"en": "Add several cars, homes and more",
    "fr": "Ajoutez plusieurs voitures, maisons et plus",
    "ar": "أضف عدة سيارات ومنازل وغيرها"}',
  '{"en": "On the home screen, tap Add another and give it a name, like Clio or Dad''s car. Each one has its own sections and deadlines. Open a category to rename it or remove it.",
    "fr": "Sur l''accueil, touchez Ajouter un autre et donnez-lui un nom, par exemple Clio ou Voiture de papa. Chacun a ses propres rubriques et échéances. Ouvrez une catégorie pour la renommer ou la supprimer.",
    "ar": "في الشاشة الرئيسية، اضغط على إضافة عنصر آخر وامنحه اسمًا، مثل كليو أو سيارة أبي. لكل عنصر أقسامه ومواعيده الخاصة. افتح الفئة لإعادة تسميتها أو حذفها."}'
);

reset role;

commit;
