begin;

set local role smart_deadline_owner;

-- Voice can now also set deadline dates on the user's own items and add new
-- items (a second car, a house...). The app shows everything on the review
-- screen first; this function saves what the user confirmed in one
-- transaction: new items, then dates, then tasks. Any failure saves nothing.
--
-- p_plan = {
--   "new_items": [{"ref": "n1", "template_id": uuid, "name": text}],
--   "deadlines": [{"deadline_id": uuid, "expected_revision": int, "end_date": date}
--               | {"new_item_ref": "n1", "type_id": uuid, "end_date": date}],
--   "tasks":     [the same objects as api.create_tasks]
-- }
create function app_private.save_voice_plan(p_plan jsonb)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  actor uuid := app_private.require_actor();
  new_items jsonb := coalesce(p_plan -> 'new_items', '[]'::jsonb);
  deadlines jsonb := coalesce(p_plan -> 'deadlines', '[]'::jsonb);
  tasks jsonb := coalesce(p_plan -> 'tasks', '[]'::jsonb);
  created jsonb := '{}'::jsonb;
  entry jsonb;
  ref text;
  instance_id uuid;
  slot app_private.deadlines%rowtype;
  task_count integer := 0;
  done_items integer := 0;
  done_dates integer := 0;
begin
  if p_plan is null or pg_catalog.jsonb_typeof(p_plan) <> 'object'
      or pg_catalog.jsonb_typeof(new_items) <> 'array'
      or pg_catalog.jsonb_typeof(deadlines) <> 'array'
      or pg_catalog.jsonb_typeof(tasks) <> 'array' then
    raise exception using errcode = '22023', message = 'Invalid voice plan';
  end if;
  if pg_catalog.jsonb_array_length(new_items) > 5 or pg_catalog.jsonb_array_length(deadlines) > 20
      or pg_catalog.jsonb_array_length(new_items) + pg_catalog.jsonb_array_length(deadlines)
         + pg_catalog.jsonb_array_length(tasks) = 0 then
    raise exception using errcode = '22023', message = 'Invalid voice plan size';
  end if;

  -- New items first, so their dates can be set below.
  for entry in select value from pg_catalog.jsonb_array_elements(new_items)
  loop
    ref := entry ->> 'ref';
    if ref is null or ref !~ '^n[1-9]$' or created ? ref then
      raise exception using errcode = '22023', message = 'Invalid new item';
    end if;
    instance_id := app_private.create_category_instance((entry ->> 'template_id')::uuid, entry ->> 'name');
    created := created || pg_catalog.jsonb_build_object(ref, instance_id);
    done_items := done_items + 1;
  end loop;

  for entry in select value from pg_catalog.jsonb_array_elements(deadlines)
  loop
    if entry ? 'new_item_ref' and entry ->> 'new_item_ref' is not null then
      if not created ? (entry ->> 'new_item_ref') then
        raise exception using errcode = '22023', message = 'Unknown new item';
      end if;
      select d.* into slot from app_private.deadlines d
        where d.instance_id = (created ->> (entry ->> 'new_item_ref'))::uuid
          and d.type_id = (entry ->> 'type_id')::uuid and d.user_id = actor;
      if not found then
        raise exception using errcode = '42501', message = 'Deadline is unavailable';
      end if;
      perform app_private.set_deadline_end_date(slot.id, slot.date_revision, (entry ->> 'end_date')::date);
    else
      -- Only the caller's own deadlines, also for administrators.
      if not exists (select 1 from app_private.deadlines d
                     where d.id = (entry ->> 'deadline_id')::uuid and d.user_id = actor) then
        raise exception using errcode = '42501', message = 'Deadline is unavailable';
      end if;
      perform app_private.set_deadline_end_date(
        (entry ->> 'deadline_id')::uuid, (entry ->> 'expected_revision')::bigint, (entry ->> 'end_date')::date);
    end if;
    done_dates := done_dates + 1;
  end loop;

  if pg_catalog.jsonb_array_length(tasks) > 0 then
    task_count := pg_catalog.jsonb_array_length(app_private.create_tasks(tasks, 'voice'));
  end if;

  return pg_catalog.jsonb_build_object('items', done_items, 'deadlines', done_dates, 'tasks', task_count);
end;
$$;

revoke all on function app_private.save_voice_plan(jsonb) from public, anon, authenticated, service_role;
grant execute on function app_private.save_voice_plan(jsonb) to authenticated;

create function api.save_voice_plan(p_plan jsonb)
returns jsonb language sql set search_path = ''
as $$ select app_private.save_voice_plan(p_plan); $$;

revoke all on function api.save_voice_plan(jsonb) from public, anon, authenticated, service_role;
grant execute on function api.save_voice_plan(jsonb) to authenticated;

insert into app_private.announcements (title, body) values (
  '{"en": "Set your deadlines by voice",
    "fr": "Réglez vos échéances à la voix",
    "ar": "حدّد مواعيدك بصوتك"}',
  '{"en": "Voice now understands your items: say \"Clio insurance ends March 3\" and the date goes on the right car. You can also add a new car or home by voice. Everything is written in the app language, and you check it all before saving.",
    "fr": "La voix connaît maintenant vos éléments : dites « l''assurance de la Clio se termine le 3 mars » et la date va sur la bonne voiture. Vous pouvez aussi ajouter une nouvelle voiture ou maison à la voix. Tout est écrit dans la langue de l''application, et vous vérifiez avant d''enregistrer.",
    "ar": "أصبح الصوت يعرف عناصرك: قل «تأمين الكليو ينتهي في 3 مارس» فيُضاف التاريخ إلى السيارة الصحيحة. يمكنك أيضًا إضافة سيارة أو منزل جديد بالصوت. كل شيء يُكتب بلغة التطبيق، وتراجعه قبل الحفظ."}'
);

reset role;

commit;
