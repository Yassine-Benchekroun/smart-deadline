-- Encrypt free-text notes at rest (deadlines and renewal history).
--
-- Notes are the only free text users type about their own documents, so they
-- get an extra layer on top of the disk encryption Supabase already applies.
-- The data key is a random 256-bit value generated inside the database and kept
-- in Supabase Vault, whose root key lives outside the database. No key is ever
-- written to Git, the app, or a migration file. Database dumps and backups hold
-- only ciphertext for these columns.
--
-- Format: 'enc:v1:' || base64(OpenPGP symmetric message, AES-256, SHA-512 S2K,
-- with integrity check). The 'v1' prefix leaves room for key rotation.

-- 1. Data key, created once, inside the database.
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'smart_deadline_notes_key') then
    perform vault.create_secret(
      pg_catalog.encode(extensions.gen_random_bytes(32), 'hex'),
      'smart_deadline_notes_key',
      'Data key for encrypted deadline notes. Never export.'
    );
  end if;
end;
$$;

-- 2. Key access and seal/open helpers. Owned by the migration role (which can
-- read Vault). Nobody else may read the key directly.
create or replace function app_private.notes_key()
returns text
language sql stable security definer
set search_path = ''
as $$
  select s.decrypted_secret from vault.decrypted_secrets s
  where s.name = 'smart_deadline_notes_key';
$$;
revoke all on function app_private.notes_key() from public, anon, authenticated, service_role;

create or replace function app_private.seal_text(p_value text)
returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  key text;
begin
  if p_value is null or p_value like 'enc:v1:%' then
    return p_value;
  end if;
  key := app_private.notes_key();
  if key is null then
    raise exception using errcode = '55000', message = 'Notes encryption key is missing';
  end if;
  return 'enc:v1:' || pg_catalog.translate(pg_catalog.encode(
    extensions.pgp_sym_encrypt(p_value, key,
      'cipher-algo=aes256, compress-algo=0, s2k-digest-algo=sha512'),
    'base64'), E'\n', '');
end;
$$;

create or replace function app_private.open_text(p_value text)
returns text
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if p_value is null or p_value not like 'enc:v1:%' then
    return p_value;
  end if;
  return extensions.pgp_sym_decrypt(
    pg_catalog.decode(pg_catalog.substr(p_value, 8), 'base64'), app_private.notes_key(),
    'cipher-algo=aes256');
end;
$$;

revoke all on function app_private.seal_text(text) from public, anon, authenticated, service_role;
revoke all on function app_private.open_text(text) from public, anon, authenticated, service_role;
-- The api views are security_invoker, so signed-in users decrypt through them.
-- RLS still decides which rows they can see; app_private is not exposed over HTTP.
grant execute on function app_private.open_text(text) to authenticated, service_role;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'smart_deadline_owner') then
    grant execute on function app_private.seal_text(text) to smart_deadline_owner;
    grant execute on function app_private.open_text(text) to smart_deadline_owner;
  end if;
end;
$$;

-- 3. Encrypt on every write, whoever writes.
create or replace function app_private.seal_notes()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  new.notes := app_private.seal_text(new.notes);
  return new;
end;
$$;
revoke all on function app_private.seal_notes() from public, anon, authenticated, service_role;

alter table app_private.deadlines drop constraint if exists deadlines_notes_check;
alter table app_private.renewal_history drop constraint if exists renewal_history_notes_check;

drop trigger if exists seal_deadline_notes on app_private.deadlines;
create trigger seal_deadline_notes before insert or update of notes on app_private.deadlines
  for each row execute function app_private.seal_notes();
drop trigger if exists seal_renewal_notes on app_private.renewal_history;
create trigger seal_renewal_notes before insert or update of notes on app_private.renewal_history
  for each row execute function app_private.seal_notes();

-- Encrypt anything already stored, then require ciphertext from now on.
update app_private.deadlines set notes = notes where notes is not null and notes not like 'enc:v1:%';
update app_private.renewal_history set notes = notes where notes is not null and notes not like 'enc:v1:%';
alter table app_private.deadlines add constraint deadlines_notes_encrypted
  check (notes is null or (notes like 'enc:v1:%' and length(notes) <= 24000));
alter table app_private.renewal_history add constraint renewal_history_notes_encrypted
  check (notes is null or (notes like 'enc:v1:%' and length(notes) <= 24000));

-- 4. Reads decrypt. Same columns, same names, so the app needs no change.
create or replace view api.deadlines with (security_invoker = true) as
  select id, user_id, template_id, instance_id, type_id, start_date, end_date,
    date_revision, write_version, amount_mad, app_private.open_text(notes) as notes,
    created_at, updated_at, renewed_at
  from app_private.deadlines;

create or replace view api.renewal_history with (security_invoker = true) as
  select id, user_id, deadline_id, old_start_date, old_end_date, new_start_date, new_end_date,
    old_revision, new_revision, actor_id, accepted_at, amount_mad, app_private.open_text(notes) as notes
  from app_private.renewal_history;

-- 5. Mutations compare and return plaintext to the caller.
create or replace function app_private.deadline_json(p_row app_private.deadlines)
returns jsonb
language sql stable
set search_path = ''
as $$
  select pg_catalog.to_jsonb(p_row)
    || pg_catalog.jsonb_build_object('notes', app_private.open_text(p_row.notes));
$$;
revoke all on function app_private.deadline_json(app_private.deadlines) from public, anon, authenticated, service_role;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'smart_deadline_owner') then
    grant execute on function app_private.deadline_json(app_private.deadlines) to smart_deadline_owner;
  end if;
end;
$$;

create or replace function app_private.update_deadline_details(
  p_deadline_id uuid, p_expected_version bigint, p_amount_mad numeric, p_notes text
)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  before_row app_private.deadlines;
  after_row app_private.deadlines;
  before_notes text;
begin
  before_row := app_private.lock_deadline(p_deadline_id);
  if p_expected_version is distinct from before_row.write_version then
    raise exception using errcode = '40001', message = 'Deadline write version changed';
  end if;
  if p_amount_mad is not null and
      (p_amount_mad not between 0 and 999999999999.99 or p_amount_mad <> pg_catalog.trunc(p_amount_mad, 2)) then
    raise exception using errcode = '22023', message = 'Amount must be a valid nonnegative MAD value';
  end if;
  if pg_catalog.char_length(p_notes) > 4000 then
    raise exception using errcode = '22023', message = 'Notes exceed the allowed length';
  end if;
  before_notes := app_private.open_text(before_row.notes);
  if p_amount_mad is not distinct from before_row.amount_mad and p_notes is not distinct from before_notes then
    return app_private.deadline_json(before_row);
  end if;

  update app_private.deadlines
    set amount_mad = p_amount_mad, notes = p_notes, write_version = before_row.write_version + 1,
        updated_at = pg_catalog.clock_timestamp()
    where id = before_row.id
    returning * into after_row;

  if app_private.caller_role() = 'admin' then
    insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
    values (app_private.request_user_id(), 'deadline_details_saved', 'deadline', before_row.id,
      pg_catalog.jsonb_build_object('write_version', before_row.write_version),
      pg_catalog.jsonb_build_object('write_version', after_row.write_version,
        'amount_changed', before_row.amount_mad is distinct from after_row.amount_mad,
        'notes_changed', before_notes is distinct from p_notes));
  end if;
  perform app_private.mark_changed(after_row.user_id);
  return app_private.deadline_json(after_row);
end;
$$;

create or replace function app_private.write_deadline_date(
  p_deadline_id uuid, p_expected_revision bigint, p_end_date date, p_clock timestamptz
)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  before_row app_private.deadlines;
  after_row app_private.deadlines;
  accepted timestamptz;
  business_day date;
begin
  before_row := app_private.lock_deadline(p_deadline_id);
  if p_end_date is null or p_end_date not between date '0001-01-01' and date '9999-12-31' then
    raise exception using errcode = '22023', message = 'A finite end date is required';
  end if;
  if p_end_date = before_row.end_date then
    return app_private.deadline_json(before_row);
  end if;
  if p_expected_revision is distinct from before_row.date_revision then
    raise exception using errcode = '40001', message = 'Deadline revision changed';
  end if;

  accepted := coalesce(p_clock, pg_catalog.clock_timestamp());
  business_day := app_private.casablanca_date(accepted);
  if p_end_date < business_day then
    raise exception using errcode = '22023', message = 'End date cannot precede the Casablanca acceptance date';
  end if;

  perform app_private.cancel_pending_reminders(before_row.id);
  delete from app_private.deadline_dispatch_state where deadline_id = before_row.id;
  update app_private.deadlines
    set start_date = business_day, end_date = p_end_date,
        date_revision = before_row.date_revision + 1, write_version = before_row.write_version + 1,
        updated_at = accepted, renewed_at = case when before_row.end_date is not null then accepted end
    where id = before_row.id
    returning * into after_row;

  if before_row.end_date is not null then
    -- before_row.notes is already ciphertext; the trigger leaves it as is.
    insert into app_private.renewal_history
      (user_id, deadline_id, old_start_date, old_end_date, new_start_date, new_end_date,
       old_revision, new_revision, actor_id, accepted_at, amount_mad, notes)
    values
      (before_row.user_id, before_row.id, before_row.start_date, before_row.end_date,
       after_row.start_date, after_row.end_date, before_row.date_revision, after_row.date_revision,
       app_private.request_user_id(), accepted, before_row.amount_mad, before_row.notes);
  end if;

  if app_private.caller_role() = 'admin' then
    insert into app_private.audit_logs (actor_id, action, target_type, target_id, before_data, after_data)
    values (app_private.request_user_id(), 'deadline_date_saved', 'deadline', before_row.id,
      pg_catalog.jsonb_build_object('start_date', before_row.start_date, 'end_date', before_row.end_date,
                                   'date_revision', before_row.date_revision),
      pg_catalog.jsonb_build_object('start_date', after_row.start_date, 'end_date', after_row.end_date,
                                   'date_revision', after_row.date_revision));
  end if;
  perform app_private.mark_changed(after_row.user_id);
  return app_private.deadline_json(after_row);
end;
$$;
