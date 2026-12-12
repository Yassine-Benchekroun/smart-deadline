set local role smart_deadline_owner;

-- The dashboard reads the same calendar date as the protected date mutation.
grant execute on function app_private.casablanca_date(timestamptz) to authenticated;

create function api.dashboard_snapshot(p_owner_id uuid default null)
returns jsonb
language plpgsql stable security invoker
set search_path = ''
as $$
declare
  actor uuid := app_private.request_user_id();
  actor_role text := app_private.caller_role();
  server_now timestamptz := pg_catalog.statement_timestamp();
  today date := app_private.casablanca_date(server_now);
  owner_id uuid := coalesce(p_owner_id, actor);
begin
  if actor is null or actor_role is null
    or (actor_role = 'user' and owner_id <> actor)
    or (actor_role = 'admin' and p_owner_id is null) then
    raise exception using errcode = '42501', message = 'Dashboard scope is unavailable';
  end if;

  return (
    select pg_catalog.jsonb_build_object(
      'today', today,
      'server_now', pg_catalog.to_char(server_now at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'next_day_at', pg_catalog.to_char(
        ((today + 1)::timestamp at time zone 'Africa/Casablanca') at time zone 'UTC',
        'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'
      ),
      'groups', coalesce(pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'id', instance.id,
          'icon', category.icon,
          'names', coalesce(
            case when instance.custom_name then (
              select pg_catalog.jsonb_object_agg(n.locale, n.name)
              from api.instance_translations n where n.instance_id = instance.id
            ) else (
              select pg_catalog.jsonb_object_agg(n.locale, n.name)
              from api.template_translations n where n.template_id = category.id
            ) end,
            '{}'::jsonb
          ),
          'types', coalesce((
            select pg_catalog.jsonb_agg(
              pg_catalog.jsonb_build_object(
                'id', deadline_type.id,
                'deadline_id', slot.id,
                'icon', deadline_type.icon,
                'names', coalesce((
                  select pg_catalog.jsonb_object_agg(n.locale, n.name)
                  from api.type_translations n where n.type_id = deadline_type.id
                ), '{}'::jsonb),
                'start_date', slot.start_date,
                'end_date', slot.end_date,
                'date_revision', slot.date_revision,
                'write_version', slot.write_version,
                'notes', slot.notes,
                'amount_mad', slot.amount_mad::text,
                'lead_days', rule.lead_days
              ) order by deadline_type.sort_order, deadline_type.id
            )
            from api.deadlines slot
            join api.deadline_types deadline_type on deadline_type.id = slot.type_id
              and deadline_type.status = 'published'
            cross join lateral api.effective_deadline_rule(slot.id) rule
            where slot.instance_id = instance.id and slot.user_id = owner_id
          ), '[]'::jsonb)
        ) order by instance.sort_order, category.sort_order, instance.id
      ), '[]'::jsonb)
    )
    from api.category_instances instance
    join api.category_templates category on category.id = instance.template_id and category.status = 'published'
    join api.category_assignments assignment on assignment.id = instance.assignment_id and assignment.active
    join api.profiles profile on profile.user_id = instance.user_id and profile.status = 'active'
    where instance.user_id = owner_id and instance.active
  );
end;
$$;

revoke all on function api.dashboard_snapshot(uuid) from public, anon, authenticated, service_role;
grant execute on function api.dashboard_snapshot(uuid) to authenticated;

reset role;
