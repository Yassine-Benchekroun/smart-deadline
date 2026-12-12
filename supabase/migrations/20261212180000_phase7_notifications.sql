begin;

set local role smart_deadline_owner;

-- Phase 7: device bindings, the reminder planner and the fenced dispatch protocol.
-- Business time is Africa/Casablanca. Every worker function accepts an injected
-- clock for tests; only the service role may call the worker API.

alter table app_private.reminder_ledger
  add column outcome_code text check (outcome_code ~ '^[a-z0-9_]{1,64}$');
alter table app_private.device_deliveries
  add column attempt_count integer not null default 0 check (attempt_count >= 0),
  add column outcome_code text check (outcome_code ~ '^[a-z0-9_]{1,64}$');
alter table app_private.delivery_attempts
  add column fence bigint check (fence >= 0);

create index reminder_ledger_deadline_revision_idx
  on app_private.reminder_ledger (deadline_id, date_revision, state);
create index device_deliveries_reminder_idx
  on app_private.device_deliveries (reminder_id, state);
create index device_deliveries_lease_idx
  on app_private.device_deliveries (lease_until, id) where state in ('leased', 'in_flight');

-- Local wall-clock instant for a rule time. A repeated wall time uses its first
-- occurrence; a skipped wall time uses the first valid instant after it.
create function app_private.local_due_instant(p_day date, p_minute integer)
returns timestamptz
language plpgsql stable strict
set search_path = ''
as $$
declare
  wall timestamp := p_day::timestamp + pg_catalog.make_interval(mins => p_minute);
  due timestamptz := wall at time zone 'Africa/Casablanca';
  steps integer := 0;
begin
  if ((due - interval '1 hour') at time zone 'Africa/Casablanca') = wall then
    due := due - interval '1 hour';
  end if;
  if (due at time zone 'Africa/Casablanca') <> wall then
    while steps < 180
      and ((due - interval '1 minute') at time zone 'Africa/Casablanca') >= wall loop
      due := due - interval '1 minute';
      steps := steps + 1;
    end loop;
  end if;
  return due;
end;
$$;

-- Whole calendar days from the local day to the end date decide the window.
create function app_private.reminder_window_open(
  p_end date, p_today date, p_lead integer, p_overdue integer
)
returns boolean
language sql immutable strict
set search_path = ''
as $$
  select (p_end - p_today) between 0 and p_lead
    or (p_overdue > 0 and (p_end - p_today) between -p_overdue and -1);
$$;

-- Published names in one recipient locale. Null means a name is missing.
create function app_private.reminder_names(p_deadline_id uuid, p_locale text)
returns table (category_name text, type_name text)
language sql stable
set search_path = ''
as $$
  select
    case when i.custom_name then
      (select n.name from app_private.instance_translations n
        where n.instance_id = i.id and n.locale = p_locale)
    else
      (select n.name from app_private.template_translations n
        where n.template_id = d.template_id and n.locale = p_locale)
    end,
    (select n.name from app_private.type_translations n
      where n.type_id = d.type_id and n.locale = p_locale)
  from app_private.deadlines d
  join app_private.category_instances i on i.id = d.instance_id
  where d.id = p_deadline_id;
$$;

create function app_private.arabic_days(p_days integer)
returns text
language sql immutable strict
set search_path = ''
as $$
  select case
    when p_days = 1 then 'يوم واحد'
    when p_days = 2 then 'يومين'
    when p_days between 3 and 10 then p_days::text || ' أيام'
    else p_days::text || ' يومًا'
  end;
$$;

-- R07/R08 text: app name, category, deadline, days, end date and urgency in
-- the recipient's language with correct plural forms.
create function app_private.reminder_message(
  p_locale text, p_category text, p_type text, p_days integer, p_end date
)
returns table (title text, body text)
language sql immutable strict
set search_path = ''
as $$
  with v as (select pg_catalog.to_char(p_end, 'DD/MM/YYYY') as day_text, abs(p_days) as n)
  select
    case p_locale
      when 'fr' then case when p_days < 0 then 'Expiré' else 'Urgent' end
        || ' · Smart Deadline · ' || p_category
      when 'ar' then case when p_days < 0 then 'منتهٍ' else 'عاجل' end
        || ' · Smart Deadline · ' || p_category
      else case when p_days < 0 then 'Expired' else 'Urgent' end
        || ' · Smart Deadline · ' || p_category
    end,
    case p_locale
      when 'fr' then p_type || ' (' || p_category || ') ' || case
        when p_days = 0 then 'expire aujourd’hui, le ' || v.day_text || '.'
        when p_days = 1 then 'expire demain, le ' || v.day_text || '.'
        when p_days > 1 then 'expire dans ' || v.n || ' jours, le ' || v.day_text || '.'
        when v.n = 1 then 'a expiré hier, le ' || v.day_text || '.'
        else 'a expiré il y a ' || v.n || ' jours, le ' || v.day_text || '.'
      end
      when 'ar' then p_type || ' (' || p_category || '): ' || case
        when p_days = 0 then 'تنتهي الصلاحية اليوم ' || v.day_text || '.'
        when p_days = 1 then 'تنتهي الصلاحية غدًا ' || v.day_text || '.'
        when p_days > 1 then 'تنتهي الصلاحية بعد ' || app_private.arabic_days(v.n)
          || '، في ' || v.day_text || '.'
        when v.n = 1 then 'انتهت الصلاحية أمس ' || v.day_text || '.'
        else 'انتهت الصلاحية منذ ' || app_private.arabic_days(v.n)
          || '، في ' || v.day_text || '.'
      end
      else p_type || ' (' || p_category || ') ' || case
        when p_days = 0 then 'expires today, ' || v.day_text || '.'
        when p_days = 1 then 'expires tomorrow, ' || v.day_text || '.'
        when p_days > 1 then 'expires in ' || v.n || ' days, on ' || v.day_text || '.'
        when v.n = 1 then 'expired yesterday, ' || v.day_text || '.'
        else 'expired ' || v.n || ' days ago, on ' || v.day_text || '.'
      end
    end
  from v;
$$;

-- An installation can receive pushes only while its owner, live session,
-- token and permission are all current.
create function app_private.installation_eligible(
  p_installation app_private.device_installations, p_user_id uuid
)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_installation.user_id = p_user_id
    and p_installation.fcm_token is not null
    and p_installation.permission_granted
    and p_installation.session_id is not null
    and app_private.managed_session_matches(p_user_id, p_installation.session_id);
$$;

-- Current eligibility of one deadline for a local day and instant.
create function app_private.reminder_due(p_deadline_id uuid, p_now timestamptz)
returns table (
  user_id uuid, date_revision bigint, local_day date, days_left integer,
  rule_id uuid, rule_version bigint, repeat_daily boolean, priority text,
  scheduled_at timestamptz, locale text
)
language sql stable
set search_path = ''
as $$
  with clock as (select app_private.casablanca_date(p_now) as today)
  select d.user_id, d.date_revision, clock.today, (d.end_date - clock.today)::integer,
    rule.id, rule.version, rule.repeat_daily, rule.priority,
    app_private.local_due_instant(clock.today, rule.local_minute), p.language
  from app_private.deadlines d
  cross join clock
  join app_private.profiles p on p.user_id = d.user_id and p.status = 'active'
  join app_private.category_instances i on i.id = d.instance_id and i.active
  join app_private.category_assignments a on a.id = i.assignment_id and a.active
  join app_private.category_templates t on t.id = d.template_id and t.status = 'published'
  join app_private.deadline_types typ on typ.id = d.type_id and typ.status = 'published'
  cross join lateral app_private.resolve_notification_rule(d.template_id, d.type_id) rule
  where d.id = p_deadline_id and d.end_date is not null and d.date_revision > 0
    and app_private.reminder_window_open(d.end_date, clock.today, rule.lead_days, rule.overdue_days)
    and p_now >= app_private.local_due_instant(clock.today, rule.local_minute)
    and p_now < app_private.local_due_instant(clock.today + 1, 0);
$$;

-- A one-shot rule allows a single accepted or uncertain handoff per revision.
-- Unresolved work on another day also blocks a second logical reminder.
create function app_private.one_shot_consumed(
  p_deadline_id uuid, p_revision bigint, p_local_day date
)
returns boolean
language sql stable
set search_path = ''
as $$
  select exists (
    select from app_private.deadline_dispatch_state s
    where s.deadline_id = p_deadline_id and s.date_revision = p_revision and s.has_prior_handoff
  ) or exists (
    select from app_private.reminder_ledger r
    where r.deadline_id = p_deadline_id and r.date_revision = p_revision
      and r.local_day <> p_local_day
      and r.state in ('pending', 'leased', 'in_flight', 'accepted', 'delivered', 'uncertain', 'mixed')
  );
$$;

-- Aggregate device outcomes into the logical reminder. Accepted or uncertain
-- handoffs consume the daily key and mark the revision as handed off.
create function app_private.refresh_reminder_state(p_reminder_id uuid, p_now timestamptz)
returns void
language plpgsql
set search_path = ''
as $$
declare
  reminder app_private.reminder_ledger;
  open_count integer;
  flight_count integer;
  accepted_count integer;
  uncertain_count integer;
  failed_count integer;
  next_state text;
  next_code text;
begin
  select * into reminder from app_private.reminder_ledger where id = p_reminder_id for update;
  if not found then return; end if;
  select count(*) filter (where state in ('pending', 'leased')),
         count(*) filter (where state = 'in_flight'),
         count(*) filter (where state in ('accepted', 'delivered')),
         count(*) filter (where state = 'uncertain'),
         count(*) filter (where state = 'failed')
    into open_count, flight_count, accepted_count, uncertain_count, failed_count
  from app_private.device_deliveries where reminder_id = p_reminder_id;

  if flight_count > 0 then
    next_state := 'in_flight';
  elsif open_count > 0 then
    next_state := case when reminder.state = 'leased' then 'leased' else 'pending' end;
  elsif accepted_count > 0 and uncertain_count + failed_count = 0 then
    next_state := 'accepted';
  elsif accepted_count + uncertain_count > 0 and failed_count + accepted_count * uncertain_count > 0 then
    next_state := 'mixed';
  elsif uncertain_count > 0 then
    next_state := 'uncertain';
  elsif failed_count > 0 then
    next_state := 'failed';
    select d.outcome_code into next_code from app_private.device_deliveries d
      where d.reminder_id = p_reminder_id and d.state = 'failed'
      order by d.updated_at desc, d.id limit 1;
  else
    next_state := 'cancelled';
    next_code := coalesce(reminder.outcome_code, 'cancelled');
  end if;

  update app_private.reminder_ledger
    set state = next_state,
        outcome_code = case when next_state in ('failed', 'cancelled') then next_code end,
        lease_owner = null, lease_until = null, updated_at = p_now
    where id = p_reminder_id;

  if accepted_count + uncertain_count > 0 then
    insert into app_private.deadline_dispatch_state as s (deadline_id, date_revision, has_prior_handoff, updated_at)
      select reminder.deadline_id, reminder.date_revision, true, p_now
      from app_private.deadlines d
      where d.id = reminder.deadline_id and d.date_revision = reminder.date_revision
    on conflict (deadline_id) do update
      set date_revision = excluded.date_revision, has_prior_handoff = true, updated_at = excluded.updated_at
      where s.date_revision <= excluded.date_revision;
  end if;
end;
$$;

-- Close abandoned leases, turn expired handoffs into uncertain outcomes and
-- cancel work left from earlier local days.
create function app_private.worker_sweep(p_now timestamptz)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  today date := app_private.casablanca_date(p_now);
  touched uuid[];
  closed integer := 0;
begin
  update app_private.device_deliveries
    set state = 'pending', lease_owner = null, lease_until = null, fence = fence + 1, updated_at = p_now
    where state = 'leased' and lease_until < p_now;

  with expired as (
    update app_private.device_deliveries
      set state = 'uncertain', outcome_code = 'handoff_timeout', lease_owner = null, lease_until = null,
          fence = fence + 1, retry_at = null, updated_at = p_now
      where state = 'in_flight' and lease_until < p_now
      returning id, reminder_id
  ), attempts as (
    update app_private.delivery_attempts a
      set state = 'uncertain', finished_at = greatest(p_now, coalesce(a.started_at, a.prepared_at)),
          provider_code = 'handoff_timeout'
      from expired e
      where a.delivery_id = e.id and a.state in ('prepared', 'in_flight')
      returning a.id
  )
  select array_agg(distinct reminder_id) into touched from expired;

  with stale as (
    update app_private.device_deliveries d
      set state = 'cancelled', outcome_code = 'missed_day', lease_owner = null, lease_until = null,
          fence = d.fence + 1, retry_at = null, updated_at = p_now
      from app_private.reminder_ledger r
      where r.id = d.reminder_id and r.local_day < today and d.state in ('pending', 'leased')
      returning d.reminder_id
  )
  select array_agg(distinct reminder_id) || coalesce(touched, '{}') into touched from stale;

  update app_private.reminder_ledger
    set state = 'cancelled', outcome_code = coalesce(outcome_code, 'missed_day'),
        lease_owner = null, lease_until = null, fence = fence + 1, updated_at = p_now
    where local_day < today and state in ('pending', 'leased')
      and not exists (select from app_private.device_deliveries d
                      where d.reminder_id = reminder_ledger.id and d.state not in ('cancelled'));

  perform app_private.refresh_reminder_state(t.id, p_now)
    from (select distinct unnest(touched) as id) t where t.id is not null;
  get diagnostics closed = row_count;
  return closed;
end;
$$;

-- Create or reopen today's logical reminders, fan them out to current
-- installations and claim a bounded batch of deliveries.
create function app_private.worker_plan(p_worker uuid, p_limit integer, p_now timestamptz)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  today date := app_private.casablanca_date(p_now);
  candidate record;
  reminder app_private.reminder_ledger;
  names record;
  claimed jsonb;
begin
  if p_worker is null or p_limit is null or p_limit not between 1 and 500 then
    raise exception using errcode = '22023', message = 'Invalid worker claim';
  end if;

  for candidate in
    select d.id as deadline_id, due.*
    from app_private.deadlines d
    cross join lateral app_private.reminder_due(d.id, p_now) due
    where d.end_date between today - 7 and today + 36500
    order by due.scheduled_at, d.id
  loop
    if not candidate.repeat_daily and app_private.one_shot_consumed(
      candidate.deadline_id, candidate.date_revision, candidate.local_day
    ) then
      continue;
    end if;

    select * into reminder from app_private.reminder_ledger r
      where r.deadline_id = candidate.deadline_id and r.user_id = candidate.user_id
        and r.local_day = candidate.local_day
      for update skip locked;

    if not found then
      insert into app_private.reminder_ledger
        (user_id, deadline_id, date_revision, local_day, rule_id, rule_version, scheduled_at, state, updated_at)
      values
        (candidate.user_id, candidate.deadline_id, candidate.date_revision, candidate.local_day,
         candidate.rule_id, candidate.rule_version, candidate.scheduled_at, 'pending', p_now)
      on conflict (deadline_id, user_id, local_day) do nothing;
    elsif reminder.state = 'cancelled' then
      -- The key is unconsumed: reuse it after a renewal, rule change or reactivation.
      update app_private.device_deliveries
        set state = 'pending', outcome_code = null, binding_generation = i.binding_generation,
            date_revision = candidate.date_revision, retry_at = null, updated_at = p_now
        from app_private.device_installations i
        where reminder_id = reminder.id and device_deliveries.state = 'cancelled'
          and i.id = device_deliveries.installation_id
          and app_private.installation_eligible(i, candidate.user_id);
      update app_private.reminder_ledger
        set date_revision = candidate.date_revision, rule_id = candidate.rule_id,
            rule_version = candidate.rule_version, scheduled_at = candidate.scheduled_at,
            state = 'pending', outcome_code = null, fence = fence + 1, updated_at = p_now
        where id = reminder.id;
    elsif reminder.state = 'failed' and reminder.outcome_code = 'translation_missing' then
      select * into names from app_private.reminder_names(candidate.deadline_id, candidate.locale);
      if names.category_name is not null and names.type_name is not null then
        update app_private.device_deliveries
          set state = 'pending', outcome_code = null, retry_at = null, updated_at = p_now
          where reminder_id = reminder.id and state = 'failed' and outcome_code = 'translation_missing';
        update app_private.reminder_ledger
          set date_revision = candidate.date_revision, state = 'pending', outcome_code = null,
              fence = fence + 1, updated_at = p_now
          where id = reminder.id;
      end if;
    elsif reminder.state = 'failed' and exists (
      select from app_private.device_installations i
      where app_private.installation_eligible(i, candidate.user_id)
        and not exists (select from app_private.device_deliveries d
                        where d.reminder_id = reminder.id and d.installation_id = i.id
                          and d.binding_generation = i.binding_generation)
    ) then
      -- A proven failure released the key; a new device or rotated token may receive it.
      update app_private.device_deliveries
        set state = 'pending', outcome_code = null, binding_generation = i.binding_generation,
            date_revision = candidate.date_revision, retry_at = null, updated_at = p_now
        from app_private.device_installations i
        where reminder_id = reminder.id and device_deliveries.state = 'failed'
          and i.id = device_deliveries.installation_id
          and device_deliveries.binding_generation < i.binding_generation
          and app_private.installation_eligible(i, candidate.user_id);
      update app_private.reminder_ledger
        set date_revision = candidate.date_revision, state = 'pending', outcome_code = null,
            fence = fence + 1, updated_at = p_now
        where id = reminder.id;
    end if;
  end loop;

  -- Fan out until the first handoff freezes the device set.
  insert into app_private.device_deliveries
    (reminder_id, installation_id, date_revision, binding_generation, state, updated_at)
  select r.id, i.id, r.date_revision, i.binding_generation, 'pending', p_now
  from app_private.reminder_ledger r
  join app_private.device_installations i on i.user_id = r.user_id
  where r.local_day = today and r.state in ('pending', 'leased')
    and app_private.installation_eligible(i, r.user_id)
    and not exists (
      select from app_private.device_deliveries started
      where started.reminder_id = r.id
        and started.state in ('in_flight', 'accepted', 'delivered', 'uncertain')
    )
  on conflict (reminder_id, installation_id) do nothing;

  with batch as (
    select d.id
    from app_private.device_deliveries d
    join app_private.reminder_ledger r on r.id = d.reminder_id
    where d.state = 'pending' and (d.retry_at is null or d.retry_at <= p_now)
      and r.local_day = today and r.state in ('pending', 'leased', 'in_flight', 'mixed')
    order by r.scheduled_at, d.retry_at nulls first, d.id
    limit p_limit
    for update of d skip locked
  ), leased as (
    update app_private.device_deliveries d
      set state = 'leased', lease_owner = p_worker, lease_until = p_now + interval '90 seconds',
          fence = d.fence + 1, updated_at = p_now
      from batch where d.id = batch.id
      returning d.id, d.fence, d.reminder_id
  ), marked as (
    update app_private.reminder_ledger r
      set state = 'leased', updated_at = p_now
      where r.id in (select reminder_id from leased) and r.state = 'pending'
  )
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('delivery_id', id, 'fence', fence)
                  order by id), '[]'::jsonb)
    into claimed from leased;
  return claimed;
end;
$$;

-- Final gate before a provider request. Revalidates the account, assignment,
-- revision, rule window, binding, locale and published names, then records a
-- started attempt with its exact payload.
create function app_private.worker_start(p_delivery_id uuid, p_fence bigint, p_now timestamptz)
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
begin
  select * into delivery from app_private.device_deliveries where id = p_delivery_id for update;
  if not found or delivery.state <> 'leased' or delivery.fence <> p_fence or delivery.lease_until <= p_now then
    return pg_catalog.jsonb_build_object('action', 'stale');
  end if;
  select * into reminder from app_private.reminder_ledger where id = delivery.reminder_id for update;
  -- Renewal locks the deadline for update, so it cannot interleave with this gate.
  select * into current_deadline from app_private.deadlines where id = reminder.deadline_id for share;
  select * into installation from app_private.device_installations where id = delivery.installation_id for share;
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

-- Record a provider outcome for a started attempt. A stale fence means the
-- sweep already recorded the handoff as uncertain, so nothing changes.
create function app_private.worker_finish(
  p_attempt_id uuid, p_fence bigint, p_outcome text, p_provider_code text,
  p_provider_id text, p_retry_after_seconds integer, p_now timestamptz
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  attempt app_private.delivery_attempts;
  delivery app_private.device_deliveries;
  reminder app_private.reminder_ledger;
  code text := case when p_provider_code ~ '^[A-Za-z0-9_]{1,64}$' then lower(p_provider_code) end;
  next_retry timestamptz;
  day_end timestamptz;
  next_state text;
begin
  if p_outcome is null or p_outcome not in ('accepted', 'retry', 'failed', 'unregistered', 'uncertain') then
    raise exception using errcode = '22023', message = 'Invalid provider outcome';
  end if;
  select * into attempt from app_private.delivery_attempts where id = p_attempt_id for update;
  if not found then
    return pg_catalog.jsonb_build_object('recorded', false);
  end if;
  select * into delivery from app_private.device_deliveries where id = attempt.delivery_id for update;
  if delivery.state <> 'in_flight' or delivery.fence <> p_fence or attempt.state <> 'in_flight' then
    return pg_catalog.jsonb_build_object('recorded', false);
  end if;
  select * into reminder from app_private.reminder_ledger where id = delivery.reminder_id;
  day_end := app_private.local_due_instant(reminder.local_day + 1, 0);

  if p_outcome = 'retry' then
    next_retry := p_now + greatest(
      pg_catalog.make_interval(secs => least(coalesce(p_retry_after_seconds, 0), 3600)),
      pg_catalog.make_interval(secs => (10 * power(2, least(delivery.attempt_count, 8)))::integer
                                        + floor(random() * 10)::integer)
    );
    next_state := case when next_retry < day_end and (
      select count(*) from app_private.delivery_attempts a
      where a.delivery_id = delivery.id and a.binding_generation = attempt.binding_generation
    ) < 3 then 'pending' else 'failed' end;
  else
    next_state := case p_outcome
      when 'accepted' then 'accepted'
      when 'uncertain' then 'uncertain'
      else 'failed'
    end;
  end if;

  update app_private.delivery_attempts
    set state = case p_outcome when 'accepted' then 'accepted' when 'uncertain' then 'uncertain' else 'failed' end,
        finished_at = greatest(p_now, coalesce(started_at, prepared_at)),
        provider_code = coalesce(code, p_outcome),
        provider_id = case when p_outcome = 'accepted' then left(p_provider_id, 512) end
    where id = attempt.id;

  update app_private.device_deliveries
    set state = next_state, lease_owner = null, lease_until = null, fence = fence + 1,
        retry_at = case when next_state = 'pending' then next_retry end,
        outcome_code = case when next_state in ('failed', 'uncertain') then coalesce(code, p_outcome) end,
        updated_at = p_now
    where id = delivery.id;

  if p_outcome = 'unregistered' then
    update app_private.device_installations
      set fcm_token = null, permission_granted = false, binding_generation = binding_generation + 1,
          last_seen_at = p_now
      where id = delivery.installation_id and binding_generation = attempt.binding_generation;
  end if;

  perform app_private.refresh_reminder_state(reminder.id, p_now);
  return pg_catalog.jsonb_build_object('recorded', true, 'state', next_state);
end;
$$;

-- Clients register an installation with a random proof kept in secure storage.
-- The proof's digest prevents another account from taking over the binding.
create function app_private.register_installation(
  p_installation_id uuid, p_proof text, p_fcm_token text, p_permission_granted boolean
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
  session uuid;
  digest bytea;
  item app_private.device_installations;
  token text := nullif(btrim(p_fcm_token), '');
  rebind boolean;
  changed_at timestamptz := pg_catalog.clock_timestamp();
begin
  if p_installation_id is null or p_proof is null or length(p_proof) not between 32 and 256
     or (token is not null and length(token) > 4096) or p_permission_granted is null then
    raise exception using errcode = '22023', message = 'Invalid installation registration';
  end if;
  if (app_private.request_claims() ->> 'session_id') !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then
    raise exception using errcode = '42501', message = 'Active application session required';
  end if;
  session := (app_private.request_claims() ->> 'session_id')::uuid;
  digest := pg_catalog.sha256(pg_catalog.convert_to(p_proof, 'UTF8'));

  select * into item from app_private.device_installations where id = p_installation_id for update;
  if not found then
    insert into app_private.device_installations (id, proof_digest, last_seen_at)
      values (p_installation_id, digest, changed_at)
      on conflict (id) do nothing;
    select * into item from app_private.device_installations where id = p_installation_id for update;
  end if;
  if item.proof_digest <> digest then
    raise exception using errcode = '42501', message = 'Installation proof does not match';
  end if;

  if token is not null then
    -- FCM tokens identify one app instance. A token seen on a new installation
    -- (for example after reinstalling) leaves the old binding.
    update app_private.device_installations o
      set fcm_token = null, permission_granted = false, binding_generation = o.binding_generation + 1,
          last_seen_at = changed_at
      where o.fcm_token = token and o.id <> item.id;
    update app_private.device_deliveries d
      set state = 'cancelled', outcome_code = 'binding_changed', lease_owner = null, lease_until = null,
          fence = d.fence + 1, updated_at = changed_at
      from app_private.device_installations o
      where o.fcm_token is null and d.installation_id = o.id and d.binding_generation < o.binding_generation
        and d.state in ('pending', 'leased');
  end if;

  rebind := item.user_id is distinct from actor or item.session_id is distinct from session
    or item.fcm_token is distinct from token;

  update app_private.device_installations
    set user_id = actor, session_id = session,
        fcm_token = case when p_permission_granted then token end,
        permission_granted = p_permission_granted and token is not null,
        binding_generation = binding_generation + case when rebind then 1 else 0 end,
        last_seen_at = changed_at
    where id = item.id
    returning * into item;

  if rebind then
    -- Rotation keeps unsent work for the same owner; another owner never inherits it.
    update app_private.device_deliveries d
      set binding_generation = item.binding_generation, updated_at = changed_at
      from app_private.reminder_ledger r
      where d.installation_id = item.id and r.id = d.reminder_id and r.user_id = actor
        and d.state = 'pending' and item.fcm_token is not null;
    update app_private.device_deliveries d
      set state = 'cancelled', outcome_code = 'binding_changed', lease_owner = null, lease_until = null,
          fence = d.fence + 1, updated_at = changed_at
      where d.installation_id = item.id and d.binding_generation <> item.binding_generation
        and d.state in ('pending', 'leased');
  end if;

  return pg_catalog.jsonb_build_object(
    'installation_id', item.id,
    'binding_generation', item.binding_generation,
    'push_enabled', item.fcm_token is not null
  );
end;
$$;

-- Logout removes the binding with the same proof, even after access ends.
create function app_private.unregister_installation(p_installation_id uuid, p_proof text)
returns boolean
language plpgsql security definer
set search_path = ''
as $$
declare
  item app_private.device_installations;
  changed_at timestamptz := pg_catalog.clock_timestamp();
begin
  if app_private.request_user_id() is null or p_installation_id is null or p_proof is null then
    raise exception using errcode = '42501', message = 'Installation proof required';
  end if;
  select * into item from app_private.device_installations where id = p_installation_id for update;
  if not found then
    return false;
  end if;
  if item.proof_digest <> pg_catalog.sha256(pg_catalog.convert_to(p_proof, 'UTF8'))
     or item.user_id is distinct from app_private.request_user_id() then
    raise exception using errcode = '42501', message = 'Installation proof does not match';
  end if;
  update app_private.device_installations
    set user_id = null, session_id = null, fcm_token = null, permission_granted = false,
        binding_generation = binding_generation + 1, last_seen_at = changed_at
    where id = item.id;
  update app_private.device_deliveries
    set state = 'cancelled', outcome_code = 'binding_changed', lease_owner = null, lease_until = null,
        fence = fence + 1, updated_at = changed_at
    where installation_id = item.id and state in ('pending', 'leased');
  return true;
end;
$$;

-- R16 history for the owner, or a selected account for a verified administrator.
create function api.notification_history_page(
  p_owner_id uuid default null, p_before timestamptz default null, p_limit integer default 30
)
returns jsonb
language plpgsql stable security invoker
set search_path = ''
as $$
declare
  actor uuid := app_private.request_user_id();
  actor_role text := app_private.caller_role();
  owner_id uuid := coalesce(p_owner_id, actor);
  page_size integer := least(greatest(coalesce(p_limit, 30), 1), 100);
begin
  if actor is null or actor_role is null or (actor_role = 'user' and owner_id <> actor) then
    raise exception using errcode = '42501', message = 'Notification history is unavailable';
  end if;
  return coalesce((
    select pg_catalog.jsonb_agg(entry order by (entry ->> 'scheduled_at') desc, entry ->> 'id')
    from (
      select pg_catalog.jsonb_build_object(
        'id', r.id,
        'deadline_id', r.deadline_id,
        'date_revision', r.date_revision,
        'local_day', r.local_day,
        'scheduled_at', pg_catalog.to_char(r.scheduled_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'state', r.state,
        'outdated', r.date_revision <> d.date_revision,
        'title', latest.title,
        'body', latest.body,
        'locale', latest.locale
      ) as entry
      from api.notification_history r
      join api.deadlines d on d.id = r.deadline_id
      left join lateral (
        select a.title, a.body, a.locale
        from api.notification_attempts a
        where a.reminder_id = r.id
        order by a.started_at desc nulls last, a.prepared_at desc, a.id
        limit 1
      ) latest on true
      where r.user_id = owner_id and (p_before is null or r.scheduled_at < p_before)
      order by r.scheduled_at desc, r.id
      limit page_size
    ) page
  ), '[]'::jsonb);
end;
$$;

-- Service-role worker API. Each call is one short transaction.
create function app_private.worker_claim(p_worker uuid, p_limit integer, p_now timestamptz)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  clock timestamptz := coalesce(p_now, pg_catalog.clock_timestamp());
begin
  perform app_private.worker_sweep(clock);
  return app_private.worker_plan(p_worker, p_limit, clock);
end;
$$;

create function api.notification_worker_claim(
  p_worker uuid, p_limit integer default 50, p_now timestamptz default null
)
returns jsonb
language sql
set search_path = ''
as $$ select app_private.worker_claim(p_worker, p_limit, p_now); $$;

create function api.notification_worker_start(
  p_delivery_id uuid, p_fence bigint, p_now timestamptz default null
)
returns jsonb
language sql
set search_path = ''
as $$
  select app_private.worker_start(p_delivery_id, p_fence, coalesce(p_now, pg_catalog.clock_timestamp()));
$$;

create function api.notification_worker_finish(
  p_attempt_id uuid, p_fence bigint, p_outcome text, p_provider_code text default null,
  p_provider_id text default null, p_retry_after_seconds integer default null, p_now timestamptz default null
)
returns jsonb
language sql
set search_path = ''
as $$
  select app_private.worker_finish(p_attempt_id, p_fence, p_outcome, p_provider_code, p_provider_id,
    p_retry_after_seconds, coalesce(p_now, pg_catalog.clock_timestamp()));
$$;

create function api.register_installation(
  p_installation_id uuid, p_proof text, p_fcm_token text default null, p_permission_granted boolean default false
)
returns jsonb
language sql
set search_path = ''
as $$
  select app_private.register_installation(p_installation_id, p_proof, p_fcm_token, p_permission_granted);
$$;

create function api.unregister_installation(p_installation_id uuid, p_proof text)
returns boolean
language sql
set search_path = ''
as $$
  select app_private.unregister_installation(p_installation_id, p_proof);
$$;

revoke all on function
  app_private.local_due_instant(date, integer),
  app_private.reminder_window_open(date, date, integer, integer),
  app_private.reminder_names(uuid, text),
  app_private.arabic_days(integer),
  app_private.reminder_message(text, text, text, integer, date),
  app_private.installation_eligible(app_private.device_installations, uuid),
  app_private.reminder_due(uuid, timestamptz),
  app_private.one_shot_consumed(uuid, bigint, date),
  app_private.refresh_reminder_state(uuid, timestamptz),
  app_private.worker_sweep(timestamptz),
  app_private.worker_plan(uuid, integer, timestamptz),
  app_private.worker_claim(uuid, integer, timestamptz),
  app_private.worker_start(uuid, bigint, timestamptz),
  app_private.worker_finish(uuid, bigint, text, text, text, integer, timestamptz),
  app_private.register_installation(uuid, text, text, boolean),
  app_private.unregister_installation(uuid, text),
  api.notification_history_page(uuid, timestamptz, integer),
  api.notification_worker_claim(uuid, integer, timestamptz),
  api.notification_worker_start(uuid, bigint, timestamptz),
  api.notification_worker_finish(uuid, bigint, text, text, text, integer, timestamptz),
  api.register_installation(uuid, text, text, boolean),
  api.unregister_installation(uuid, text)
from public, anon, authenticated, service_role;

grant execute on function
  app_private.register_installation(uuid, text, text, boolean),
  api.register_installation(uuid, text, text, boolean),
  app_private.unregister_installation(uuid, text),
  api.unregister_installation(uuid, text),
  api.notification_history_page(uuid, timestamptz, integer)
to authenticated;

grant execute on function
  app_private.worker_claim(uuid, integer, timestamptz),
  app_private.worker_start(uuid, bigint, timestamptz),
  app_private.worker_finish(uuid, bigint, text, text, text, integer, timestamptz),
  api.notification_worker_claim(uuid, integer, timestamptz),
  api.notification_worker_start(uuid, bigint, timestamptz),
  api.notification_worker_finish(uuid, bigint, text, text, text, integer, timestamptz)
to service_role;

reset role;

commit;
