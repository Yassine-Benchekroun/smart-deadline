begin;

set local role smart_deadline_owner;

-- Voice-to-task.
--
-- 1. "My tasks": a personal list of free-form tasks (title, optional due
--    date and time, priority, notes). It is separate from the administrator
--    managed category deadlines, which stay exactly as they are. Notes are
--    encrypted at rest like deadline notes.
-- 2. Voice usage accounting for the voice-transcribe Edge Function. Each
--    account may record at most a fixed number of seconds per Africa/Casablanca
--    calendar day, and the whole app has a global daily cap. The function
--    reserves seconds atomically before it calls the speech provider, then
--    commits the real duration or releases the reservation. Only the trusted
--    backend (service role) writes usage; users can read their own rows.

-- 1. My tasks --------------------------------------------------------------

create table app_private.user_tasks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references app_private.profiles(user_id) on delete cascade,
  title text not null check (pg_catalog.char_length(title) between 1 and 200),
  due_at timestamptz,
  priority text not null default 'normal' check (priority in ('low', 'normal', 'high')),
  notes text,
  source text not null default 'manual' check (source in ('manual', 'voice')),
  done_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index user_tasks_owner_idx on app_private.user_tasks (user_id, done_at, due_at);
alter table app_private.user_tasks enable row level security;

create policy user_tasks_read on app_private.user_tasks for select to authenticated
  using ((select app_private.caller_role()) is not null
    and user_id = (select app_private.request_user_id()));

create function app_private.clean_task_title(p_title text)
returns text
language plpgsql immutable
set search_path = ''
as $$
declare
  cleaned text := pg_catalog.regexp_replace(
    pg_catalog.regexp_replace(coalesce(p_title, ''), '[[:space:]]+', ' ', 'g'),
    '^ | $', '', 'g');
begin
  if cleaned = '' then
    raise exception using errcode = '22023', message = 'A title is required';
  end if;
  if pg_catalog.char_length(cleaned) > 200 then
    raise exception using errcode = '22023', message = 'The title is too long';
  end if;
  return cleaned;
end;
$$;

create function app_private.clean_task_notes(p_notes text)
returns text
language plpgsql immutable
set search_path = ''
as $$
declare
  cleaned text := pg_catalog.btrim(coalesce(p_notes, ''));
begin
  if cleaned = '' then
    return null;
  end if;
  if pg_catalog.char_length(cleaned) > 2000 then
    raise exception using errcode = '22023', message = 'The notes are too long';
  end if;
  return cleaned;
end;
$$;

-- Saves the tasks the user confirmed, all or none. Nothing is saved by the
-- voice endpoint itself: the app calls this only after the user confirms.
create function app_private.create_tasks(p_tasks jsonb, p_source text)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
  item jsonb;
  saved jsonb := '[]'::jsonb;
  saved_id uuid;
  priority text;
  due timestamptz;
begin
  if p_source is null or p_source not in ('manual', 'voice') then
    raise exception using errcode = '22023', message = 'Unknown task source';
  end if;
  if p_tasks is null or pg_catalog.jsonb_typeof(p_tasks) <> 'array'
      or pg_catalog.jsonb_array_length(p_tasks) not between 1 and 20 then
    raise exception using errcode = '22023', message = 'Between 1 and 20 tasks are required';
  end if;
  if (select count(*) from app_private.user_tasks t where t.user_id = actor and t.done_at is null)
      + pg_catalog.jsonb_array_length(p_tasks) > 500 then
    raise exception using errcode = '54000', message = 'Too many open tasks';
  end if;

  for item in select value from pg_catalog.jsonb_array_elements(p_tasks)
  loop
    if pg_catalog.jsonb_typeof(item) <> 'object' then
      raise exception using errcode = '22023', message = 'Invalid task';
    end if;
    priority := coalesce(item ->> 'priority', 'normal');
    if priority not in ('low', 'normal', 'high') then
      raise exception using errcode = '22023', message = 'Invalid priority';
    end if;
    begin
      due := (item ->> 'due_at')::timestamptz;
    exception when others then
      raise exception using errcode = '22023', message = 'Invalid due date';
    end;
    insert into app_private.user_tasks (user_id, title, due_at, priority, notes, source)
    values (actor, app_private.clean_task_title(item ->> 'title'), due, priority,
      app_private.seal_text(app_private.clean_task_notes(item ->> 'notes')), p_source)
    returning id into saved_id;
    saved := saved || pg_catalog.to_jsonb(saved_id);
  end loop;

  perform app_private.mark_changed(actor);
  return saved;
end;
$$;

create function app_private.set_task_done(p_task_id uuid, p_done boolean)
returns boolean
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
begin
  if p_task_id is null or p_done is null then
    raise exception using errcode = '22023', message = 'Task and choice are required';
  end if;
  update app_private.user_tasks t
    set done_at = case when p_done then coalesce(t.done_at, now()) end, updated_at = now()
    where t.id = p_task_id and t.user_id = actor;
  if not found then
    raise exception using errcode = '42501', message = 'Task is unavailable';
  end if;
  perform app_private.mark_changed(actor);
  return p_done;
end;
$$;

create function app_private.delete_task(p_task_id uuid)
returns boolean
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
begin
  delete from app_private.user_tasks t where t.id = p_task_id and t.user_id = actor;
  if not found then
    raise exception using errcode = '42501', message = 'Task is unavailable';
  end if;
  perform app_private.mark_changed(actor);
  return true;
end;
$$;

-- The caller's own tasks: open ones by due date (undated last), then the
-- 50 most recently completed.
create function app_private.my_tasks()
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
begin
  return coalesce((
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', t.id, 'title', t.title, 'due_at', t.due_at, 'priority', t.priority,
      'notes', app_private.open_text(t.notes), 'source', t.source,
      'done_at', t.done_at, 'created_at', t.created_at
    ) order by t.done_at is not null, t.due_at nulls last, t.created_at)
    from (
      select * from app_private.user_tasks o where o.user_id = actor and o.done_at is null
      union all
      (select * from app_private.user_tasks d where d.user_id = actor and d.done_at is not null
       order by d.done_at desc limit 50)
    ) t
  ), '[]'::jsonb);
end;
$$;

revoke all on function app_private.clean_task_title(text), app_private.clean_task_notes(text),
  app_private.create_tasks(jsonb, text), app_private.set_task_done(uuid, boolean),
  app_private.delete_task(uuid), app_private.my_tasks()
  from public, anon, authenticated, service_role;
grant execute on function app_private.create_tasks(jsonb, text), app_private.set_task_done(uuid, boolean),
  app_private.delete_task(uuid), app_private.my_tasks()
  to authenticated;

create function api.create_tasks(p_tasks jsonb, p_source text default 'manual')
returns jsonb language sql set search_path = ''
as $$ select app_private.create_tasks(p_tasks, p_source); $$;

create function api.set_task_done(p_task_id uuid, p_done boolean)
returns boolean language sql set search_path = ''
as $$ select app_private.set_task_done(p_task_id, p_done); $$;

create function api.delete_task(p_task_id uuid)
returns boolean language sql set search_path = ''
as $$ select app_private.delete_task(p_task_id); $$;

create function api.my_tasks()
returns jsonb language sql stable set search_path = ''
as $$ select app_private.my_tasks(); $$;

revoke all on function api.create_tasks(jsonb, text), api.set_task_done(uuid, boolean),
  api.delete_task(uuid), api.my_tasks()
  from public, anon, authenticated, service_role;
grant execute on function api.create_tasks(jsonb, text), api.set_task_done(uuid, boolean),
  api.delete_task(uuid), api.my_tasks()
  to authenticated;

-- 2. Voice usage ------------------------------------------------------------

-- Seconds per account and Casablanca calendar day.
create table app_private.voice_usage_daily (
  user_id uuid not null references app_private.profiles(user_id) on delete cascade,
  usage_date date not null,
  seconds_used integer not null default 0 check (seconds_used >= 0),
  seconds_reserved integer not null default 0 check (seconds_reserved >= 0),
  request_count integer not null default 0 check (request_count >= 0),
  last_request_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint voice_usage_daily_user_day unique (user_id, usage_date)
);
alter table app_private.voice_usage_daily enable row level security;

create policy voice_usage_daily_read on app_private.voice_usage_daily for select to authenticated
  using ((select app_private.caller_role()) is not null
    and user_id = (select app_private.request_user_id()));

-- Seconds for the whole app per Casablanca calendar day. Its row is also the
-- lock that serialises reservations, so two parallel requests can never both
-- take the last seconds of an account or of the app.
create table app_private.voice_usage_global (
  usage_date date primary key,
  seconds_used integer not null default 0 check (seconds_used >= 0),
  seconds_reserved integer not null default 0 check (seconds_reserved >= 0),
  request_count integer not null default 0 check (request_count >= 0),
  updated_at timestamptz not null default now()
);
alter table app_private.voice_usage_global enable row level security;

-- Seconds held for a request in progress. A request that crashed before it
-- committed or released is expired after a few minutes.
create table app_private.voice_reservations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references app_private.profiles(user_id) on delete cascade,
  usage_date date not null,
  seconds integer not null check (seconds > 0),
  created_at timestamptz not null default now()
);
create index voice_reservations_day_idx on app_private.voice_reservations (usage_date, created_at);
alter table app_private.voice_reservations enable row level security;

-- Who is calling, checked with the caller's own token: an active account with
-- a live managed session (administrators also need MFA).
create function app_private.voice_caller()
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
begin
  return pg_catalog.jsonb_build_object('user_id', actor, 'role', app_private.caller_role());
end;
$$;

create function app_private.voice_reset_at(p_day date)
returns timestamptz
language sql stable strict
set search_path = ''
as $$
  select ((p_day + 1)::timestamp at time zone 'Africa/Casablanca');
$$;

create function app_private.voice_check_limits(p_user_limit integer, p_global_cap integer)
returns void
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_user_limit is null or p_user_limit not between 1 and 86400
      or p_global_cap is null or p_global_cap not between 0 and 100000000 then
    raise exception using errcode = '22023', message = 'Invalid voice limits';
  end if;
end;
$$;

-- Today's usage for one account, plus whether the app-wide cap is reached.
create function app_private.voice_status(p_user_id uuid, p_user_limit integer, p_global_cap integer)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  day date := app_private.casablanca_date(now());
  mine app_private.voice_usage_daily%rowtype;
  everyone app_private.voice_usage_global%rowtype;
begin
  perform app_private.voice_check_limits(p_user_limit, p_global_cap);
  select * into mine from app_private.voice_usage_daily u
    where u.user_id = p_user_id and u.usage_date = day;
  select * into everyone from app_private.voice_usage_global g where g.usage_date = day;
  return pg_catalog.jsonb_build_object(
    'usage_date', day,
    'limit_seconds', p_user_limit,
    'used_seconds', least(coalesce(mine.seconds_used, 0), p_user_limit),
    'reserved_seconds', coalesce(mine.seconds_reserved, 0),
    'remaining_seconds', greatest(p_user_limit - coalesce(mine.seconds_used, 0)
      - coalesce(mine.seconds_reserved, 0), 0),
    'global_available', coalesce(everyone.seconds_used, 0) + coalesce(everyone.seconds_reserved, 0) < p_global_cap,
    'resets_at', app_private.voice_reset_at(day)
  );
end;
$$;

-- Atomically reserves up to p_max_seconds for one request, after checking the
-- account's daily seconds, the app-wide daily cap and a basic request rate
-- limit. Returns ok=false with a machine-readable code when refused.
create function app_private.voice_reserve(
  p_user_id uuid,
  p_user_limit integer,
  p_global_cap integer,
  p_max_seconds integer,
  p_max_daily_requests integer default 60,
  p_min_interval_seconds integer default 3,
  p_max_parallel integer default 2
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  day date := app_private.casablanca_date(now());
  mine app_private.voice_usage_daily%rowtype;
  everyone app_private.voice_usage_global%rowtype;
  stale record;
  remaining integer;
  global_remaining integer;
  granted integer;
  reservation uuid;
  code text;
begin
  perform app_private.voice_check_limits(p_user_limit, p_global_cap);
  if p_user_id is null or p_max_seconds is null or p_max_seconds not between 1 and 600
      or p_max_daily_requests is null or p_max_daily_requests < 1
      or p_min_interval_seconds is null or p_min_interval_seconds < 0
      or p_max_parallel is null or p_max_parallel < 1 then
    raise exception using errcode = '22023', message = 'Invalid reservation';
  end if;
  perform 1 from app_private.profiles p where p.user_id = p_user_id and p.status = 'active';
  if not found then
    raise exception using errcode = '42501', message = 'Active account required';
  end if;

  -- The global row is locked first, always, so reservations are serialised.
  insert into app_private.voice_usage_global (usage_date) values (day) on conflict do nothing;
  select * into everyone from app_private.voice_usage_global g where g.usage_date = day for update;

  -- Give back seconds held by requests that never finished.
  for stale in
    delete from app_private.voice_reservations r
    where r.created_at < now() - interval '5 minutes'
    returning r.user_id, r.usage_date, r.seconds
  loop
    update app_private.voice_usage_daily u
      set seconds_reserved = greatest(u.seconds_reserved - stale.seconds, 0), updated_at = now()
      where u.user_id = stale.user_id and u.usage_date = stale.usage_date;
    update app_private.voice_usage_global g
      set seconds_reserved = greatest(g.seconds_reserved - stale.seconds, 0), updated_at = now()
      where g.usage_date = stale.usage_date;
  end loop;
  select * into everyone from app_private.voice_usage_global g where g.usage_date = day;

  insert into app_private.voice_usage_daily (user_id, usage_date) values (p_user_id, day)
    on conflict do nothing;
  select * into mine from app_private.voice_usage_daily u
    where u.user_id = p_user_id and u.usage_date = day for update;

  remaining := greatest(p_user_limit - mine.seconds_used - mine.seconds_reserved, 0);
  global_remaining := greatest(p_global_cap - everyone.seconds_used - everyone.seconds_reserved, 0);

  if p_user_limit - mine.seconds_used <= 0 then
    code := 'VOICE_DAILY_LIMIT_REACHED';
  elsif global_remaining <= 0 then
    code := 'VOICE_GLOBAL_LIMIT_REACHED';
  elsif remaining <= 0 then
    -- Only seconds held by another request in progress are left.
    code := 'VOICE_DAILY_LIMIT_REACHED';
  elsif mine.request_count >= p_max_daily_requests
      or (select count(*) from app_private.voice_reservations r
          where r.user_id = p_user_id) >= p_max_parallel
      or (mine.last_request_at is not null
          and mine.last_request_at > now() - pg_catalog.make_interval(secs => p_min_interval_seconds)) then
    code := 'VOICE_RATE_LIMITED';
  end if;

  if code is not null then
    return pg_catalog.jsonb_build_object(
      'ok', false, 'code', code,
      'limit_seconds', p_user_limit,
      'used_seconds', least(mine.seconds_used, p_user_limit),
      'remaining_seconds', remaining,
      'resets_at', app_private.voice_reset_at(day));
  end if;

  granted := least(p_max_seconds, remaining, global_remaining);
  insert into app_private.voice_reservations (user_id, usage_date, seconds)
    values (p_user_id, day, granted) returning id into reservation;
  update app_private.voice_usage_daily u
    set seconds_reserved = u.seconds_reserved + granted, request_count = u.request_count + 1,
        last_request_at = now(), updated_at = now()
    where u.user_id = p_user_id and u.usage_date = day;
  update app_private.voice_usage_global g
    set seconds_reserved = g.seconds_reserved + granted, request_count = g.request_count + 1,
        updated_at = now()
    where g.usage_date = day;

  return pg_catalog.jsonb_build_object(
    'ok', true,
    'reservation_id', reservation,
    'reserved_seconds', granted,
    'limit_seconds', p_user_limit,
    'used_seconds', mine.seconds_used,
    'remaining_seconds', remaining,
    'resets_at', app_private.voice_reset_at(day));
end;
$$;

-- Ends a reservation. With p_seconds it charges that many seconds (never more
-- than were reserved) and gives the rest back; without, it gives everything
-- back. Seconds count on the day they were reserved.
create function app_private.voice_finish(p_reservation_id uuid, p_user_limit integer, p_seconds integer)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  held app_private.voice_reservations%rowtype;
  charged integer;
  mine app_private.voice_usage_daily%rowtype;
begin
  if p_user_limit is null or p_user_limit not between 1 and 86400
      or (p_seconds is not null and p_seconds < 0) then
    raise exception using errcode = '22023', message = 'Invalid voice usage';
  end if;
  select * into held from app_private.voice_reservations r where r.id = p_reservation_id;
  if not found then
    raise exception using errcode = '42501', message = 'Reservation is unavailable';
  end if;
  -- Same lock order as voice_reserve.
  perform 1 from app_private.voice_usage_global g where g.usage_date = held.usage_date for update;
  delete from app_private.voice_reservations r where r.id = held.id;
  if not found then
    raise exception using errcode = '42501', message = 'Reservation is unavailable';
  end if;
  charged := least(coalesce(p_seconds, 0), held.seconds);

  update app_private.voice_usage_daily u
    set seconds_reserved = greatest(u.seconds_reserved - held.seconds, 0),
        seconds_used = u.seconds_used + charged, updated_at = now()
    where u.user_id = held.user_id and u.usage_date = held.usage_date
    returning * into mine;
  update app_private.voice_usage_global g
    set seconds_reserved = greatest(g.seconds_reserved - held.seconds, 0),
        seconds_used = g.seconds_used + charged, updated_at = now()
    where g.usage_date = held.usage_date;

  return pg_catalog.jsonb_build_object(
    'charged_seconds', charged,
    'limit_seconds', p_user_limit,
    'used_seconds', least(mine.seconds_used, p_user_limit),
    'remaining_seconds', greatest(p_user_limit - mine.seconds_used - mine.seconds_reserved, 0),
    'resets_at', app_private.voice_reset_at(held.usage_date));
end;
$$;

revoke all on function app_private.voice_caller(), app_private.voice_reset_at(date),
  app_private.voice_check_limits(integer, integer),
  app_private.voice_status(uuid, integer, integer),
  app_private.voice_reserve(uuid, integer, integer, integer, integer, integer, integer),
  app_private.voice_finish(uuid, integer, integer)
  from public, anon, authenticated, service_role;
grant execute on function app_private.voice_caller() to authenticated;
grant execute on function app_private.voice_status(uuid, integer, integer),
  app_private.voice_reserve(uuid, integer, integer, integer, integer, integer, integer),
  app_private.voice_finish(uuid, integer, integer)
  to service_role;

create function api.voice_caller()
returns jsonb language sql stable set search_path = ''
as $$ select app_private.voice_caller(); $$;

create function api.voice_status(p_user_id uuid, p_user_limit integer, p_global_cap integer)
returns jsonb language sql stable set search_path = ''
as $$ select app_private.voice_status(p_user_id, p_user_limit, p_global_cap); $$;

create function api.voice_reserve(
  p_user_id uuid, p_user_limit integer, p_global_cap integer, p_max_seconds integer,
  p_max_daily_requests integer default 60, p_min_interval_seconds integer default 3,
  p_max_parallel integer default 2
)
returns jsonb language sql set search_path = ''
as $$ select app_private.voice_reserve(p_user_id, p_user_limit, p_global_cap, p_max_seconds,
  p_max_daily_requests, p_min_interval_seconds, p_max_parallel); $$;

create function api.voice_finish(p_reservation_id uuid, p_user_limit integer, p_seconds integer default null)
returns jsonb language sql set search_path = ''
as $$ select app_private.voice_finish(p_reservation_id, p_user_limit, p_seconds); $$;

revoke all on function api.voice_caller(), api.voice_status(uuid, integer, integer),
  api.voice_reserve(uuid, integer, integer, integer, integer, integer, integer),
  api.voice_finish(uuid, integer, integer)
  from public, anon, authenticated, service_role;
grant execute on function api.voice_caller() to authenticated;
grant execute on function api.voice_status(uuid, integer, integer),
  api.voice_reserve(uuid, integer, integer, integer, integer, integer, integer),
  api.voice_finish(uuid, integer, integer)
  to service_role;

-- Users read only their own usage rows; nobody but the backend writes them.
revoke all on app_private.user_tasks, app_private.voice_usage_daily,
  app_private.voice_usage_global, app_private.voice_reservations
  from public, anon, authenticated, service_role;
grant select on app_private.user_tasks, app_private.voice_usage_daily to authenticated;

-- 3. What's new ---------------------------------------------------------------

insert into app_private.announcements (title, body) values (
  '{"en": "Create tasks with your voice",
    "fr": "Créez des tâches à la voix",
    "ar": "أنشئ مهامك بصوتك"}',
  '{"en": "On the home screen, tap the microphone and say what you need to do, in Darija, French or English. Check the tasks and dates, then save them to My tasks. You have 5 minutes of recording per day, and silences count.",
    "fr": "Sur l''accueil, touchez le micro et dites ce que vous avez à faire, en darija, en français ou en anglais. Vérifiez les tâches et les dates, puis enregistrez-les dans Mes tâches. Vous avez 5 minutes d''enregistrement par jour, silences compris.",
    "ar": "في الشاشة الرئيسية، اضغط على الميكروفون وقل ما عليك فعله بالدارجة أو الفرنسية أو الإنجليزية. راجع المهام والتواريخ ثم احفظها في مهامي. لديك 5 دقائق من التسجيل يوميًا، وفترات الصمت محسوبة."}'
);

reset role;

commit;
