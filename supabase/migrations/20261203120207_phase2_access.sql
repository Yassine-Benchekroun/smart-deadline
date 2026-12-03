begin;

-- Managed Auth schema grants are not delegable on all Supabase projects.
-- These two adapters expose request claims without giving the app owner access to auth tables.
create function app_private.request_user_id()
returns uuid
language sql stable security definer
set search_path = ''
as $$ select auth.uid(); $$;

create function app_private.request_claims()
returns jsonb
language sql stable security definer
set search_path = ''
as $$ select auth.jwt(); $$;

revoke all on function app_private.request_user_id(), app_private.request_claims()
  from public, anon, authenticated, service_role;
grant execute on function app_private.request_user_id(), app_private.request_claims() to smart_deadline_owner;
grant execute on function app_private.request_user_id() to authenticated;

set local role smart_deadline_owner;
alter default privileges revoke execute on functions from public;
revoke all on schema api, app_private from public, anon, authenticated, service_role;
grant usage on schema api, app_private to authenticated;

-- Use current managed session and role records. A stored role alone never grants admin access.
create function app_private.caller_role()
returns text
language sql stable security definer
set search_path = ''
as $$
  select r.role
  from app_private.profiles p
  join app_private.user_roles r using (user_id)
  where p.user_id = app_private.request_user_id()
    and p.status = 'active'
    and (app_private.request_claims() -> 'is_anonymous') is distinct from 'true'::jsonb
    and app_private.managed_session_matches(p.user_id, case
      when (app_private.request_claims() ->> 'session_id') ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      then (app_private.request_claims() ->> 'session_id')::uuid
    end)
    and (r.role = 'user' or (app_private.request_claims() ->> 'aal') = 'aal2');
$$;

create function app_private.require_actor()
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  actor uuid := app_private.request_user_id();
begin
  perform 1
    from app_private.profiles p
    join app_private.user_roles r using (user_id)
    where p.user_id = actor
    for share of p, r;

  if app_private.caller_role() is null then
    raise exception using errcode = '42501', message = 'Active application session required';
  end if;
  return actor;
end;
$$;

create function app_private.require_admin()
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
begin
  if app_private.caller_role() is distinct from 'admin' then
    raise exception using errcode = '42501', message = 'Verified administrator required';
  end if;
  return actor;
end;
$$;

create function app_private.has_assignment(p_template_id uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app_private.caller_role() = 'user'
    and exists (
      select 1
      from app_private.category_assignments a
      where a.user_id = app_private.request_user_id() and a.template_id = p_template_id and a.active
    );
$$;

grant execute on function app_private.caller_role(), app_private.has_assignment(uuid) to authenticated;

create policy profiles_read on app_private.profiles for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or ((select app_private.caller_role()) = 'user' and user_id = (select app_private.request_user_id())));

create policy roles_read on app_private.user_roles for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or ((select app_private.caller_role()) = 'user' and user_id = (select app_private.request_user_id())));

create policy templates_read on app_private.category_templates for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or (status = 'published' and app_private.has_assignment(id)));

create policy types_read on app_private.deadline_types for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or (status = 'published' and exists (
      select 1 from app_private.category_templates t where t.id = template_id
    )));

create policy assignments_read on app_private.category_assignments for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or (user_id = (select app_private.request_user_id()) and active and exists (
      select 1 from app_private.category_templates t where t.id = template_id
    )));

create policy instances_read on app_private.category_instances for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or (user_id = (select app_private.request_user_id()) and active and exists (
      select 1 from app_private.category_assignments a where a.id = assignment_id
    )));

create policy template_names_read on app_private.template_translations for select to authenticated
  using (exists (select 1 from app_private.category_templates t where t.id = template_id));

create policy type_names_read on app_private.type_translations for select to authenticated
  using (exists (select 1 from app_private.deadline_types t where t.id = type_id));

create policy instance_names_read on app_private.instance_translations for select to authenticated
  using (exists (select 1 from app_private.category_instances i where i.id = instance_id));

create policy deadlines_read on app_private.deadlines for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or (user_id = (select app_private.request_user_id())
      and exists (select 1 from app_private.category_instances i where i.id = instance_id)
      and exists (select 1 from app_private.deadline_types t where t.id = type_id)));

create policy rules_read on app_private.notification_rules for select to authenticated
  using ((select app_private.caller_role()) = 'admin');

create policy renewals_read on app_private.renewal_history for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or ((select app_private.caller_role()) = 'user' and user_id = (select app_private.request_user_id())));

create policy reminders_read on app_private.reminder_ledger for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or ((select app_private.caller_role()) = 'user' and user_id = (select app_private.request_user_id())));

create policy deliveries_read on app_private.device_deliveries for select to authenticated
  using (exists (select 1 from app_private.reminder_ledger r where r.id = reminder_id));

create policy attempts_read on app_private.delivery_attempts for select to authenticated
  using (exists (select 1 from app_private.device_deliveries d where d.id = delivery_id));

create policy installations_read on app_private.device_installations for select to authenticated
  using ((select app_private.caller_role()) = 'admin'
    or ((select app_private.caller_role()) = 'user' and user_id = (select app_private.request_user_id())));

create policy audit_read on app_private.audit_logs for select to authenticated
  using ((select app_private.caller_role()) = 'admin');

-- All API table access is read-only and inherits the underlying row policies.
grant select on app_private.profiles, app_private.user_roles,
  app_private.category_templates, app_private.deadline_types, app_private.category_assignments,
  app_private.category_instances, app_private.template_translations, app_private.type_translations,
  app_private.instance_translations, app_private.deadlines, app_private.notification_rules,
  app_private.renewal_history, app_private.audit_logs to authenticated;
grant select (id, user_id, deadline_id, date_revision, local_day, scheduled_at, state, created_at, updated_at)
  on app_private.reminder_ledger to authenticated;
grant select (id, reminder_id) on app_private.device_deliveries to authenticated;
grant select (id, delivery_id, attempt_number, date_revision, locale, title, body, state,
              prepared_at, started_at, finished_at)
  on app_private.delivery_attempts to authenticated;
grant select (id, user_id, permission_granted, last_seen_at)
  on app_private.device_installations to authenticated;

create view api.profiles with (security_invoker = true) as
  select p.user_id, p.status, p.language, p.display_name, p.created_at, p.updated_at, r.role
  from app_private.profiles p join app_private.user_roles r using (user_id);
create view api.category_templates with (security_invoker = true) as
  select id, status, icon, sort_order from app_private.category_templates;
create view api.deadline_types with (security_invoker = true) as
  select id, template_id, status, icon, sort_order from app_private.deadline_types;
create view api.category_assignments with (security_invoker = true) as
  select id, user_id, template_id, active from app_private.category_assignments;
create view api.category_instances with (security_invoker = true) as
  select id, assignment_id, user_id, template_id, active, sort_order, custom_name
  from app_private.category_instances;
create view api.template_translations with (security_invoker = true) as
  select template_id, locale, name from app_private.template_translations;
create view api.type_translations with (security_invoker = true) as
  select type_id, locale, name from app_private.type_translations;
create view api.instance_translations with (security_invoker = true) as
  select instance_id, locale, name from app_private.instance_translations;
create view api.deadlines with (security_invoker = true) as
  select id, user_id, template_id, instance_id, type_id, start_date, end_date,
    date_revision, write_version, amount_mad, notes, created_at, updated_at, renewed_at
  from app_private.deadlines;
create view api.notification_rules with (security_invoker = true) as
  select id, scope, template_id, type_id, lead_days, local_minute, repeat_daily,
    overdue_days, priority, version
  from app_private.notification_rules;
create view api.renewal_history with (security_invoker = true) as
  select id, user_id, deadline_id, old_start_date, old_end_date, new_start_date, new_end_date,
    old_revision, new_revision, actor_id, accepted_at, amount_mad, notes
  from app_private.renewal_history;
create view api.notification_history with (security_invoker = true) as
  select id, user_id, deadline_id, date_revision, local_day, scheduled_at, state, created_at, updated_at
  from app_private.reminder_ledger;
create view api.notification_attempts with (security_invoker = true) as
  select a.id, d.reminder_id, a.attempt_number, a.date_revision, a.locale, a.title, a.body,
    a.state, a.prepared_at, a.started_at, a.finished_at
  from app_private.delivery_attempts a join app_private.device_deliveries d on d.id = a.delivery_id;
create view api.device_installations with (security_invoker = true) as
  select id, user_id, permission_granted, last_seen_at from app_private.device_installations;
create view api.audit_logs with (security_invoker = true) as
  select id, actor_id, action, target_type, target_id, before_data, after_data, created_at
  from app_private.audit_logs;

grant select on api.profiles, api.category_templates, api.deadline_types, api.category_assignments,
  api.category_instances, api.template_translations, api.type_translations, api.instance_translations,
  api.deadlines, api.notification_rules, api.renewal_history, api.notification_history,
  api.notification_attempts, api.device_installations, api.audit_logs to authenticated;

create function app_private.mark_changed(p_user_id uuid)
returns void
language sql
set search_path = ''
as $$
  insert into app_private.profile_changes as c (user_id, change_version, updated_at)
    values (p_user_id, 1, pg_catalog.clock_timestamp())
  on conflict (user_id) do update
    set change_version = c.change_version + 1, updated_at = excluded.updated_at;
$$;

create function app_private.casablanca_date(p_instant timestamptz)
returns date
language sql stable strict
set search_path = ''
as $$
  select (p_instant at time zone 'Africa/Casablanca')::date;
$$;

-- The shared catalog gate prevents changes to the relationship while a deadline is being written.
create function app_private.lock_deadline(p_deadline_id uuid)
returns app_private.deadlines
language plpgsql
set search_path = ''
as $$
declare
  actor uuid;
  item app_private.deadlines;
begin
  perform pg_catalog.pg_advisory_xact_lock_shared(pg_catalog.hashtextextended('smartdeadline.catalog', 0));
  actor := app_private.require_actor();

  select d.* into item
  from app_private.deadlines d
  join app_private.profiles p on p.user_id = d.user_id
  join app_private.category_instances i on i.id = d.instance_id
  join app_private.category_assignments a on a.id = i.assignment_id
  join app_private.category_templates t on t.id = d.template_id
  join app_private.deadline_types typ on typ.id = d.type_id
  where d.id = p_deadline_id and p.status = 'active'
    and i.active and a.active and t.status = 'published' and typ.status = 'published'
    and (d.user_id = actor or app_private.caller_role() = 'admin')
  for update of d for share of p;

  if not found then
    raise exception using errcode = '42501', message = 'Deadline is unavailable';
  end if;
  return item;
end;
$$;

-- The caller owns the deadline write lock or the exclusive catalog gate.
create function app_private.cancel_pending_reminders(p_deadline_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  cancelled_at timestamptz := pg_catalog.clock_timestamp();
begin
  update app_private.delivery_attempts a
    set state = 'cancelled', finished_at = cancelled_at
  from app_private.device_deliveries d
  join app_private.reminder_ledger r on r.id = d.reminder_id
  join app_private.deadlines deadline on deadline.id = r.deadline_id
  where r.deadline_id = p_deadline_id and a.delivery_id = d.id
    and a.date_revision = deadline.date_revision
    and a.state = 'prepared' and a.started_at is null and d.state in ('pending', 'leased');

  update app_private.device_deliveries d
    set state = 'cancelled', lease_owner = null, lease_until = null,
        fence = d.fence + 1, retry_at = null, updated_at = cancelled_at
  from app_private.reminder_ledger r
  join app_private.deadlines deadline on deadline.id = r.deadline_id
  where r.deadline_id = p_deadline_id and d.reminder_id = r.id
    and d.date_revision = deadline.date_revision and d.state in ('pending', 'leased');

  update app_private.reminder_ledger r
    set state = 'cancelled', lease_owner = null, lease_until = null,
        fence = r.fence + 1, updated_at = cancelled_at
  from app_private.deadlines deadline
  where r.deadline_id = p_deadline_id and deadline.id = r.deadline_id
    and r.date_revision = deadline.date_revision and r.state in ('pending', 'leased');
end;
$$;

-- The optional clock is private and has no client EXECUTE grant.
create function app_private.write_deadline_date(
  p_deadline_id uuid, p_expected_revision bigint, p_end_date date, p_clock timestamptz
)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  before_row app_private.deadlines;
  after_row app_private.deadlines;
  accepted timestamptz;
  business_day date;
begin
  before_row := app_private.lock_deadline(p_deadline_id);
  if p_end_date is null or p_end_date not between date '0001-01-01' and date '9999-12-31' then
    raise exception using errcode = '22023', message = 'A finite end date is required';
  end if;
  if p_end_date = before_row.end_date then
    return pg_catalog.to_jsonb(before_row);
  end if;
  if p_expected_revision is distinct from before_row.date_revision then
    raise exception using errcode = '40001', message = 'Deadline revision changed';
  end if;

  accepted := coalesce(p_clock, pg_catalog.clock_timestamp());
  business_day := app_private.casablanca_date(accepted);
  if p_end_date < business_day then
    raise exception using errcode = '22023', message = 'End date cannot precede the Casablanca acceptance date';
  end if;

  perform app_private.cancel_pending_reminders(before_row.id);
  delete from app_private.deadline_dispatch_state where deadline_id = before_row.id;
  update app_private.deadlines
    set start_date = business_day, end_date = p_end_date,
        date_revision = before_row.date_revision + 1, write_version = before_row.write_version + 1,
        updated_at = accepted, renewed_at = case when before_row.end_date is not null then accepted end
    where id = before_row.id
    returning * into after_row;

  if before_row.end_date is not null then
    insert into app_private.renewal_history
      (user_id, deadline_id, old_start_date, old_end_date, new_start_date, new_end_date,
       old_revision, new_revision, actor_id, accepted_at, amount_mad, notes)
    values
      (before_row.user_id, before_row.id, before_row.start_date, before_row.end_date,
       after_row.start_date, after_row.end_date, before_row.date_revision, after_row.date_revision,
       app_private.request_user_id(), accepted, before_row.amount_mad, before_row.notes);
  end if;

  if app_private.caller_role() = 'admin' then
    insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
    values (app_private.request_user_id(), 'deadline_date_saved', 'deadline', before_row.id,
      pg_catalog.jsonb_build_object('start_date', before_row.start_date, 'end_date', before_row.end_date,
                                   'date_revision', before_row.date_revision),
      pg_catalog.jsonb_build_object('start_date', after_row.start_date, 'end_date', after_row.end_date,
                                   'date_revision', after_row.date_revision));
  end if;
  perform app_private.mark_changed(after_row.user_id);
  return pg_catalog.to_jsonb(after_row);
end;
$$;

create function app_private.set_deadline_end_date(p_deadline_id uuid, p_expected_revision bigint, p_end_date date)
returns jsonb
language sql security definer
set search_path = ''
as $$
  select app_private.write_deadline_date(p_deadline_id, p_expected_revision, p_end_date, null);
$$;

create function app_private.update_deadline_details(
  p_deadline_id uuid, p_expected_version bigint, p_amount_mad numeric, p_notes text
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  before_row app_private.deadlines;
  after_row app_private.deadlines;
begin
  before_row := app_private.lock_deadline(p_deadline_id);
  if p_expected_version is distinct from before_row.write_version then
    raise exception using errcode = '40001', message = 'Deadline write version changed';
  end if;
  if p_amount_mad is not null and
      (p_amount_mad not between 0 and 999999999999.99 or p_amount_mad <> pg_catalog.trunc(p_amount_mad, 2)) then
    raise exception using errcode = '22023', message = 'Amount must be a valid nonnegative MAD value';
  end if;
  if pg_catalog.char_length(p_notes) > 4000 then
    raise exception using errcode = '22023', message = 'Notes exceed the allowed length';
  end if;
  if p_amount_mad is not distinct from before_row.amount_mad and p_notes is not distinct from before_row.notes then
    return pg_catalog.to_jsonb(before_row);
  end if;

  update app_private.deadlines
    set amount_mad = p_amount_mad, notes = p_notes, write_version = before_row.write_version + 1,
        updated_at = pg_catalog.clock_timestamp()
    where id = before_row.id
    returning * into after_row;

  if app_private.caller_role() = 'admin' then
    insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
    values (app_private.request_user_id(), 'deadline_details_saved', 'deadline', before_row.id,
      pg_catalog.jsonb_build_object('write_version', before_row.write_version),
      pg_catalog.jsonb_build_object('write_version', after_row.write_version,
        'amount_changed', before_row.amount_mad is distinct from after_row.amount_mad,
        'notes_changed', before_row.notes is distinct from after_row.notes));
  end if;
  perform app_private.mark_changed(after_row.user_id);
  return pg_catalog.to_jsonb(after_row);
end;
$$;

create function app_private.set_language(p_language text)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.request_user_id();
begin
  if p_language is null or p_language not in ('en', 'fr', 'ar') then
    raise exception using errcode = '22023', message = 'Unsupported language';
  end if;

  -- Take the write lock first so concurrent changes to the same language need no lock upgrade.
  perform 1 from app_private.profiles p where p.user_id = actor for no key update;
  perform app_private.require_actor();
  update app_private.profiles
    set language = p_language, updated_at = pg_catalog.clock_timestamp()
    where user_id = actor and language is distinct from p_language;
  if found then
    perform app_private.mark_changed(actor);
  end if;
  return p_language;
end;
$$;

create function api.set_deadline_end_date(p_deadline_id uuid, p_expected_revision bigint, p_end_date date)
returns jsonb
language sql
set search_path = ''
as $$
  select app_private.set_deadline_end_date(p_deadline_id, p_expected_revision, p_end_date);
$$;

create function api.update_deadline_details(
  p_deadline_id uuid, p_expected_version bigint, p_amount_mad numeric, p_notes text
)
returns jsonb
language sql
set search_path = ''
as $$
  select app_private.update_deadline_details(p_deadline_id, p_expected_version, p_amount_mad, p_notes);
$$;

create function api.set_language(p_language text)
returns text
language sql
set search_path = ''
as $$
  select app_private.set_language(p_language);
$$;

grant execute on function
  app_private.set_deadline_end_date(uuid, bigint, date), api.set_deadline_end_date(uuid, bigint, date),
  app_private.update_deadline_details(uuid, bigint, numeric, text), api.update_deadline_details(uuid, bigint, numeric, text),
  app_private.set_language(text), api.set_language(text)
to authenticated;

commit;
