set local role smart_deadline_owner;

-- Provision slots for explicitly assigned deactivated accounts as catalog items
-- appear. Existing RLS still hides them until account access has been restored.
create or replace function app_private.materialize_deadline_slots(
  p_template_id uuid, p_owner_ids uuid[] default null
)
returns void
language sql
set search_path = ''
as $$
  insert into app_private.deadlines (user_id, template_id, instance_id, type_id)
  select i.user_id, i.template_id, i.id, t.id
  from app_private.category_instances i
  join app_private.category_assignments a on a.id = i.assignment_id
  join app_private.profiles p on p.user_id = i.user_id
  join app_private.category_templates c on c.id = i.template_id
  join app_private.deadline_types t on t.template_id = c.id
  where c.id = p_template_id
    and (p_owner_ids is null or i.user_id = any(p_owner_ids))
    and i.active and a.active and p.status in ('active', 'deactivated')
    and c.status = 'published' and t.status = 'published'
  on conflict (instance_id, type_id) do nothing;
$$;

create function api.catalog_snapshot()
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'id', instance.id,
      'icon', template.icon,
      'names', coalesce(
        case when instance.custom_name then (
          select pg_catalog.jsonb_object_agg(n.locale, n.name)
          from api.instance_translations n where n.instance_id = instance.id
        ) else (
          select pg_catalog.jsonb_object_agg(n.locale, n.name)
          from api.template_translations n where n.template_id = template.id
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
            ), '{}'::jsonb)
          )
          order by deadline_type.sort_order, deadline_type.id
        )
        from api.deadlines slot
        join api.deadline_types deadline_type on deadline_type.id = slot.type_id
        where slot.instance_id = instance.id and slot.user_id = instance.user_id
      ), '[]'::jsonb)
    )
    order by instance.sort_order, template.sort_order, instance.id
  ), '[]'::jsonb)
  from api.category_instances instance
  join api.category_templates template on template.id = instance.template_id
  where (select app_private.caller_role()) = 'user'
    and instance.user_id = (select app_private.request_user_id())
    and instance.active and template.status = 'published';
$$;

revoke all on function api.catalog_snapshot() from public, anon, authenticated, service_role;
grant execute on function api.catalog_snapshot() to authenticated;

-- Seed definitions only. Administrators choose who receives the categories and
-- can name multiple independent instances in all three supported languages.
do $$
declare
  template record;
  item record;
  template_id uuid;
  item_id uuid;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('smartdeadline.catalog', 0));

  for template in
    select * from (values
      ('vehicle', 10, 'car', 'Vehicle', 'Véhicule', 'المركبة'),
      ('home', 20, 'home', 'Home', 'Maison', 'المنزل'),
      ('university', 30, 'school', 'University', 'Université', 'الجامعة'),
      ('personal', 40, 'documents', 'Personal documents', 'Documents personnels', 'الوثائق الشخصية')
    ) as examples(key, sort_order, icon, en, fr, ar)
  loop
    insert into app_private.category_templates (status, icon, sort_order)
    values ('published', template.icon, template.sort_order)
    returning id into template_id;
    perform app_private.write_catalog_names('template', template_id, template.en, template.fr, template.ar);

    for item in
      select * from (values
        ('vehicle', 10, 'id', 'Vehicle registration', 'Carte grise', 'البطاقة الرمادية'),
        ('vehicle', 20, 'insurance', 'Vehicle insurance', 'Assurance automobile', 'التأمين على السيارة'),
        ('vehicle', 30, 'tools', 'Technical inspection', 'Visite technique', 'الفحص التقني'),
        ('vehicle', 40, 'payments', 'Annual vehicle tax', 'Vignette automobile', 'الضريبة السنوية على السيارات'),
        ('vehicle', 50, 'other', 'Other vehicle documents', 'Autres documents du véhicule', 'وثائق المركبة الأخرى'),
        ('home', 10, 'internet', 'Internet subscription', 'Abonnement Internet', 'اشتراك الإنترنت'),
        ('home', 20, 'water', 'Water bill', 'Facture d’eau', 'فاتورة الماء'),
        ('home', 30, 'electricity', 'Electricity bill', 'Facture d’électricité', 'فاتورة الكهرباء'),
        ('home', 40, 'insurance', 'Home insurance', 'Assurance habitation', 'التأمين على المنزل'),
        ('home', 50, 'payments', 'Rent', 'Loyer', 'الإيجار'),
        ('home', 60, 'other', 'Other household bills', 'Autres factures du foyer', 'فواتير المنزل الأخرى'),
        ('university', 10, 'payments', 'Semester 1 tuition', 'Frais du semestre 1', 'رسوم الفصل الدراسي الأول'),
        ('university', 20, 'payments', 'Semester 2 tuition', 'Frais du semestre 2', 'رسوم الفصل الدراسي الثاني'),
        ('university', 30, 'calendar', 'Registration fees', 'Frais d’inscription', 'رسوم التسجيل'),
        ('university', 40, 'calendar', 'Scholarship deadline', 'Date limite de bourse', 'آخر أجل للمنحة الدراسية'),
        ('university', 50, 'other', 'Other education obligations', 'Autres obligations universitaires', 'التزامات دراسية أخرى'),
        ('personal', 10, 'id', 'National ID', 'Carte nationale d’identité', 'البطاقة الوطنية للتعريف'),
        ('personal', 20, 'documents', 'Passport', 'Passeport', 'جواز السفر'),
        ('personal', 30, 'id', 'Driving licence', 'Permis de conduire', 'رخصة السياقة'),
        ('personal', 40, 'other', 'Other personal documents', 'Autres documents personnels', 'وثائق شخصية أخرى')
      ) as examples(template_key, sort_order, icon, en, fr, ar)
      where examples.template_key = template.key
    loop
      insert into app_private.deadline_types (template_id, status, icon, sort_order)
      values (template_id, 'published', item.icon, item.sort_order)
      returning id into item_id;
      perform app_private.write_catalog_names('type', item_id, item.en, item.fr, item.ar);
    end loop;
  end loop;

  -- Restore slots missed by catalog publications while assigned owners were inactive.
  perform app_private.materialize_deadline_slots(c.id)
  from app_private.category_templates c
  where c.status = 'published';
end;
$$;

reset role;
