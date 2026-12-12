begin;

set local role smart_deadline_owner;

-- Phase 9: read models for the administrator dashboard. Each function checks
-- for a verified administrator (MFA) and returns only aggregate or
-- operational fields; message bodies and device tokens stay out.

create function app_private.admin_overview(p_now timestamptz)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  today date := app_private.casablanca_date(p_now);
  result jsonb;
begin
  perform app_private.require_admin();
  with visible as (
    select d.end_date, rule.lead_days
    from app_private.deadlines d
    join app_private.category_instances i on i.id = d.instance_id and i.active
    join app_private.category_assignments a on a.id = i.assignment_id and a.active
    join app_private.category_templates c on c.id = d.template_id and c.status = 'published'
    join app_private.deadline_types t on t.id = d.type_id and t.status = 'published'
    join app_private.profiles p on p.user_id = d.user_id and p.status = 'active'
    cross join lateral app_private.resolve_notification_rule(d.template_id, d.type_id) rule
  ),
  week as (
    select r.state, pg_catalog.count(*) as total
    from app_private.reminder_ledger r
    where r.scheduled_at >= p_now - interval '7 days' and r.scheduled_at <= p_now
    group by r.state
  )
  select pg_catalog.jsonb_build_object(
    'today', today,
    'users_total', (select pg_catalog.count(*) from app_private.profiles where status <> 'deleting'),
    'users_active', (select pg_catalog.count(*) from app_private.profiles where status = 'active'),
    'users_pending', (select pg_catalog.count(*) from app_private.profiles where status = 'pending'),
    'users_deactivated', (select pg_catalog.count(*) from app_private.profiles where status = 'deactivated'),
    'categories_published', (select pg_catalog.count(*) from app_private.category_templates where status = 'published'),
    'categories_archived', (select pg_catalog.count(*) from app_private.category_templates where status = 'archived'),
    'deadlines_total', (select pg_catalog.count(*) from visible),
    'deadlines_configured', (select pg_catalog.count(*) from visible where end_date is not null),
    'deadlines_urgent', (select pg_catalog.count(*) from visible
                         where end_date >= today and end_date - today <= lead_days),
    'deadlines_expired', (select pg_catalog.count(*) from visible where end_date < today),
    'reminders_sent_7d', coalesce((select pg_catalog.sum(total) from week
                                    where state in ('accepted', 'delivered', 'mixed')), 0),
    'reminders_failed_7d', coalesce((select pg_catalog.sum(total) from week where state = 'failed'), 0),
    'reminders_uncertain_7d', coalesce((select pg_catalog.sum(total) from week where state = 'uncertain'), 0),
    'reminders_waiting', (select pg_catalog.count(*) from app_private.reminder_ledger
                          where state in ('pending', 'leased', 'in_flight') and scheduled_at <= p_now),
    'devices_registered', (select pg_catalog.count(*) from app_private.device_installations
                           where user_id is not null and fcm_token is not null and permission_granted)
  ) into result;
  return result;
end;
$$;

-- Failed and uncertain reminders for operators, newest first.
create function app_private.admin_reminder_problems(p_before timestamptz, p_limit integer)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  page_size integer := least(greatest(coalesce(p_limit, 30), 1), 100);
begin
  perform app_private.require_admin();
  return coalesce((
    select pg_catalog.jsonb_agg(entry order by (entry ->> 'scheduled_at') desc, entry ->> 'id')
    from (
      select pg_catalog.jsonb_build_object(
        'id', r.id,
        'user_id', r.user_id,
        'account', coalesce(p.display_name, app_private.managed_email(r.user_id)),
        'deadline_id', r.deadline_id,
        'type_names', (select pg_catalog.jsonb_object_agg(tt.locale, tt.name)
                       from app_private.type_translations tt where tt.type_id = d.type_id),
        'local_day', r.local_day,
        'scheduled_at', pg_catalog.to_char(r.scheduled_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'state', r.state,
        'outcome', coalesce(r.outcome_code, (
          select dd.outcome_code from app_private.device_deliveries dd
          where dd.reminder_id = r.id and dd.outcome_code is not null
          order by dd.attempt_count desc, dd.id limit 1))
      ) as entry
      from app_private.reminder_ledger r
      join app_private.deadlines d on d.id = r.deadline_id
      join app_private.profiles p on p.user_id = r.user_id
      where r.state in ('failed', 'uncertain', 'mixed')
        and (p_before is null or r.scheduled_at < p_before)
      order by r.scheduled_at desc, r.id
      limit page_size
    ) page
  ), '[]'::jsonb);
end;
$$;

-- Audit log page with readable actor and target labels. Keyset paging by
-- (created_at, id) keeps pages stable while new entries arrive.
create function app_private.audit_log_page(p_before timestamptz, p_before_id uuid, p_limit integer)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  page_size integer := least(greatest(coalesce(p_limit, 30), 1), 100);
begin
  perform app_private.require_admin();
  if (p_before is null) <> (p_before_id is null) then
    raise exception using errcode = '22023', message = 'Invalid audit cursor';
  end if;
  return coalesce((
    select pg_catalog.jsonb_agg(entry order by (entry ->> 'created_at') desc, (entry ->> 'id') desc)
    from (
      select pg_catalog.jsonb_build_object(
        'id', l.id,
        'action', l.action,
        'actor_id', l.actor_id,
        'actor', case when l.actor_id is null then null
                      else coalesce(ap.display_name, app_private.managed_email(l.actor_id)) end,
        'target_type', l.target_type,
        'target_id', l.target_id,
        'target', case l.target_type
          when 'profile' then coalesce(tp.display_name, app_private.managed_email(l.target_id))
          when 'category_template' then (select tt.name from app_private.template_translations tt
                                         where tt.template_id = l.target_id and tt.locale = 'en')
          when 'deadline_type' then (select ty.name from app_private.type_translations ty
                                     where ty.type_id = l.target_id and ty.locale = 'en')
        end,
        'before', l.before_data,
        'after', l.after_data,
        'created_at', pg_catalog.to_char(l.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
      ) as entry
      from app_private.audit_logs l
      left join app_private.profiles ap on ap.user_id = l.actor_id
      left join app_private.profiles tp on tp.user_id = l.target_id and l.target_type = 'profile'
      where p_before is null or (l.created_at, l.id) < (p_before, p_before_id)
      order by l.created_at desc, l.id desc
      limit page_size
    ) page
  ), '[]'::jsonb);
end;
$$;

revoke all on function app_private.admin_overview(timestamptz) from public;
revoke all on function app_private.admin_reminder_problems(timestamptz, integer) from public;
revoke all on function app_private.audit_log_page(timestamptz, uuid, integer) from public;
grant execute on function app_private.admin_overview(timestamptz) to authenticated;
grant execute on function app_private.admin_reminder_problems(timestamptz, integer) to authenticated;
grant execute on function app_private.audit_log_page(timestamptz, uuid, integer) to authenticated;

create function api.admin_overview()
returns jsonb language sql set search_path = ''
as $$ select app_private.admin_overview(pg_catalog.now()); $$;

create function api.admin_reminder_problems(p_before timestamptz default null, p_limit integer default 30)
returns jsonb language sql set search_path = ''
as $$ select app_private.admin_reminder_problems(p_before, p_limit); $$;

create function api.audit_log_page(
  p_before timestamptz default null, p_before_id uuid default null, p_limit integer default 30
)
returns jsonb language sql set search_path = ''
as $$ select app_private.audit_log_page(p_before, p_before_id, p_limit); $$;

revoke all on function api.admin_overview() from public, anon;
revoke all on function api.admin_reminder_problems(timestamptz, integer) from public, anon;
revoke all on function api.audit_log_page(timestamptz, uuid, integer) from public, anon;
grant execute on function api.admin_overview() to authenticated;
grant execute on function api.admin_reminder_problems(timestamptz, integer) to authenticated;
grant execute on function api.audit_log_page(timestamptz, uuid, integer) to authenticated;

reset role;

commit;
