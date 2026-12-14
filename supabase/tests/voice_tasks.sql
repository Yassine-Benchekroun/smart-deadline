-- Voice usage and My tasks invariants. Run on a disposable local database
-- after applying the migrations; everything is rolled back at the end.
begin;

insert into auth.users (id, email, email_confirmed_at, encrypted_password) values
  ('11111111-1111-4111-8111-111111111111', 'voice-a@example.test', now(), 'x'),
  ('22222222-2222-4222-8222-222222222222', 'voice-b@example.test', now(), 'x');
update app_private.profiles set status = 'active', language = 'fr'
  where user_id in ('11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222');
insert into auth.sessions (id, user_id, created_at) values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '11111111-1111-4111-8111-111111111111', now() + interval '1 second'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '22222222-2222-4222-8222-222222222222', now() + interval '1 second');

create temporary table voice_check (name text primary key, value jsonb) on commit drop;
grant all on voice_check to authenticated, service_role;

do $$
declare
  a constant uuid := '11111111-1111-4111-8111-111111111111';
  r jsonb;
  first jsonb;
  second jsonb;
begin
  -- Access: users can read only their own rows and cannot write usage.
  if has_table_privilege('authenticated', 'app_private.voice_usage_daily', 'INSERT')
     or has_table_privilege('authenticated', 'app_private.voice_usage_daily', 'UPDATE')
     or has_table_privilege('authenticated', 'app_private.voice_reservations', 'SELECT')
     or has_table_privilege('authenticated', 'app_private.voice_usage_global', 'SELECT')
     or has_table_privilege('authenticated', 'app_private.user_tasks', 'INSERT')
     or has_function_privilege('authenticated', 'api.voice_reserve(uuid,integer,integer,integer,integer,integer,integer)', 'EXECUTE')
     or has_function_privilege('authenticated', 'api.voice_finish(uuid,integer,integer)', 'EXECUTE')
     or has_function_privilege('authenticated', 'api.voice_status(uuid,integer,integer)', 'EXECUTE')
     or has_function_privilege('anon', 'api.voice_caller()', 'EXECUTE')
     or has_function_privilege('anon', 'api.create_tasks(jsonb,text)', 'EXECUTE')
     or not has_function_privilege('service_role', 'api.voice_reserve(uuid,integer,integer,integer,integer,integer,integer)', 'EXECUTE')
  then
    raise exception 'Voice usage access is wrong';
  end if;

  -- Under the limit: reserve 60, commit the full 47 s (silence included).
  r := app_private.voice_reserve(a, 300, 12000, 60, 60, 0, 2);
  if (r ->> 'ok')::boolean is not true or (r ->> 'reserved_seconds')::int <> 60 then
    raise exception 'First reservation failed: %', r;
  end if;
  r := app_private.voice_finish((r ->> 'reservation_id')::uuid, 300, 47);
  if (r ->> 'used_seconds')::int <> 47 or (r ->> 'remaining_seconds')::int <> 253 then
    raise exception 'Commit did not count the full duration: %', r;
  end if;

  -- A failed transcription is released in full.
  r := app_private.voice_reserve(a, 300, 12000, 60, 60, 0, 2);
  r := app_private.voice_finish((r ->> 'reservation_id')::uuid, 300, null);
  if (r ->> 'used_seconds')::int <> 47 or (r ->> 'charged_seconds')::int <> 0 then
    raise exception 'Release charged the user: %', r;
  end if;

  -- Two requests in flight hold seconds; the reservation never exceeds what is left.
  update app_private.voice_usage_daily set seconds_used = 200 where user_id = a;
  first := app_private.voice_reserve(a, 300, 12000, 60, 60, 0, 2);
  second := app_private.voice_reserve(a, 300, 12000, 60, 60, 0, 2);
  if (first ->> 'reserved_seconds')::int <> 60 or (second ->> 'reserved_seconds')::int <> 40 then
    raise exception 'Reservations exceed the allowance: % %', first, second;
  end if;
  r := app_private.voice_reserve(a, 300, 12000, 60, 60, 0, 5);
  if (r ->> 'ok')::boolean or r ->> 'code' <> 'VOICE_DAILY_LIMIT_REACHED' then
    raise exception 'Held seconds were handed out twice: %', r;
  end if;
  -- Committing more than reserved is capped at the reservation.
  r := app_private.voice_finish((first ->> 'reservation_id')::uuid, 300, 75);
  r := app_private.voice_finish((second ->> 'reservation_id')::uuid, 300, 40);
  if (r ->> 'used_seconds')::int <> 300 or (r ->> 'remaining_seconds')::int <> 0 then
    raise exception 'Usage went past the limit: %', r;
  end if;

  -- At 300 seconds every request is refused.
  r := app_private.voice_reserve(a, 300, 12000, 60, 60, 0, 2);
  if (r ->> 'ok')::boolean or r ->> 'code' <> 'VOICE_DAILY_LIMIT_REACHED'
     or (r ->> 'remaining_seconds')::int <> 0 or r ->> 'resets_at' is null then
    raise exception 'A user at the limit was not refused: %', r;
  end if;

  -- The day resets at Casablanca midnight: yesterday's usage does not count.
  update app_private.voice_usage_daily set usage_date = usage_date - 1 where user_id = a;
  r := app_private.voice_status(a, 300, 12000);
  if (r ->> 'used_seconds')::int <> 0 or (r ->> 'remaining_seconds')::int <> 300
     or (r ->> 'resets_at')::timestamptz <> ((app_private.casablanca_date(now()) + 1)::timestamp at time zone 'Africa/Casablanca')
     or app_private.casablanca_date((r ->> 'resets_at')::timestamptz) <> app_private.casablanca_date(now()) + 1
     or app_private.casablanca_date((r ->> 'resets_at')::timestamptz - interval '1 second') <> app_private.casablanca_date(now()) then
    raise exception 'The day did not reset at Casablanca midnight: %', r;
  end if;

  -- Global cap.
  r := app_private.voice_reserve('22222222-2222-4222-8222-222222222222', 300, 0, 60, 60, 0, 2);
  if (r ->> 'ok')::boolean or r ->> 'code' <> 'VOICE_GLOBAL_LIMIT_REACHED' then
    raise exception 'The global cap was not applied: %', r;
  end if;

  -- Rate limit: requests too close together.
  r := app_private.voice_reserve(a, 300, 12000, 60, 60, 0, 2);
  perform app_private.voice_finish((r ->> 'reservation_id')::uuid, 300, null);
  r := app_private.voice_reserve(a, 300, 12000, 60, 60, 30, 2);
  if (r ->> 'ok')::boolean or r ->> 'code' <> 'VOICE_RATE_LIMITED' then
    raise exception 'The request rate limit was not applied: %', r;
  end if;

  -- A reservation left by a crashed request is expired and given back.
  r := app_private.voice_reserve(a, 300, 12000, 60, 60, 0, 2);
  update app_private.voice_reservations set created_at = now() - interval '10 minutes';
  r := app_private.voice_reserve(a, 300, 12000, 60, 60, 0, 1);
  if (r ->> 'ok')::boolean is not true or (r ->> 'remaining_seconds')::int <> 300 then
    raise exception 'A stale reservation was not expired: %', r;
  end if;
  perform app_private.voice_finish((r ->> 'reservation_id')::uuid, 300, null);
end;
$$;

-- As the signed-in user: own usage readable, tasks saved only on request.
set local role authenticated;
select null from set_config('request.jwt.claims', '{"sub":"11111111-1111-4111-8111-111111111111","session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","role":"authenticated","aal":"aal1","amr":[{"method":"password"}]}', true);

do $$
declare
  saved jsonb;
  listed jsonb;
begin
  if (api.voice_caller() ->> 'user_id') <> '11111111-1111-4111-8111-111111111111' then
    raise exception 'voice_caller did not identify the caller';
  end if;
  if (select count(*) from app_private.voice_usage_daily) = 0
     or exists (select 1 from app_private.voice_usage_daily
                where user_id <> '11111111-1111-4111-8111-111111111111') then
    raise exception 'A user cannot see their own usage or can see other usage rows';
  end if;
  begin
    update app_private.voice_usage_daily set seconds_used = 0;
    raise exception 'A user changed their usage';
  exception when insufficient_privilege then null;
  end;
  begin
    perform api.voice_reserve('11111111-1111-4111-8111-111111111111', 300, 12000, 60);
    raise exception 'A user reserved seconds directly';
  exception when insufficient_privilege then null;
  end;

  if api.my_tasks() <> '[]'::jsonb then
    raise exception 'Tasks exist before the user confirmed anything';
  end if;
  saved := api.create_tasks('[
    {"title": "  Payer   la facture ", "due_at": "2026-12-15T09:00:00+01:00", "priority": "high", "notes": "Lydec"},
    {"title": "Appeler maman", "due_at": null, "priority": "normal", "notes": ""}
  ]'::jsonb, 'voice');
  if pg_catalog.jsonb_array_length(saved) <> 2 then
    raise exception 'Confirmed tasks were not saved';
  end if;
  insert into voice_check values ('saved', saved);
  listed := api.my_tasks();
  if listed -> 0 ->> 'title' <> 'Payer la facture' or listed -> 0 ->> 'notes' <> 'Lydec'
     or listed -> 1 ->> 'due_at' is not null or listed -> 0 ->> 'source' <> 'voice' then
    raise exception 'Unexpected task list: %', listed;
  end if;
  if (select notes from app_private.user_tasks where title = 'Payer la facture') not like 'enc:v1:%' then
    raise exception 'Task notes are not encrypted';
  end if;
  begin
    perform api.create_tasks('[{"title": "x", "priority": "urgent"}]'::jsonb, 'voice');
    raise exception 'An invalid priority was saved';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform api.create_tasks('[{"title": "ok"}, {"title": "  "}]'::jsonb, 'voice');
    raise exception 'A blank title was saved';
  exception when invalid_parameter_value then null;
  end;
  if pg_catalog.jsonb_array_length(api.my_tasks()) <> 2 then
    raise exception 'A failed save left partial tasks';
  end if;
  perform api.set_task_done((saved ->> 0)::uuid, true);
  if api.my_tasks() -> 1 ->> 'done_at' is null then
    raise exception 'Done task is not listed last';
  end if;
  perform api.delete_task((saved ->> 1)::uuid);
  if pg_catalog.jsonb_array_length(api.my_tasks()) <> 1 then
    raise exception 'Task was not deleted';
  end if;
  begin
    perform api.set_task_done((saved ->> 1)::uuid, true);
    raise exception 'A deleted task was changed';
  exception when insufficient_privilege then null;
  end;
end;
$$;

-- Another user cannot see or touch those tasks.
select null from set_config('request.jwt.claims', '{"sub":"22222222-2222-4222-8222-222222222222","session_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb","role":"authenticated","aal":"aal1","amr":[{"method":"password"}]}', true);
do $$
begin
  if api.my_tasks() <> '[]'::jsonb or (select count(*) from app_private.user_tasks) <> 0
     or exists (select 1 from app_private.voice_usage_daily
                where user_id <> '22222222-2222-4222-8222-222222222222') then
    raise exception 'Another user can see tasks or usage';
  end if;
  begin
    perform api.delete_task((select (value ->> 0)::uuid from voice_check where name = 'saved'));
    raise exception 'Another user deleted a task';
  exception when insufficient_privilege then null;
  end;
end;
$$;

-- Without a session nothing works.
select null from set_config('request.jwt.claims', '{"sub":"22222222-2222-4222-8222-222222222222","role":"authenticated"}', true);
do $$
begin
  perform api.voice_caller();
  raise exception 'voice_caller accepted a token without a live session';
exception when insufficient_privilege then null;
end;
$$;

reset role;
do $$
begin
  if (select count(*) from app_private.user_tasks) <> 1 then
    raise exception 'Another user changed the first user''s tasks';
  end if;
end;
$$;
-- The Data API runs stable functions read-only, and require_actor() locks
-- rows, so every api function that checks the session must be volatile.
do $$
declare
  bad text;
begin
  select string_agg(p.proname, ', ') into bad
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('api', 'app_private') and p.provolatile <> 'v'
      and p.proname in ('my_tasks', 'voice_caller');
  if bad is not null then
    raise exception 'Must be volatile for the Data API: %', bad;
  end if;
end;
$$;
select 'voice_tasks.sql passed' as result;
rollback;
