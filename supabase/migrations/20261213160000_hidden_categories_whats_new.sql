begin;

set local role smart_deadline_owner;

-- 1. Hidden categories. A regular user can hide one of their own categories
-- (a category instance) from the home screen, calendar and history. It stays
-- hidden on every phone signed in to that account until they show it again in
-- Settings. Hiding changes nothing else: dates, notes and reminders stay.
create table app_private.hidden_categories (
  user_id uuid not null references app_private.profiles(user_id) on delete cascade,
  instance_id uuid not null references app_private.category_instances(id) on delete cascade,
  hidden_at timestamptz not null default now(),
  primary key (user_id, instance_id)
);
alter table app_private.hidden_categories enable row level security;

create policy hidden_categories_read on app_private.hidden_categories for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or ((select app_private.caller_role()) = 'user' and user_id = (select app_private.request_user_id())));

grant select on app_private.hidden_categories to authenticated;

create function app_private.set_category_hidden(p_instance_id uuid, p_hidden boolean)
returns boolean
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
begin
  if app_private.caller_role() is distinct from 'user' then
    raise exception using errcode = '42501', message = 'Only regular users hide categories';
  end if;
  if p_instance_id is null or p_hidden is null then
    raise exception using errcode = '22023', message = 'Category and choice are required';
  end if;
  perform 1 from app_private.category_instances i
    where i.id = p_instance_id and i.user_id = actor and i.active;
  if not found then
    raise exception using errcode = '42501', message = 'Category is unavailable';
  end if;

  if p_hidden then
    insert into app_private.hidden_categories (user_id, instance_id)
      values (actor, p_instance_id)
      on conflict do nothing;
  else
    delete from app_private.hidden_categories
      where user_id = actor and instance_id = p_instance_id;
  end if;
  if found then
    perform app_private.mark_changed(actor);
  end if;
  return p_hidden;
end;
$$;

revoke all on function app_private.set_category_hidden(uuid, boolean) from public;
grant execute on function app_private.set_category_hidden(uuid, boolean) to authenticated;

create function api.set_category_hidden(p_instance_id uuid, p_hidden boolean)
returns boolean language sql set search_path = ''
as $$ select app_private.set_category_hidden(p_instance_id, p_hidden); $$;

revoke all on function api.set_category_hidden(uuid, boolean) from public, anon;
grant execute on function api.set_category_hidden(uuid, boolean) to authenticated;

-- 2. Both read models now say which categories are hidden. Hidden categories
-- are still returned, so Settings can list them and the app can open a
-- reminder that belongs to one.
create or replace function api.catalog_snapshot()
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'id', instance.id,
      'icon', template.icon,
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
    order by instance.sort_order, template.sort_order, instance.id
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
          'icon', category.icon,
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
        ) order by instance.sort_order, category.sort_order, instance.id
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

-- 3. "What's new". Categories record when they reached the user; existing
-- ones count as old. Sections already have deadlines.created_at.
alter table app_private.category_instances
  add column created_at timestamptz not null default '-infinity';
alter table app_private.category_instances
  alter column created_at set default now();

-- Feature announcements, written by a migration when a release adds a feature.
create table app_private.announcements (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  title jsonb not null check (title ?& array['en', 'fr', 'ar']),
  body jsonb not null check (body ?& array['en', 'fr', 'ar'])
);
alter table app_private.announcements enable row level security;

-- When each account last opened "What's new".
create table app_private.whats_new_seen (
  user_id uuid primary key references app_private.profiles(user_id) on delete cascade,
  seen_at timestamptz not null
);
alter table app_private.whats_new_seen enable row level security;

-- Existing accounts start just before this release, so they see what it adds.
insert into app_private.whats_new_seen (user_id, seen_at)
  select user_id, now() - interval '1 minute' from app_private.profiles
  on conflict do nothing;

insert into app_private.announcements (title, body) values (
  '{"en": "Hide categories you don''t use",
    "fr": "Masquez les catégories inutiles",
    "ar": "أخفِ الفئات التي لا تستعملها"}',
  '{"en": "Open Profile, then Categories, and switch off any category you don''t need. You can show it again there at any time.",
    "fr": "Ouvrez Profil, puis Catégories, et désactivez celles dont vous n''avez pas besoin. Vous pourrez les réafficher à tout moment.",
    "ar": "افتح الملف الشخصي ثم الفئات، وأوقف أي فئة لا تحتاجها. يمكنك إظهارها من جديد في أي وقت."}'
);

create function app_private.instance_names(p_instance_id uuid)
returns jsonb
language sql stable
set search_path = ''
as $$
  select coalesce(
    case when i.custom_name then (
      select pg_catalog.jsonb_object_agg(n.locale, n.name)
      from app_private.instance_translations n where n.instance_id = i.id
    ) else (
      select pg_catalog.jsonb_object_agg(n.locale, n.name)
      from app_private.template_translations n where n.template_id = i.template_id
    ) end,
    '{}'::jsonb
  )
  from app_private.category_instances i where i.id = p_instance_id;
$$;

-- New categories, new sections inside existing categories and new features
-- since the account last looked. Hidden categories are included and marked,
-- so the user can find and show them.
create function app_private.whats_new()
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
    -- A brand new account starts here: everything it sees is new anyway.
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

create function app_private.mark_whats_new_seen()
returns timestamptz
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
  seen timestamptz := pg_catalog.now();
begin
  insert into app_private.whats_new_seen as s (user_id, seen_at)
    values (actor, seen)
    on conflict (user_id) do update set seen_at = greatest(s.seen_at, excluded.seen_at);
  return seen;
end;
$$;

revoke all on function app_private.whats_new() from public;
revoke all on function app_private.instance_names(uuid) from public;
revoke all on function app_private.mark_whats_new_seen() from public;
grant execute on function app_private.whats_new() to authenticated;
grant execute on function app_private.mark_whats_new_seen() to authenticated;

create function api.whats_new()
returns jsonb language sql set search_path = ''
as $$ select app_private.whats_new(); $$;

create function api.mark_whats_new_seen()
returns timestamptz language sql set search_path = ''
as $$ select app_private.mark_whats_new_seen(); $$;

revoke all on function api.whats_new() from public, anon;
revoke all on function api.mark_whats_new_seen() from public, anon;
grant execute on function api.whats_new() to authenticated;
grant execute on function api.mark_whats_new_seen() to authenticated;

reset role;

commit;
