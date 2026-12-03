-- The application owner cannot sign in and owns only application objects.
-- Database resets can retain roles because roles are shared by the cluster.
do $$
begin
  if not exists (select from pg_roles where rolname = 'smart_deadline_owner') then
    create role smart_deadline_owner nologin noinherit nobypassrls;
  elsif exists (
    select from pg_roles
    where rolname = 'smart_deadline_owner'
      and (rolcanlogin or rolsuper or rolinherit or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls)
  ) then
    raise exception 'smart_deadline_owner has unexpected privileges';
  end if;
end;
$$;

grant smart_deadline_owner to postgres with inherit true, set true;
create schema app_private authorization smart_deadline_owner;
create schema api authorization smart_deadline_owner;
revoke all on schema app_private from public, anon, authenticated, service_role;
revoke all on schema api from public, anon, authenticated, service_role;
alter default privileges for role smart_deadline_owner revoke execute on functions from public;

-- Supabase denies direct reads of managed sessions to the application owner.
-- This postgres-owned function discloses only whether a binding is still live.
create function app_private.managed_session_matches(p_user_id uuid, p_session_id uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
    from auth.sessions as session
    where session.id = p_session_id and session.user_id = p_user_id
      and (session.not_after is null or session.not_after > pg_catalog.statement_timestamp())
  );
$$;

revoke all on function app_private.managed_session_matches(uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function app_private.managed_session_matches(uuid, uuid) to smart_deadline_owner;

-- The migration role creates references to managed Auth and transfers ownership
-- afterward, so the application owner needs no REFERENCES grant in auth.
create table app_private.profiles (
  user_id uuid primary key references auth.users(id) on delete restrict,
  status text not null default 'pending'
    check (status in ('pending', 'active', 'deactivated', 'deleting')),
  language text check (language in ('en', 'fr', 'ar')),
  display_name text check (length(btrim(display_name)) between 1 and 200),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (status <> 'active' or language is not null)
);

create table app_private.user_roles (
  user_id uuid primary key references app_private.profiles(user_id) on delete restrict,
  role text not null check (role in ('admin', 'user'))
);

create table app_private.category_templates (
  id uuid primary key default gen_random_uuid(),
  status text not null default 'draft' check (status in ('draft', 'published', 'archived')),
  icon text,
  sort_order integer not null default 0
);

create table app_private.deadline_types (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references app_private.category_templates(id) on delete restrict,
  status text not null default 'draft' check (status in ('draft', 'published', 'archived')),
  icon text,
  sort_order integer not null default 0,
  unique (id, template_id)
);

create table app_private.template_translations (
  template_id uuid not null references app_private.category_templates(id) on delete restrict,
  locale text not null check (locale in ('en', 'fr', 'ar')),
  name text not null check (btrim(name) = name and name ~ '[^[:space:]]' and length(name) <= 160),
  primary key (template_id, locale)
);

create table app_private.type_translations (
  type_id uuid not null references app_private.deadline_types(id) on delete restrict,
  locale text not null check (locale in ('en', 'fr', 'ar')),
  name text not null check (btrim(name) = name and name ~ '[^[:space:]]' and length(name) <= 160),
  primary key (type_id, locale)
);

create table app_private.category_assignments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references app_private.profiles(user_id) on delete restrict,
  template_id uuid not null references app_private.category_templates(id) on delete restrict,
  active boolean not null default true,
  unique (user_id, template_id),
  unique (id, user_id, template_id)
);

create table app_private.category_instances (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null,
  user_id uuid not null,
  template_id uuid not null,
  active boolean not null default true,
  sort_order integer not null default 0,
  custom_name boolean not null default false,
  foreign key (assignment_id, user_id, template_id)
    references app_private.category_assignments(id, user_id, template_id) on delete restrict,
  unique (id, user_id, template_id)
);

create table app_private.instance_translations (
  instance_id uuid not null references app_private.category_instances(id) on delete restrict,
  locale text not null check (locale in ('en', 'fr', 'ar')),
  name text not null check (btrim(name) = name and name ~ '[^[:space:]]' and length(name) <= 160),
  primary key (instance_id, locale)
);

create table app_private.deadlines (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  template_id uuid not null,
  instance_id uuid not null,
  type_id uuid not null,
  start_date date,
  end_date date,
  date_revision bigint not null default 0 check (date_revision >= 0),
  write_version bigint not null default 0 check (write_version >= date_revision),
  amount_mad numeric(14,2) check (amount_mad >= 0 and amount_mad < 'Infinity'::numeric),
  notes text check (length(notes) <= 4000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  renewed_at timestamptz,
  unique (id, user_id),
  unique (instance_id, type_id),
  constraint deadline_instance_scope_fk foreign key (instance_id, user_id, template_id)
    references app_private.category_instances(id, user_id, template_id)
    deferrable initially immediate,
  constraint deadline_type_scope_fk foreign key (type_id, template_id)
    references app_private.deadline_types(id, template_id)
    deferrable initially immediate,
  constraint deadline_date_pair check (
    (date_revision = 0 and start_date is null and end_date is null)
    or (
      date_revision > 0
      and start_date is not null
      and end_date is not null
      and start_date >= date '0001-01-01'
      and end_date <= date '9999-12-31'
      and end_date >= start_date
    )
  )
);

create table app_private.notification_rules (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('global', 'template', 'type')),
  template_id uuid references app_private.category_templates(id) on delete restrict,
  type_id uuid references app_private.deadline_types(id) on delete restrict,
  lead_days integer not null check (lead_days >= 0),
  local_minute integer not null check (local_minute between 0 and 1439),
  repeat_daily boolean not null,
  overdue_days integer not null check (overdue_days between 0 and 7),
  priority text not null check (priority in ('normal', 'high')),
  version bigint not null default 1 check (version > 0),
  constraint notification_rule_scope check (
    (scope = 'global' and template_id is null and type_id is null)
    or (scope = 'template' and template_id is not null and type_id is null)
    or (scope = 'type' and template_id is null and type_id is not null)
  )
);

create unique index notification_rules_global_uidx
  on app_private.notification_rules (scope) where scope = 'global';
create unique index notification_rules_template_uidx
  on app_private.notification_rules (template_id);
create unique index notification_rules_type_uidx
  on app_private.notification_rules (type_id);

insert into app_private.notification_rules (
  scope, lead_days, local_minute, repeat_daily, overdue_days, priority
) values ('global', 3, 600, true, 0, 'normal');

create table app_private.renewal_history (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  deadline_id uuid not null,
  old_start_date date not null,
  old_end_date date not null,
  new_start_date date not null,
  new_end_date date not null,
  old_revision bigint not null check (old_revision >= 1),
  new_revision bigint not null check (new_revision = old_revision + 1),
  actor_id uuid references app_private.profiles(user_id) on delete set null,
  accepted_at timestamptz not null default now(),
  amount_mad numeric(14,2) check (amount_mad >= 0 and amount_mad < 'Infinity'::numeric),
  notes text check (length(notes) <= 4000),
  foreign key (deadline_id, user_id) references app_private.deadlines(id, user_id) on delete restrict,
  unique (deadline_id, new_revision),
  check (old_start_date >= date '0001-01-01' and old_end_date <= date '9999-12-31' and old_end_date >= old_start_date),
  check (new_start_date >= date '0001-01-01' and new_end_date <= date '9999-12-31' and new_end_date >= new_start_date),
  check (old_end_date <> new_end_date)
);

create table app_private.reminder_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  deadline_id uuid not null,
  date_revision bigint not null check (date_revision > 0),
  local_day date not null check (local_day between date '0001-01-01' and date '9999-12-31'),
  rule_id uuid references app_private.notification_rules(id) on delete set null,
  rule_version bigint check (rule_version > 0),
  scheduled_at timestamptz not null,
  state text not null default 'pending'
    check (state in ('pending', 'leased', 'in_flight', 'accepted', 'delivered', 'failed', 'cancelled', 'uncertain', 'mixed')),
  lease_owner uuid,
  lease_until timestamptz,
  fence bigint not null default 0 check (fence >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (deadline_id, user_id) references app_private.deadlines(id, user_id) on delete restrict,
  unique (deadline_id, user_id, local_day),
  check (rule_id is null or rule_version is not null),
  check ((lease_owner is null) = (lease_until is null))
);

create table app_private.deadline_dispatch_state (
  deadline_id uuid primary key references app_private.deadlines(id) on delete restrict,
  date_revision bigint not null check (date_revision > 0),
  has_prior_handoff boolean not null default false,
  updated_at timestamptz not null default now()
);

create table app_private.device_installations (
  id uuid primary key default gen_random_uuid(),
  proof_digest bytea not null check (octet_length(proof_digest) = 32),
  user_id uuid references app_private.profiles(user_id) on delete restrict,
  -- Auth owns and deletes these sessions. Registration and dispatch check them live.
  session_id uuid,
  binding_generation bigint not null default 0 check (binding_generation >= 0),
  fcm_token text unique check (length(btrim(fcm_token)) > 0),
  permission_granted boolean not null default false,
  last_seen_at timestamptz not null default now(),
  check (session_id is null or user_id is not null),
  check (fcm_token is null or session_id is not null)
);

create table app_private.device_deliveries (
  id uuid primary key default gen_random_uuid(),
  reminder_id uuid not null references app_private.reminder_ledger(id) on delete restrict,
  installation_id uuid not null references app_private.device_installations(id) on delete restrict,
  date_revision bigint not null check (date_revision > 0),
  binding_generation bigint not null check (binding_generation >= 0),
  state text not null default 'pending'
    check (state in ('pending', 'leased', 'in_flight', 'accepted', 'delivered', 'failed', 'cancelled', 'uncertain')),
  lease_owner uuid,
  lease_until timestamptz,
  fence bigint not null default 0 check (fence >= 0),
  retry_at timestamptz,
  updated_at timestamptz not null default now(),
  unique (reminder_id, installation_id),
  check ((lease_owner is null) = (lease_until is null))
);

create table app_private.delivery_attempts (
  id uuid primary key default gen_random_uuid(),
  delivery_id uuid not null references app_private.device_deliveries(id) on delete restrict,
  attempt_number integer not null check (attempt_number > 0),
  date_revision bigint not null check (date_revision > 0),
  binding_generation bigint not null check (binding_generation >= 0),
  locale text not null check (locale in ('en', 'fr', 'ar')),
  title text not null check (length(btrim(title)) > 0),
  body text not null check (length(btrim(body)) > 0),
  state text not null default 'prepared'
    check (state in ('prepared', 'in_flight', 'accepted', 'delivered', 'failed', 'cancelled', 'uncertain')),
  prepared_at timestamptz not null default now(),
  started_at timestamptz,
  finished_at timestamptz,
  provider_code text,
  provider_id text,
  unique (delivery_id, attempt_number),
  check (started_at is null or started_at >= prepared_at),
  check (finished_at is null or finished_at >= coalesce(started_at, prepared_at))
);

create table app_private.profile_changes (
  user_id uuid primary key references app_private.profiles(user_id) on delete cascade,
  change_version bigint not null default 0 check (change_version >= 0),
  updated_at timestamptz not null default now()
);

create table app_private.audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid references app_private.profiles(user_id) on delete set null,
  action text not null check (length(btrim(action)) > 0),
  target_type text not null check (length(btrim(target_type)) > 0),
  target_id uuid not null,
  before_data jsonb check (jsonb_typeof(before_data) = 'object'),
  after_data jsonb check (jsonb_typeof(after_data) = 'object'),
  created_at timestamptz not null default now()
);

create index deadline_types_template_idx on app_private.deadline_types (template_id, sort_order, id);
create index category_assignments_template_idx on app_private.category_assignments (template_id, active, user_id);
create index category_instances_scope_idx on app_private.category_instances (assignment_id, user_id, template_id);
create index category_instances_owner_idx on app_private.category_instances (user_id, sort_order, id);
create index deadlines_instance_scope_idx on app_private.deadlines (instance_id, user_id, template_id);
create index deadlines_type_scope_idx on app_private.deadlines (type_id, template_id);
create index deadlines_owner_calendar_idx on app_private.deadlines (user_id, end_date, id);
create index deadlines_due_idx on app_private.deadlines (end_date, id) where end_date is not null;
create index renewal_history_deadline_idx on app_private.renewal_history (deadline_id, user_id);
create index renewal_history_owner_idx on app_private.renewal_history (user_id, accepted_at desc, id);
create index renewal_history_actor_idx on app_private.renewal_history (actor_id);
create index reminder_ledger_owner_idx on app_private.reminder_ledger (user_id, scheduled_at desc, id);
create index reminder_ledger_rule_idx on app_private.reminder_ledger (rule_id);
create index reminder_ledger_work_idx on app_private.reminder_ledger (scheduled_at, id)
  where state in ('pending', 'leased');
create index device_installations_owner_idx on app_private.device_installations (user_id);
create index device_installations_session_idx on app_private.device_installations (session_id);
create index device_deliveries_installation_idx on app_private.device_deliveries (installation_id);
create index device_deliveries_work_idx on app_private.device_deliveries (retry_at, id)
  where state in ('pending', 'leased');
create index audit_logs_time_idx on app_private.audit_logs (created_at desc, id);
create index audit_logs_actor_idx on app_private.audit_logs (actor_id);

-- Deferred checks let authorized mutations write a parent and its full locale
-- set in either order, without a commit exposing a partial translation set.
create function app_private.check_translation_set()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  previous_id uuid;
  next_id uuid;
  subject_id uuid;
begin
  if tg_op <> 'INSERT' then
    previous_id := (pg_catalog.to_jsonb(old) ->> tg_argv[1])::uuid;
  end if;
  if tg_op <> 'DELETE' then
    next_id := (pg_catalog.to_jsonb(new) ->> tg_argv[1])::uuid;
  end if;

  for subject_id in
    select distinct item.id
    from pg_catalog.unnest(array[previous_id, next_id]) as item(id)
    where item.id is not null
  loop
    case tg_argv[0]
      when 'template' then
        if exists (
          select from app_private.category_templates as parent
          where parent.id = subject_id and parent.status = 'published'
        ) and (
          select count(*) from app_private.template_translations
          where template_id = subject_id
        ) <> 3 then
          raise exception using errcode = '23514', message = 'Published templates require all three names';
        end if;
      when 'type' then
        if exists (
          select from app_private.deadline_types as parent
          where parent.id = subject_id and parent.status = 'published'
        ) and (
          select count(*) from app_private.type_translations
          where type_id = subject_id
        ) <> 3 then
          raise exception using errcode = '23514', message = 'Published deadline types require all three names';
        end if;
      when 'instance' then
        if exists (
          select from app_private.category_instances as parent
          where parent.id = subject_id and (case when parent.custom_name then 3 else 0 end) <> (
            select count(*) from app_private.instance_translations
            where instance_id = parent.id
          )
        ) then
          raise exception using errcode = '23514', message = 'Instances require three custom names or full inheritance';
        end if;
    end case;
  end loop;
  return null;
end;
$$;

create constraint trigger category_template_names
after insert or update of status on app_private.category_templates
deferrable initially deferred
for each row execute function app_private.check_translation_set('template', 'id');

create constraint trigger template_translation_set
after insert or update or delete on app_private.template_translations
deferrable initially deferred
for each row execute function app_private.check_translation_set('template', 'template_id');

create constraint trigger deadline_type_names
after insert or update of status on app_private.deadline_types
deferrable initially deferred
for each row execute function app_private.check_translation_set('type', 'id');

create constraint trigger type_translation_set
after insert or update or delete on app_private.type_translations
deferrable initially deferred
for each row execute function app_private.check_translation_set('type', 'type_id');

create constraint trigger category_instance_names
after insert or update of custom_name on app_private.category_instances
deferrable initially deferred
for each row execute function app_private.check_translation_set('instance', 'id');

create constraint trigger instance_translation_set
after insert or update or delete on app_private.instance_translations
deferrable initially deferred
for each row execute function app_private.check_translation_set('instance', 'instance_id');

create function app_private.keep_global_rule()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    if old.scope = 'global' then
      raise exception using errcode = '23514', message = 'The global reminder rule is required';
    end if;
    return old;
  end if;
  if old.scope = 'global' and new.scope <> 'global' then
    raise exception using errcode = '23514', message = 'The global reminder rule is required';
  end if;
  return new;
end;
$$;

create trigger protect_global_rule
before delete or update of scope on app_private.notification_rules
for each row execute function app_private.keep_global_rule();

create function app_private.keep_deadline_owner()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.user_id is distinct from old.user_id then
    raise exception using errcode = '23514', message = 'The owner of a deadline cannot change';
  end if;
  return new;
end;
$$;

create trigger protect_deadline_owner
before update of user_id on app_private.deadlines
for each row execute function app_private.keep_deadline_owner();

create function app_private.keep_reminder_key()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (new.user_id, new.deadline_id, new.local_day) is distinct from
     (old.user_id, old.deadline_id, old.local_day) then
    raise exception using errcode = '23514', message = 'The logical key of a reminder cannot change';
  end if;
  return new;
end;
$$;

create trigger protect_reminder_key
before update of user_id, deadline_id, local_day on app_private.reminder_ledger
for each row execute function app_private.keep_reminder_key();

create function app_private.check_installation_session()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.session_id is not null and not app_private.managed_session_matches(new.user_id, new.session_id) then
    raise exception using errcode = '23514', message = 'An installation requires a live session for its owner';
  end if;
  return new;
end;
$$;

create trigger require_installation_session_owner
before insert or update of user_id, session_id, binding_generation on app_private.device_installations
for each row execute function app_private.check_installation_session();

create function app_private.check_delivery_binding()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  installation_owner uuid;
begin
  if tg_op = 'UPDATE' then
    if (new.reminder_id, new.installation_id) is distinct from (old.reminder_id, old.installation_id) then
      raise exception using errcode = '23514', message = 'The logical key of a delivery cannot change';
    end if;
    if new.binding_generation = old.binding_generation then
      return new;
    end if;
    if old.state in ('in_flight', 'accepted', 'delivered', 'uncertain') then
      raise exception using errcode = '23514', message = 'An attempted handoff cannot change its binding';
    end if;
  end if;

  select i.user_id into installation_owner
  from app_private.device_installations i
  where i.id = new.installation_id and i.binding_generation = new.binding_generation
  for share;

  if installation_owner is null or not exists (
    select from app_private.reminder_ledger as r
    where r.id = new.reminder_id and r.user_id = installation_owner
  ) then
    raise exception using errcode = '23514', message = 'A delivery requires the reminder owner''s current installation binding';
  end if;
  return new;
end;
$$;

create trigger require_delivery_binding
before insert or update of reminder_id, installation_id, binding_generation on app_private.device_deliveries
for each row execute function app_private.check_delivery_binding();

create function app_private.keep_attempt_delivery()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.delivery_id is distinct from old.delivery_id then
    raise exception using errcode = '23514', message = 'A delivery attempt cannot change its delivery';
  end if;
  return new;
end;
$$;

create trigger protect_attempt_delivery
before update of delivery_id on app_private.delivery_attempts
for each row execute function app_private.keep_attempt_delivery();

alter function app_private.check_translation_set() owner to smart_deadline_owner;
alter function app_private.keep_global_rule() owner to smart_deadline_owner;
alter function app_private.keep_deadline_owner() owner to smart_deadline_owner;
alter function app_private.keep_reminder_key() owner to smart_deadline_owner;
alter function app_private.check_installation_session() owner to smart_deadline_owner;
alter function app_private.check_delivery_binding() owner to smart_deadline_owner;
alter function app_private.keep_attempt_delivery() owner to smart_deadline_owner;
revoke all on function
  app_private.check_translation_set(), app_private.keep_global_rule(),
  app_private.keep_deadline_owner(), app_private.keep_reminder_key(),
  app_private.check_installation_session(), app_private.check_delivery_binding(), app_private.keep_attempt_delivery()
  from public, anon, authenticated, service_role;

do $$
declare
  relation text;
begin
  for relation in
    select tablename from pg_catalog.pg_tables where schemaname = 'app_private'
  loop
    execute pg_catalog.format('alter table app_private.%I enable row level security', relation);
    execute pg_catalog.format('alter table app_private.%I owner to smart_deadline_owner', relation);
  end loop;
end;
$$;

revoke all on all tables in schema app_private from public, anon, authenticated, service_role;
