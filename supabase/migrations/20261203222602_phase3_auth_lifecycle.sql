begin;

-- These adapters expose narrow facts from managed Auth to the application owner.
create function app_private.current_session_started_at()
returns timestamptz
language sql stable security definer
set search_path = ''
as $$
  select s.created_at
  from auth.sessions s
  where s.user_id = auth.uid()
    and s.id = case
      when (auth.jwt() ->> 'session_id') ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      then (auth.jwt() ->> 'session_id')::uuid
    end
    and (auth.jwt() -> 'is_anonymous') is distinct from 'true'::jsonb
    and (s.not_after is null or s.not_after > pg_catalog.statement_timestamp());
$$;

create function app_private.managed_password_ready(p_user_id uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from auth.users u
    where u.id = p_user_id and u.email_confirmed_at is not null
      and u.email is not null and nullif(u.encrypted_password, '') is not null
      and u.deleted_at is null
  );
$$;

create function app_private.managed_invite_id(p_email text, p_not_before timestamptz)
returns uuid
language sql stable security definer
set search_path = ''
as $$
  select case when count(*) = 1 then (array_agg(u.id))[1] end
  from auth.users u
  where pg_catalog.lower(u.email) = p_email
    and u.invited_at >= p_not_before and u.deleted_at is null;
$$;

create function app_private.managed_email(p_user_id uuid)
returns text
language sql stable security definer
set search_path = ''
as $$
  select u.email from auth.users u where u.id = p_user_id and u.deleted_at is null;
$$;

create function app_private.managed_confirmed_email_exists(p_email text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from auth.users u where pg_catalog.lower(u.email) = p_email
      and u.email_confirmed_at is not null and u.deleted_at is null
  );
$$;

revoke all on function app_private.current_session_started_at(),
  app_private.managed_password_ready(uuid), app_private.managed_invite_id(text, timestamptz),
  app_private.managed_email(uuid), app_private.managed_confirmed_email_exists(text)
from public, anon, authenticated, service_role;
grant execute on function app_private.current_session_started_at(),
  app_private.managed_password_ready(uuid), app_private.managed_invite_id(text, timestamptz),
  app_private.managed_email(uuid), app_private.managed_confirmed_email_exists(text)
to smart_deadline_owner;

set local role smart_deadline_owner;

alter table app_private.profiles
  add column sessions_valid_after timestamptz not null default '-infinity'::timestamptz;
-- Phase 2 granted table-level SELECT to its safe view. Keep the cutoff private.
revoke select on app_private.profiles from authenticated;
grant select (user_id, status, language, display_name, created_at, updated_at)
  on app_private.profiles to authenticated;

create function app_private.password_authenticated()
returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(
    (app_private.request_claims() -> 'amr') @> '[{"method":"password"}]'::jsonb, false
  );
$$;

create or replace function app_private.caller_role()
returns text
language sql stable security definer
set search_path = ''
as $$
  select r.role
  from app_private.profiles p join app_private.user_roles r using (user_id)
  where p.user_id = app_private.request_user_id()
    and p.status = 'active'
    and (select app_private.current_session_started_at()) > p.sessions_valid_after
    and (select app_private.password_authenticated())
    and (r.role = 'user' or (app_private.request_claims() ->> 'aal') = 'aal2');
$$;

create function app_private.register_managed_profile()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into app_private.profiles (user_id)
    values (new.id) on conflict (user_id) do nothing;
  insert into app_private.user_roles (user_id, role)
    values (new.id, 'user') on conflict (user_id) do nothing;
  return new;
end;
$$;

reset role;
create trigger smart_deadline_auth_user_created
after insert on auth.users
for each row execute function app_private.register_managed_profile();

insert into app_private.profiles (user_id)
  select id from auth.users where deleted_at is null
  on conflict (user_id) do nothing;
insert into app_private.user_roles (user_id, role)
  select user_id, 'user' from app_private.profiles
  on conflict (user_id) do nothing;

set local role smart_deadline_owner;

create table app_private.owner_admin_bootstrap (
  singleton boolean primary key default true check (singleton),
  completed_at timestamptz not null default clock_timestamp()
);
alter table app_private.owner_admin_bootstrap enable row level security;

create function app_private.bootstrap_first_admin(p_user_id uuid, p_language text)
returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('smartdeadline.catalog', 0));
  if p_language is null or p_language not in ('en', 'fr', 'ar') then
    raise exception using errcode = '22023', message = 'Unsupported language';
  end if;
  if exists (select 1 from app_private.owner_admin_bootstrap)
     or exists (select 1 from app_private.user_roles where role = 'admin') then
    raise exception using errcode = '55000', message = 'First administrator bootstrap is closed';
  end if;
  if not app_private.managed_password_ready(p_user_id) or not exists (
    select 1 from app_private.profiles p join app_private.user_roles r using (user_id)
      where p.user_id = p_user_id and p.status = 'active' and r.role = 'user'
  ) then
    raise exception using errcode = '22023', message = 'Select an onboarded regular email/password identity';
  end if;

  insert into app_private.owner_admin_bootstrap default values;
  update app_private.profiles
    set status = 'active', language = p_language, sessions_valid_after = pg_catalog.clock_timestamp(),
        updated_at = pg_catalog.clock_timestamp()
    where user_id = p_user_id;
  update app_private.user_roles set role = 'admin' where user_id = p_user_id;
  insert into app_private.audit_logs (action, target_type, target_id, after_data)
    values ('owner_bootstrap', 'profile', p_user_id, '{"role":"admin","status":"active"}');
  perform app_private.mark_changed(p_user_id);
end;
$$;
grant execute on function app_private.bootstrap_first_admin(uuid, text) to postgres;

create function app_private.auth_state()
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'user_id', p.user_id, 'status', p.status, 'role', r.role, 'language', p.language,
    'needs_password', not app_private.password_authenticated(),
    'needs_mfa', r.role = 'admin' and p.status = 'active'
      and (app_private.request_claims() ->> 'aal') is distinct from 'aal2'
  )
  from app_private.profiles p join app_private.user_roles r using (user_id)
  cross join lateral (select app_private.current_session_started_at() as started_at) s
  where p.user_id = app_private.request_user_id() and s.started_at is not null
    and (p.status in ('deactivated', 'deleting') or s.started_at > p.sessions_valid_after);
$$;

create function app_private.complete_onboarding(p_language text)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.request_user_id();
  account app_private.profiles;
  started_at timestamptz := app_private.current_session_started_at();
begin
  if p_language is null or p_language not in ('en', 'fr', 'ar') then
    raise exception using errcode = '22023', message = 'Unsupported language';
  end if;
  select p.* into account from app_private.profiles p
    join app_private.user_roles r using (user_id)
    where p.user_id = actor and r.role = 'user'
    for update of p;
  if not found or started_at is null or started_at <= account.sessions_valid_after
      or account.status not in ('pending', 'active')
      or not app_private.password_authenticated()
      or not app_private.managed_password_ready(actor) then
    raise exception using errcode = '42501', message = 'Complete email verification and sign in with your password first';
  end if;
  if account.status = 'pending' then
    update app_private.profiles
      set status = 'active', language = p_language, updated_at = pg_catalog.clock_timestamp()
      where user_id = actor;
    insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
      values (actor, 'onboarding_completed', 'profile', actor,
              '{"status":"pending"}', '{"status":"active"}');
    perform app_private.mark_changed(actor);
  end if;
  return app_private.auth_state();
end;
$$;

create function app_private.search_accounts(p_query text, p_limit integer)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  term text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_query, '')));
begin
  perform app_private.require_admin();
  if p_limit is null or p_limit not between 1 and 100 or pg_catalog.char_length(term) > 254 then
    raise exception using errcode = '22023', message = 'Invalid account search';
  end if;
  return coalesce((
    select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(result))
    from (
      select p.user_id, p.status, p.display_name, p.language, r.role,
             app_private.managed_email(p.user_id) as email
      from app_private.profiles p join app_private.user_roles r using (user_id)
      where term = '' or pg_catalog.strpos(pg_catalog.lower(p.display_name), term) > 0
        or pg_catalog.strpos(pg_catalog.lower(app_private.managed_email(p.user_id)), term) > 0
        or p.user_id::text = term
      order by p.created_at desc, p.user_id limit p_limit
    ) result
  ), '[]'::jsonb);
end;
$$;

create function app_private.update_account_name(p_user_id uuid, p_display_name text)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid;
  target app_private.profiles;
  display text := nullif(pg_catalog.btrim(p_display_name), '');
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('smartdeadline.catalog', 0));
  actor := app_private.require_actor();
  if actor is distinct from p_user_id and app_private.caller_role() is distinct from 'admin' then
    raise exception using errcode = '42501', message = 'Account is not editable';
  end if;
  if pg_catalog.char_length(display) > 200 then
    raise exception using errcode = '22023', message = 'Display name is too long';
  end if;
  select * into target from app_private.profiles where user_id = p_user_id for update;
  if not found or target.status = 'deleting' then
    raise exception using errcode = '42501', message = 'Account is not editable';
  end if;
  if target.display_name is distinct from display then
    update app_private.profiles set display_name = display, updated_at = pg_catalog.clock_timestamp()
      where user_id = p_user_id;
    insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
      values (actor, 'account_name_changed', 'profile', p_user_id,
              pg_catalog.jsonb_build_object('has_display_name', target.display_name is not null),
              pg_catalog.jsonb_build_object('has_display_name', display is not null));
    perform app_private.mark_changed(p_user_id);
  end if;
  return pg_catalog.jsonb_build_object('user_id', p_user_id, 'display_name', display);
end;
$$;

create table app_private.account_operations (
  id uuid primary key,
  action text not null check (action in ('invite', 'deactivate', 'activate', 'delete')),
  actor_id uuid references app_private.profiles(user_id) on delete set null,
  target_user_id uuid,
  email text,
  state text not null default 'pending' check (state in ('pending', 'running', 'done')),
  claim_id uuid,
  lease_expires_at timestamptz,
  attempts integer not null default 0 check (attempts >= 0),
  created_at timestamptz not null default clock_timestamp(),
  completed_at timestamptz,
  check (
    (state = 'running' and claim_id is not null and lease_expires_at is not null)
    or (state <> 'running' and claim_id is null and lease_expires_at is null)
  ),
  check ((state = 'done') = (completed_at is not null)),
  check (action = 'invite' or email is null),
  check (action <> 'invite' or state = 'done' or email is not null),
  check (action = 'invite' or state = 'done' or target_user_id is not null)
);
alter table app_private.account_operations enable row level security;
create unique index account_operations_open_target
  on app_private.account_operations (target_user_id) where state <> 'done' and target_user_id is not null;
create unique index account_operations_open_invite
  on app_private.account_operations (email) where state <> 'done' and email is not null;
create index account_operations_actor on app_private.account_operations (actor_id, created_at desc);
create index account_operations_queue on app_private.account_operations (created_at desc)
  where state <> 'done';

create policy account_operations_read on app_private.account_operations for select to authenticated
  using ((select app_private.caller_role()) = 'admin');
grant select (id, action, target_user_id, email, state, attempts, created_at, completed_at)
  on app_private.account_operations to authenticated;
create view api.account_actions with (security_invoker = true) as
select id, action, target_user_id, email, state, attempts, created_at, completed_at
from app_private.account_operations where state <> 'done';
grant select on api.account_actions to authenticated;

create function app_private.account_operation_payload(p_operation app_private.account_operations)
returns jsonb
language sql immutable strict
set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'id', p_operation.id, 'action', p_operation.action, 'target_user_id', p_operation.target_user_id,
    'email', p_operation.email, 'state', case when p_operation.state = 'done' then 'completed' else p_operation.state end
  );
$$;

create function app_private.disable_account_access(p_user_id uuid, p_status text)
returns void
language plpgsql
set search_path = ''
as $$
begin
  update app_private.profiles
    set status = p_status, sessions_valid_after = pg_catalog.clock_timestamp(),
        updated_at = pg_catalog.clock_timestamp()
    where user_id = p_user_id;
  perform app_private.cancel_pending_reminders(d.id)
    from app_private.deadlines d where d.user_id = p_user_id;
  update app_private.device_installations
    set user_id = null, session_id = null, fcm_token = null, permission_granted = false,
        binding_generation = binding_generation + 1, last_seen_at = pg_catalog.clock_timestamp()
    where user_id = p_user_id;
  perform app_private.mark_changed(p_user_id);
end;
$$;

create function app_private.begin_account_action(
  p_action text, p_request_id uuid, p_user_id uuid default null, p_email text default null
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid;
  actor_role text;
  target app_private.profiles;
  operation app_private.account_operations;
  normalized_email text := pg_catalog.lower(nullif(pg_catalog.btrim(p_email), ''));
  change_status text;
begin
  if p_request_id is null or p_action is null
     or p_action not in ('invite', 'deactivate', 'activate', 'delete', 'retry') then
    raise exception using errcode = '22023', message = 'Unknown account action';
  end if;
  if (p_action = 'invite' and (p_user_id is not null or normalized_email is null
        or pg_catalog.char_length(normalized_email) > 254
        or normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'))
     or (p_action in ('deactivate', 'activate', 'delete') and (p_user_id is null or p_email is not null))
     or (p_action = 'retry' and (p_user_id is not null or p_email is not null)) then
    raise exception using errcode = '22023', message = 'Invalid account action target';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('smartdeadline.catalog', 0));
  actor := app_private.require_actor();
  actor_role := app_private.caller_role();
  if actor_role is distinct from 'admin' then
    if p_action <> 'delete' or p_user_id is distinct from actor then
      raise exception using errcode = '42501', message = 'Verified administrator required';
    end if;
  end if;
  if p_action = 'delete' and p_user_id = actor
     and app_private.current_session_started_at() <= pg_catalog.clock_timestamp() - interval '5 minutes' then
    raise exception using errcode = '42501', message = 'Sign in again to confirm account deletion';
  end if;

  select * into operation from app_private.account_operations where id = p_request_id for update;
  if found then
    if p_action = 'retry' then
      return app_private.account_operation_payload(operation);
    end if;
    if operation.actor_id is distinct from actor or operation.action is distinct from p_action
       or (p_action <> 'invite' and operation.target_user_id is not null
           and operation.target_user_id is distinct from p_user_id)
       or (operation.state <> 'done' and operation.email is distinct from normalized_email) then
      raise exception using errcode = '22023', message = 'Account action identifier is already in use';
    end if;
    return app_private.account_operation_payload(operation);
  end if;
  if p_action = 'retry' then
    raise exception using errcode = 'P0002', message = 'Account action not found';
  end if;

  if p_action = 'invite' then
    if app_private.managed_confirmed_email_exists(normalized_email) then
      raise exception using errcode = 'PT409', message = 'An existing account already uses that email';
    end if;
    if (
      select count(*) from app_private.account_operations
      where actor_id = actor and action = 'invite'
        and created_at >= pg_catalog.clock_timestamp() - interval '15 minutes'
    ) >= 10 then
      raise exception using errcode = 'PT429', message = 'Invite rate limit reached';
    end if;
    if exists (
      select 1 from app_private.account_operations
      where action = 'invite' and email = normalized_email and state <> 'done'
    ) then
      raise exception using errcode = '55000', message = 'Retry the pending invitation';
    end if;
  else
    select * into target from app_private.profiles where user_id = p_user_id for update;
    if not found or target.status = 'deleting'
       or (p_action = 'activate' and target.status <> 'deactivated') then
      raise exception using errcode = '55000', message = 'Account action is unavailable';
    end if;
    if exists (
      select 1 from app_private.account_operations
      where state <> 'done' and (
        target_user_id = p_user_id or
        (action = 'invite' and email = pg_catalog.lower(app_private.managed_email(p_user_id)))
      )
    ) then
      raise exception using errcode = '55000', message = 'Complete the pending account action first';
    end if;

    if p_action in ('deactivate', 'delete') and target.status = 'active'
       and exists (select 1 from app_private.user_roles where user_id = p_user_id and role = 'admin')
       and not exists (
         select 1 from app_private.user_roles r join app_private.profiles p using (user_id)
         where r.user_id <> p_user_id and r.role = 'admin' and p.status = 'active'
       ) then
      raise exception using errcode = '55000', message = 'The last active administrator must remain active';
    end if;

    change_status := case p_action
      when 'deactivate' then 'deactivated'
      when 'delete' then 'deleting'
      else target.status
    end;
    if p_action in ('deactivate', 'delete') then
      perform app_private.disable_account_access(p_user_id, change_status);
    end if;
  end if;

  insert into app_private.account_operations (id, action, actor_id, target_user_id, email)
    values (p_request_id, p_action, actor, p_user_id, normalized_email) returning * into operation;
  insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
    values (actor, 'account_action_started', case when p_user_id is null then 'account_action' else 'profile' end,
            coalesce(p_user_id, p_request_id),
            case when p_user_id is not null then pg_catalog.jsonb_build_object('status', target.status) end,
            pg_catalog.jsonb_build_object('action', p_action, 'status', change_status));
  return app_private.account_operation_payload(operation);
end;
$$;

create function app_private.purge_deleting_profile(p_user_id uuid, p_action_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
begin
  -- A retry after the application data was erased only needs the managed Auth call.
  perform 1 from app_private.profiles p where p.user_id = p_user_id and p.status = 'deleting' for update;
  if not found then
    if exists (select 1 from app_private.profiles p where p.user_id = p_user_id) then
      raise exception using errcode = '55000', message = 'Account has no deletion authorization';
    end if;
    return;
  end if;

  update app_private.audit_logs a
    set target_type = 'erased_account', target_id = p_action_id, before_data = null, after_data = null
    where (a.target_type = 'profile' and a.target_id = p_user_id)
      or (a.target_type = 'deadline' and exists (
        select 1 from app_private.deadlines d where d.user_id = p_user_id and d.id = a.target_id
      ))
      or (a.target_type = 'category_instance' and exists (
        select 1 from app_private.category_instances i where i.user_id = p_user_id and i.id = a.target_id
      ));
  update app_private.audit_logs a
    set after_data = pg_catalog.jsonb_set(a.after_data, '{owner_ids}', (a.after_data -> 'owner_ids') - p_user_id::text)
    where a.action = 'catalog.assignments_saved' and (a.after_data -> 'owner_ids') ? p_user_id::text;

  delete from app_private.delivery_attempts a using app_private.device_deliveries d, app_private.reminder_ledger r
    where a.delivery_id = d.id and d.reminder_id = r.id and r.user_id = p_user_id;
  delete from app_private.device_deliveries d using app_private.reminder_ledger r
    where d.reminder_id = r.id and r.user_id = p_user_id;
  delete from app_private.reminder_ledger where user_id = p_user_id;
  delete from app_private.deadline_dispatch_state s using app_private.deadlines d
    where s.deadline_id = d.id and d.user_id = p_user_id;
  delete from app_private.renewal_history where user_id = p_user_id;
  delete from app_private.deadlines where user_id = p_user_id;
  delete from app_private.instance_translations t using app_private.category_instances i
    where t.instance_id = i.id and i.user_id = p_user_id;
  delete from app_private.category_instances where user_id = p_user_id;
  delete from app_private.category_assignments where user_id = p_user_id;
  delete from app_private.user_roles where user_id = p_user_id;
  delete from app_private.profiles where user_id = p_user_id;
  update app_private.account_operations set target_user_id = null
    where target_user_id = p_user_id and state = 'done';
end;
$$;

create function app_private.claim_account_action(p_request_id uuid)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  operation app_private.account_operations;
  claimed_at timestamptz := pg_catalog.clock_timestamp();
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('smartdeadline.catalog', 0));
  select * into operation from app_private.account_operations where id = p_request_id for update;
  if not found or operation.state = 'done'
     or (operation.state = 'running' and operation.lease_expires_at > claimed_at) then
    return null;
  end if;

  if operation.action = 'delete' then
    perform app_private.purge_deleting_profile(operation.target_user_id, operation.id);
  end if;
  update app_private.account_operations
    set state = 'running', claim_id = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.clock_timestamp() + interval '2 minutes', attempts = attempts + 1
    where id = p_request_id returning * into operation;
  return app_private.account_operation_payload(operation) ||
    pg_catalog.jsonb_build_object('claim_id', operation.claim_id);
end;
$$;

create function app_private.reconcile_account_invite(p_request_id uuid, p_claim_id uuid)
returns uuid
language sql stable security definer
set search_path = ''
as $$
  select app_private.managed_invite_id(op.email, op.created_at)
  from app_private.account_operations op
  where op.id = p_request_id and op.claim_id = p_claim_id
    and op.action = 'invite' and op.state = 'running';
$$;

create function app_private.finish_account_action(
  p_request_id uuid, p_claim_id uuid, p_success boolean, p_target_user_id uuid default null
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  operation app_private.account_operations;
  target_id uuid;
  new_status text;
begin
  if p_success is null or p_claim_id is null then
    raise exception using errcode = '22023', message = 'Invalid account action result';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('smartdeadline.catalog', 0));
  select * into operation from app_private.account_operations where id = p_request_id for update;
  if not found or operation.state <> 'running' or operation.claim_id is distinct from p_claim_id then
    raise exception using errcode = '55000', message = 'Account action claim is no longer current';
  end if;

  if not p_success then
    update app_private.account_operations
      set state = 'pending', claim_id = null, lease_expires_at = null
      where id = p_request_id returning * into operation;
    return app_private.account_operation_payload(operation);
  end if;

  target_id := operation.target_user_id;
  if operation.action = 'invite' then
    target_id := app_private.managed_invite_id(operation.email, operation.created_at);
    if target_id is null or target_id is distinct from p_target_user_id then
      raise exception using errcode = '55000', message = 'Managed invitation could not be matched';
    end if;
  elsif operation.action = 'activate' then
    update app_private.profiles
      set status = case when language is null then 'pending' else 'active' end,
          sessions_valid_after = pg_catalog.clock_timestamp(), updated_at = pg_catalog.clock_timestamp()
      where user_id = target_id and status = 'deactivated' returning status into new_status;
    if not found then
      raise exception using errcode = '55000', message = 'Account activation could not be matched';
    end if;
    perform app_private.mark_changed(target_id);
  end if;

  insert into app_private.audit_logs (actor_id, action, target_type, target_id, after_data)
    values (
      operation.actor_id, 'account_action_completed',
      case when operation.action = 'delete' then 'erased_account' else 'profile' end,
      case when operation.action = 'delete' then operation.id else target_id end,
      pg_catalog.jsonb_build_object('action', operation.action, 'status', new_status)
    );
  update app_private.account_operations
    set state = 'done', claim_id = null, lease_expires_at = null, email = null,
        target_user_id = case when operation.action = 'delete' then null else target_id end,
        completed_at = pg_catalog.clock_timestamp()
    where id = p_request_id returning * into operation;
  return app_private.account_operation_payload(operation);
end;
$$;

create function api.auth_state()
returns jsonb language sql stable set search_path = ''
as $$ select app_private.auth_state(); $$;

create function api.complete_onboarding(p_language text)
returns jsonb language sql set search_path = ''
as $$ select app_private.complete_onboarding(p_language); $$;

create function api.search_accounts(p_query text default null, p_limit integer default 50)
returns jsonb language sql set search_path = ''
as $$ select app_private.search_accounts(p_query, p_limit); $$;

create function api.update_account_name(p_user_id uuid, p_display_name text)
returns jsonb language sql set search_path = ''
as $$ select app_private.update_account_name(p_user_id, p_display_name); $$;

create function api.begin_account_action(
  p_action text, p_request_id uuid, p_user_id uuid default null, p_email text default null
)
returns jsonb language sql set search_path = ''
as $$ select app_private.begin_account_action(p_action, p_request_id, p_user_id, p_email); $$;

create function api.claim_account_action(p_request_id uuid)
returns jsonb language sql set search_path = ''
as $$ select app_private.claim_account_action(p_request_id); $$;

create function api.reconcile_account_invite(p_request_id uuid, p_claim_id uuid)
returns uuid language sql stable set search_path = ''
as $$ select app_private.reconcile_account_invite(p_request_id, p_claim_id); $$;

create function api.finish_account_action(
  p_request_id uuid, p_claim_id uuid, p_success boolean, p_target_user_id uuid default null
)
returns jsonb language sql set search_path = ''
as $$ select app_private.finish_account_action(p_request_id, p_claim_id, p_success, p_target_user_id); $$;

grant execute on function app_private.auth_state(), api.auth_state(),
  app_private.complete_onboarding(text), api.complete_onboarding(text),
  app_private.search_accounts(text, integer), api.search_accounts(text, integer),
  app_private.update_account_name(uuid, text), api.update_account_name(uuid, text),
  app_private.begin_account_action(text, uuid, uuid, text), api.begin_account_action(text, uuid, uuid, text)
to authenticated;

grant usage on schema api, app_private to service_role;
grant execute on function app_private.claim_account_action(uuid), api.claim_account_action(uuid),
  app_private.reconcile_account_invite(uuid, uuid), api.reconcile_account_invite(uuid, uuid),
  app_private.finish_account_action(uuid, uuid, boolean, uuid), api.finish_account_action(uuid, uuid, boolean, uuid)
to service_role;

commit;
