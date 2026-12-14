-- Saving a voice plan: new items, deadline dates and tasks, all or none.
-- Run on a disposable local database after applying the migrations;
-- everything is rolled back at the end.
begin;

insert into auth.users (id, email, email_confirmed_at, encrypted_password) values
  ('66666666-6666-4666-8666-666666666666', 'plan-a@example.test', now(), 'x'),
  ('77777777-7777-4777-8777-777777777777', 'plan-b@example.test', now(), 'x');
update app_private.profiles set status = 'active', language = 'fr'
  where user_id in ('66666666-6666-4666-8666-666666666666', '77777777-7777-4777-8777-777777777777');
insert into auth.sessions (id, user_id, created_at) values
  ('dddddddd-dddd-4ddd-8ddd-dddddddddddd', '66666666-6666-4666-8666-666666666666', now() + interval '1 second'),
  ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee', '77777777-7777-4777-8777-777777777777', now() + interval '1 second');

-- Both users have the Vehicle category with one car each.
create temporary table plan_fixture (name text primary key, value uuid) on commit drop;
grant all on plan_fixture to authenticated;
insert into plan_fixture
  select 'vehicle', t.id from app_private.category_templates t
  join app_private.template_translations n on n.template_id = t.id and n.locale = 'en' and n.name = 'Vehicle';
insert into plan_fixture select 'home', t.id from app_private.category_templates t
  join app_private.template_translations n on n.template_id = t.id and n.locale = 'en' and n.name = 'Home';
do $$
declare
  vehicle uuid := (select value from plan_fixture where name = 'vehicle');
  owner uuid;
  assignment uuid;
begin
  foreach owner in array array['66666666-6666-4666-8666-666666666666', '77777777-7777-4777-8777-777777777777']::uuid[]
  loop
    insert into app_private.category_assignments (user_id, template_id) values (owner, vehicle)
      returning id into assignment;
    insert into app_private.category_instances (assignment_id, user_id, template_id) values (assignment, owner, vehicle);
  end loop;
  perform app_private.materialize_deadline_slots(vehicle, null);
  insert into plan_fixture
    select 'a_slot', d.id from app_private.deadlines d
    where d.user_id = '66666666-6666-4666-8666-666666666666' order by d.type_id limit 1;
  insert into plan_fixture
    select 'b_slot', d.id from app_private.deadlines d
    where d.user_id = '77777777-7777-4777-8777-777777777777' order by d.type_id limit 1;
  insert into plan_fixture
    select 'a_type', d.type_id from app_private.deadlines d where d.id = (select value from plan_fixture where name = 'a_slot');
end;
$$;

set local role authenticated;
select null from set_config('request.jwt.claims', '{"sub":"66666666-6666-4666-8666-666666666666","session_id":"dddddddd-dddd-4ddd-8ddd-dddddddddddd","role":"authenticated","aal":"aal1","amr":[{"method":"password"}]}', true);

do $$
declare
  vehicle uuid := (select value from plan_fixture where name = 'vehicle');
  slot uuid := (select value from plan_fixture where name = 'a_slot');
  section uuid := (select value from plan_fixture where name = 'a_type');
  result jsonb;
  failed boolean;
begin
  -- A date on an existing item, a new car with its own date, and a task.
  result := api.save_voice_plan(jsonb_build_object(
    'new_items', jsonb_build_array(jsonb_build_object('ref', 'n1', 'template_id', vehicle, 'name', '  Dacia   Logan ')),
    'deadlines', jsonb_build_array(
      jsonb_build_object('deadline_id', slot, 'expected_revision', 0, 'end_date', current_date + 80),
      jsonb_build_object('new_item_ref', 'n1', 'type_id', section, 'end_date', current_date + 170)),
    'tasks', jsonb_build_array(jsonb_build_object('title', 'Appeler le garage', 'priority', 'normal'))));
  if result <> '{"items": 1, "deadlines": 2, "tasks": 1}'::jsonb then
    raise exception 'Unexpected result %', result;
  end if;
  if (select end_date from api.deadlines where id = slot) <> current_date + 80 then
    raise exception 'The existing item''s date was not set';
  end if;
  if not exists (
    select 1 from api.deadlines d join api.category_instances i on i.id = d.instance_id
    join api.instance_translations n on n.instance_id = i.id and n.locale = 'fr'
    where n.name = 'Dacia Logan' and d.type_id = section and d.end_date = current_date + 170
  ) then
    raise exception 'The new item or its date is missing';
  end if;

  -- A stale revision saves nothing at all, not even the new item before it.
  failed := false;
  begin
    perform api.save_voice_plan(jsonb_build_object(
      'new_items', jsonb_build_array(jsonb_build_object('ref', 'n1', 'template_id', vehicle, 'name', 'Kangoo')),
      'deadlines', jsonb_build_array(
        jsonb_build_object('deadline_id', slot, 'expected_revision', 0, 'end_date', current_date + 90))));
  exception when serialization_failure then
    failed := true;
  end;
  if not failed or exists (select 1 from api.instance_translations where name = 'Kangoo') then
    raise exception 'A stale date must roll back the whole plan';
  end if;

  -- Another user's deadline is refused.
  failed := false;
  begin
    perform api.save_voice_plan(jsonb_build_object('deadlines', jsonb_build_array(jsonb_build_object(
      'deadline_id', (select value from plan_fixture where name = 'b_slot'), 'expected_revision', 0,
      'end_date', current_date + 10))));
  exception when insufficient_privilege then
    failed := true;
  end;
  if not failed then raise exception 'Another user''s deadline was accepted'; end if;

  -- A category the user does not have cannot get a new item.
  failed := false;
  begin
    perform api.save_voice_plan(jsonb_build_object('new_items', jsonb_build_array(jsonb_build_object(
      'ref', 'n1', 'template_id', (select value from plan_fixture where name = 'home'), 'name', 'Maison'))));
  exception when insufficient_privilege then
    failed := true;
  end;
  if not failed then raise exception 'A new item was added to an unassigned category'; end if;

  -- Past dates, empty plans, unknown refs and a duplicate name are refused.
  failed := false;
  begin
    perform api.save_voice_plan(jsonb_build_object('deadlines', jsonb_build_array(jsonb_build_object(
      'deadline_id', slot, 'expected_revision', 1, 'end_date', current_date - 5))));
  exception when invalid_parameter_value then failed := true;
  end;
  if not failed then raise exception 'A past date was accepted'; end if;
  failed := false;
  begin
    perform api.save_voice_plan('{}'::jsonb);
  exception when invalid_parameter_value then failed := true;
  end;
  if not failed then raise exception 'An empty plan was accepted'; end if;
  failed := false;
  begin
    perform api.save_voice_plan(jsonb_build_object('deadlines', jsonb_build_array(jsonb_build_object(
      'new_item_ref', 'n2', 'type_id', section, 'end_date', current_date + 5))));
  exception when invalid_parameter_value then failed := true;
  end;
  if not failed then raise exception 'An unknown new item was accepted'; end if;
  failed := false;
  begin
    perform api.save_voice_plan(jsonb_build_object('new_items', jsonb_build_array(jsonb_build_object(
      'ref', 'n1', 'template_id', vehicle, 'name', 'dacia logan'))));
  exception when unique_violation then failed := true;
  end;
  if not failed then raise exception 'A duplicate item name was accepted'; end if;
end;
$$;

reset role;
do $$
begin
  if (select end_date from app_private.deadlines where id = (select value from plan_fixture where name = 'b_slot')) is not null then
    raise exception 'The other user''s deadline changed';
  end if;
  if (select provolatile from pg_proc where oid = 'api.save_voice_plan(jsonb)'::regprocedure) <> 'v' then
    raise exception 'save_voice_plan must be volatile for the Data API';
  end if;
end;
$$;
select 'voice_plan.sql passed' as result;
rollback;
