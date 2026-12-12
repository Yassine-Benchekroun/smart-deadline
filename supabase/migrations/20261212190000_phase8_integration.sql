begin;

set local role smart_deadline_owner;

-- Phase 8: renewal and dispatch integration. The final gate now takes its
-- guards in the same order as renewal, rule and account mutations, so a
-- concurrent renewal either commits first (the start is refused) or waits for
-- the short start transaction (the started request may still reach FCM).

create or replace function app_private.worker_start(p_delivery_id uuid, p_fence bigint, p_now timestamptz)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  delivery app_private.device_deliveries;
  reminder app_private.reminder_ledger;
  installation app_private.device_installations;
  current_deadline app_private.deadlines;
  due record;
  names record;
  message record;
  attempt_id uuid;
  skip_code text;
  target record;
begin
  -- Find the guard rows without locks, then lock in the documented order:
  -- profile, deadline, installation, then the work rows. Mutations that cancel
  -- work take the deadline first, so neither side waits on the other in reverse.
  select d.*, r.deadline_id as deadline_id, r.user_id as owner_id into target
  from app_private.device_deliveries d
  join app_private.reminder_ledger r on r.id = d.reminder_id
  where d.id = p_delivery_id;
  if not found then
    return pg_catalog.jsonb_build_object('action', 'stale');
  end if;
  perform 1 from app_private.profiles where user_id = target.owner_id for share;
  -- Renewal locks the deadline for update, so it cannot interleave with this gate.
  select * into current_deadline from app_private.deadlines where id = target.deadline_id for share;
  select * into installation from app_private.device_installations where id = target.installation_id for share;
  select * into delivery from app_private.device_deliveries where id = p_delivery_id for update;
  if delivery.state <> 'leased' or delivery.fence <> p_fence or delivery.lease_until <= p_now then
    return pg_catalog.jsonb_build_object('action', 'stale');
  end if;
  select * into reminder from app_private.reminder_ledger where id = delivery.reminder_id for update;
  select * into due from app_private.reminder_due(reminder.deadline_id, p_now);

  if due.user_id is null then
    skip_code := 'not_eligible';
  elsif current_deadline.date_revision <> reminder.date_revision
     or delivery.date_revision <> reminder.date_revision or due.local_day <> reminder.local_day then
    skip_code := 'stale_revision';
  elsif not due.repeat_daily and app_private.one_shot_consumed(
    reminder.deadline_id, reminder.date_revision, reminder.local_day
  ) then
    skip_code := 'one_shot_consumed';
  elsif installation.binding_generation <> delivery.binding_generation
     or not app_private.installation_eligible(installation, reminder.user_id) then
    skip_code := 'binding_changed';
  end if;

  if skip_code is not null then
    update app_private.device_deliveries
      set state = 'cancelled', outcome_code = skip_code, lease_owner = null, lease_until = null,
          fence = fence + 1, updated_at = p_now
      where id = delivery.id;
    perform app_private.refresh_reminder_state(reminder.id, p_now);
    return pg_catalog.jsonb_build_object('action', 'skip', 'reason', skip_code);
  end if;

  select * into names from app_private.reminder_names(reminder.deadline_id, due.locale);
  if names.category_name is null or names.type_name is null then
    -- Never fall back to another language (R08). Diagnose and allow same-day repair.
    update app_private.device_deliveries
      set state = 'failed', outcome_code = 'translation_missing', lease_owner = null, lease_until = null,
          fence = fence + 1, updated_at = p_now
      where id = delivery.id;
    perform app_private.refresh_reminder_state(reminder.id, p_now);
    return pg_catalog.jsonb_build_object('action', 'skip', 'reason', 'translation_missing');
  end if;

  select * into message from app_private.reminder_message(
    due.locale, names.category_name, names.type_name, due.days_left, current_deadline.end_date
  );

  insert into app_private.delivery_attempts
    (delivery_id, attempt_number, date_revision, binding_generation, locale, title, body,
     state, prepared_at, started_at, fence)
  values
    (delivery.id, delivery.attempt_count + 1, reminder.date_revision, installation.binding_generation,
     due.locale, message.title, message.body, 'in_flight', p_now, p_now, delivery.fence + 1)
  returning id into attempt_id;

  update app_private.device_deliveries
    set state = 'in_flight', attempt_count = attempt_count + 1, fence = fence + 1,
        lease_until = p_now + interval '2 minutes', updated_at = p_now
    where id = delivery.id;
  update app_private.reminder_ledger set state = 'in_flight', updated_at = p_now where id = reminder.id;

  return pg_catalog.jsonb_build_object(
    'action', 'send',
    'attempt_id', attempt_id,
    'fence', delivery.fence + 1,
    'token', installation.fcm_token,
    'title', message.title,
    'body', message.body,
    'locale', due.locale,
    'priority', due.priority,
    'tag', 'reminder-' || reminder.id::text,
    'ttl_seconds', greatest(1, least(3600, floor(extract(epoch from
      app_private.local_due_instant(reminder.local_day + 1, 0) - p_now))::integer)),
    'data', pg_catalog.jsonb_build_object(
      'route', 'deadline',
      'deadline_id', reminder.deadline_id::text,
      'reminder_id', reminder.id::text,
      'date_revision', reminder.date_revision::text
    )
  );
end;
$$;

revoke all on function app_private.worker_start(uuid, bigint, timestamptz)
  from public, anon, authenticated;
grant execute on function app_private.worker_start(uuid, bigint, timestamptz) to service_role;

reset role;

commit;
