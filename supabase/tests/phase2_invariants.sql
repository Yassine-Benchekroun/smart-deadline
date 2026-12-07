-- Run on a disposable local database after applying Phase 2 migrations.
do $$
begin
  if exists (
    select 1 from (values
      ('2024-03-09 23:30:00+00'::timestamptz, date '2024-03-10'),
      ('2024-03-10 23:30:00+00'::timestamptz, date '2024-03-10'),
      ('2024-04-13 23:30:00+00'::timestamptz, date '2024-04-13'),
      ('2024-04-14 23:30:00+00'::timestamptz, date '2024-04-15'),
      ('2026-09-19 23:30:00+00'::timestamptz, date '2026-09-20'),
      ('2026-09-20 23:30:00+00'::timestamptz, date '2026-09-20')
    ) as cases(instant, expected_day)
    where app_private.casablanca_date(instant) is distinct from expected_day
  ) then
    raise exception 'Casablanca calendar or timezone data mismatch';
  end if;

  if exists (
    select 1 from pg_catalog.pg_class c
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'app_private' and c.relkind = 'r' and not c.relrowsecurity
  ) or exists (
    select 1 from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'api' and p.prosecdef
  ) then
    raise exception 'An application table or callable procedure lacks the expected RLS boundary';
  end if;
  if has_schema_privilege('anon', 'api', 'USAGE')
     or has_table_privilege('authenticated', 'app_private.deadlines', 'UPDATE')
     or has_column_privilege('authenticated', 'app_private.device_installations', 'fcm_token', 'SELECT')
     or has_function_privilege('authenticated', 'app_private.managed_session_matches(uuid,uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'app_private.write_deadline_date(uuid,bigint,date,timestamp with time zone)', 'EXECUTE')
  then
    raise exception 'An application caller has excessive access';
  end if;

  if not exists (
    select 1 from app_private.notification_rules
    where scope = 'global' and lead_days = 3 and local_minute = 600
      and repeat_daily and overdue_days = 0 and priority = 'normal'
  ) then
    raise exception 'Unexpected initial global notification rule';
  end if;
  begin
    delete from app_private.notification_rules where scope = 'global';
    raise exception 'The mandatory global rule was deleted';
  exception when check_violation then
    null;
  end;

  declare
    fixture_template uuid;
    sample_owner uuid;
    query_plan json;
  begin
    -- Fixture cardinality: 200 users with 24 configured deadlines each.
    insert into app_private.category_templates (icon)
      values ('test') returning id into fixture_template;
    create temporary table phase2_plan_owners on commit drop as
      select gen_random_uuid() as user_id, gen_random_uuid() as assignment_id,
        gen_random_uuid() as instance_id
      from generate_series(1, 200);
    insert into auth.users (id) select user_id from phase2_plan_owners;
    insert into app_private.profiles (user_id)
      select user_id from phase2_plan_owners on conflict (user_id) do nothing;
    insert into app_private.category_assignments (id, user_id, template_id)
      select assignment_id, user_id, fixture_template from phase2_plan_owners;
    insert into app_private.category_instances (id, assignment_id, user_id, template_id)
      select instance_id, assignment_id, user_id, fixture_template from phase2_plan_owners;
    insert into app_private.deadline_types (template_id, icon, sort_order)
      select fixture_template, 'test', ordinal from generate_series(1, 24) as ordinal;
    insert into app_private.deadlines (
      user_id, template_id, instance_id, type_id, start_date, end_date, date_revision, write_version
    )
      select f.user_id, fixture_template, f.instance_id, t.id,
        date '2036-12-01', date '2037-01-01' + t.sort_order, 1, 1
      from phase2_plan_owners f
      cross join app_private.deadline_types t
      where t.template_id = fixture_template;

    analyze app_private.deadlines;
    select user_id into sample_owner from phase2_plan_owners limit 1;

    execute format(
      'explain (format json) select id from app_private.deadlines
        where user_id = %L and end_date between date ''2037-01-01'' and date ''2037-01-31''
        order by end_date, id limit 12', sample_owner
    ) into query_plan;
    if position('deadlines_owner_calendar_idx' in query_plan::text) = 0 then
      raise exception 'The owner/calendar query did not use its index';
    end if;

    execute 'explain (format json) select id from app_private.deadlines
      where end_date between date ''2037-01-01'' and date ''2037-01-03''
      order by end_date, id limit 12' into query_plan;
    if position('deadlines_due_idx' in query_plan::text) = 0 then
      raise exception 'The due-date query did not use its index';
    end if;
    -- Roll back only the synthetic planning data on success.
    raise exception using errcode = 'P2F00', message = 'Roll back successful index fixtures';
  exception when sqlstate 'P2F00' then
    null;
  end;
end;
$$;
