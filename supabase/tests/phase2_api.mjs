import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const stack = 'phase2-verification';
const timeout = 15_000;
const project = mkdtempSync(join(tmpdir(), 'smartdeadline-phase2-'));
let passed = 0;

function cli(args, label) {
  try {
    return execFileSync('npx', ['--no-install', 'supabase', ...args], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
      timeout: 60_000,
    });
  } catch (error) {
    const code = String(error.stderr).match(/SQLSTATE\s+([0-9A-Z]{5})\b/)?.[1];
    const constraint = String(error.stderr).match(/constraint "([a-z0-9_]+)"/i)?.[1];
    const detail = [code, constraint].filter(Boolean).join(', ');
    throw new Error(`Local CLI command failed: ${label}${detail ? ' (' + detail + ')' : ''}`);
  }
}

function sql(statement, { readOnly = false } = {}) {
  const file = join(project, 'fixture.sql');
  writeFileSync(file, statement, { mode: 0o600 });
  const args = ['db', 'query', '--stack', stack, '--file', file, '--output-format', 'json'];
  if (readOnly) args.push('--read-only');
  const result = cli(args, readOnly ? 'read-only test query' : 'fixture setup');
  if (readOnly) return JSON.parse(result);
}

function pass(label) {
  passed += 1;
  console.log(`PASS ${passed}: ${label}`);
}

function uuid(value) {
  assert.match(value, /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i);
  return `'${value}'`;
}

function one(result, message) {
  assert.ok(result.ok, `${message} returned HTTP ${result.status} (${result.data?.code ?? 'none'})`);
  assert.equal(result.data.length, 1, `${message} should return exactly one row`);
  return result.data[0];
}

function success(result, message) {
  const code = result.data?.error_code ?? result.data?.code;
  const label = /^[a-z0-9_]{1,64}$/i.test(String(code ?? '')) ? code : 'none';
  assert.ok(result.ok, `${message} returned HTTP ${result.status} (${label})`);
  return result.data;
}

function denied(result, code) {
  assert.equal(result.ok, false, 'Protected operation unexpectedly succeeded');
  if (code) assert.equal(result.data?.code, code);
}

function totp(secret) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const bytes = [];
  let remaining = 0;
  let bits = 0;
  for (const character of secret.toUpperCase().replace(/=+$/, '')) {
    const digit = alphabet.indexOf(character);
    if (digit < 0) throw new Error('Unexpected MFA secret encoding');
    remaining = (remaining << 5) | digit;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      bytes.push((remaining >> bits) & 255);
    }
  }
  const timeStep = Buffer.alloc(8);
  timeStep.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30_000)));
  const digest = createHmac('sha1', Buffer.from(bytes)).update(timeStep).digest();
  return String((digest.readUInt32BE(digest.at(-1) & 15) & 0x7fffffff) % 1_000_000)
    .padStart(6, '0');
}

const id = Object.fromEntries([
  'templateA', 'templateB', 'typeA', 'typeB', 'assignmentA', 'assignmentB',
  'instanceA', 'instanceA2', 'instanceB', 'deadlineA', 'deadlineA2', 'deadlineB',
  'pendingA', 'acceptedA', 'pendingB', 'installationA', 'installationB', 'deliveryA', 'attemptA',
].map((name) => [name, uuid(randomUUID())]));

try {
  // Read credentials in memory from this named, disposable local stack only.
  const config = JSON.parse(cli(
    ['stack', 'status', '--stack', stack, '--env', '--output-format', 'json'],
    'inspect disposable local stack',
  ));
  const origin = new URL(config.API_URL);
  const database = new URL(config.DB_URL);
  for (const address of [origin, database]) {
    assert.equal(address.hostname, '127.0.0.1', 'Fixture requires the isolated loopback runtime');
  }
  const publishable = config.PUBLISHABLE_KEY ?? config.ANON_KEY;
  const service = config.SERVICE_ROLE_KEY ?? config.SECRET_KEY;
  assert.ok(publishable && service, 'Expected local Auth signing keys');

  async function request(path, { token, key = publishable, method = 'GET', body, schema = 'api' } = {}) {
    const headers = { apikey: key };
    if (token) headers.authorization = `Bearer ${token}`;
    if (path.startsWith('/rest/')) {
      headers['accept-profile'] = schema;
      headers['content-profile'] = schema;
    }
    if (body !== undefined) headers['content-type'] = 'application/json';
    const response = await fetch(new URL(path, origin), {
      method,
      headers,
      redirect: 'error',
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(timeout),
    });
    const text = await response.text();
    let data = null;
    if (text) {
      try {
        data = JSON.parse(text);
      } catch {
        // Error output can contain service internals. Report status only.
      }
    }
    return { ok: response.ok, status: response.status, data };
  }

  const rpc = (token, name, body) => request(`/rest/v1/rpc/${name}`, { token, method: 'POST', body });
  const rows = (token, name, query = '') => request(`/rest/v1/${name}?select=*${query}`, { token });
  const filter = (column, value) => `&${column}=eq.${value.slice(1, -1)}`;

  async function createUser(label, metadata = {}) {
    const email = `${label}-${randomUUID()}@example.test`;
    const password = `Sd-!${randomBytes(24).toString('base64url')}`;
    const user = success(await request('/auth/v1/admin/users', {
      key: service,
      token: service,
      method: 'POST',
      body: { email, password, email_confirm: true, user_metadata: metadata },
    }), `Create fixture user ${label}`);
    const session = success(await request('/auth/v1/token?grant_type=password', {
      method: 'POST',
      body: { email, password },
    }), `Sign in fixture user ${label}`);
    assert.ok(session.access_token, 'Auth did not issue an access token');
    return { id: uuid(user.id), token: session.access_token };
  }

  const a = await createUser('phase2-a', { role: 'admin' });
  const b = await createUser('phase2-b');
  const admin = await createUser('phase2-admin');

  sql(`
    do $fixtures$
    begin
    insert into app_private.profiles(user_id, status, language, display_name) values
      (${a.id}, 'active', 'ar', 'Test user A'),
      (${b.id}, 'active', 'fr', 'Test user B'),
      (${admin.id}, 'active', 'en', 'Test administrator');
    insert into app_private.user_roles(user_id, role) values
      (${a.id}, 'user'), (${b.id}, 'user'), (${admin.id}, 'admin');
    insert into app_private.category_templates(id, status, icon, sort_order) values
      (${id.templateA}, 'published', 'test', 0), (${id.templateB}, 'published', 'test', 0);
    insert into app_private.template_translations(template_id, locale, name)
      select template_id, locale, fixture_name
      from (values (${id.templateA}::uuid, 'Fixture A'), (${id.templateB}::uuid, 'Fixture B'))
        as fixtures(template_id, fixture_name)
      cross join (values ('en'), ('fr'), ('ar')) as languages(locale);
    insert into app_private.deadline_types(id, template_id, status, icon, sort_order) values
      (${id.typeA}, ${id.templateA}, 'published', 'test', 0),
      (${id.typeB}, ${id.templateB}, 'published', 'test', 0);
    insert into app_private.type_translations(type_id, locale, name)
      select type_id, locale, fixture_name
      from (values (${id.typeA}::uuid, 'Type A'), (${id.typeB}::uuid, 'Type B'))
        as fixtures(type_id, fixture_name)
      cross join (values ('en'), ('fr'), ('ar')) as languages(locale);
    insert into app_private.category_assignments(id, user_id, template_id, active) values
      (${id.assignmentA}, ${a.id}, ${id.templateA}, true),
      (${id.assignmentB}, ${b.id}, ${id.templateB}, true);
    insert into app_private.category_instances(id, assignment_id, user_id, template_id, active, custom_name) values
      (${id.instanceA}, ${id.assignmentA}, ${a.id}, ${id.templateA}, true, false),
      (${id.instanceA2}, ${id.assignmentA}, ${a.id}, ${id.templateA}, true, false),
      (${id.instanceB}, ${id.assignmentB}, ${b.id}, ${id.templateB}, true, false);
    insert into app_private.deadlines(id, user_id, template_id, instance_id, type_id) values
      (${id.deadlineA}, ${a.id}, ${id.templateA}, ${id.instanceA}, ${id.typeA}),
      (${id.deadlineA2}, ${a.id}, ${id.templateA}, ${id.instanceA2}, ${id.typeA});
    insert into app_private.deadlines
      (id, user_id, template_id, instance_id, type_id, start_date, end_date, date_revision, write_version)
    values
      (${id.deadlineB}, ${b.id}, ${id.templateB}, ${id.instanceB}, ${id.typeB}, date '2029-12-01', date '2099-12-12', 1, 1);
    end;
    $fixtures$;
  `);

  denied(await rows(undefined, 'deadlines'));
  const aRows = success(await rows(a.token, 'deadlines'), 'Read A deadlines');
  const bRows = success(await rows(b.token, 'deadlines'), 'Read B deadlines');
  assert.deepEqual(new Set(aRows.map((row) => uuid(row.id))), new Set([id.deadlineA, id.deadlineA2]));
  assert.equal(uuid(bRows[0].id), id.deadlineB);
  assert.equal(bRows.length, 1);
  const aProfile = one(await rows(a.token, 'profiles'), 'Read A profile');
  assert.equal(aProfile.role, 'user', 'User-editable Auth metadata cannot grant admin');
  assert.equal(uuid(one(await rows(a.token, 'category_templates'), 'Read assigned category').id), id.templateA);
  assert.equal(uuid(one(await rows(a.token, 'deadline_types'), 'Read assigned type').id), id.typeA);
  assert.equal(success(await rows(a.token, 'category_instances'), 'Read A instances').length, 2);
  pass('anonymous access, cross-owner visibility and user metadata escalation');

  denied(await request(`/rest/v1/deadlines?id=eq.${id.deadlineA.slice(1, -1)}`, {
    token: a.token,
    method: 'PATCH',
    body: { start_date: '2099-12-01' },
  }));
  denied(await request(`/rest/v1/profiles?user_id=eq.${a.id.slice(1, -1)}`, {
    token: a.token,
    method: 'PATCH',
    body: { status: 'active', role: 'admin' },
  }));
  denied(await request('/rest/v1/device_installations?select=*', { token: a.token, schema: 'app_private' }));
  pass('raw protected-column writes and the private schema are inaccessible');

  const endDate = (token, deadline, revision, date) => rpc(token, 'set_deadline_end_date', {
    p_deadline_id: deadline.slice(1, -1), p_expected_revision: revision, p_end_date: date,
  });
  denied(await endDate(b.token, id.deadlineA, 0, '2099-12-12'), '42501');
  denied(await endDate(a.token, id.deadlineA, 0, '1999-01-01'), '22023');
  const dateResult = sql("select (clock_timestamp() at time zone 'Africa/Casablanca')::date::text as today;", { readOnly: true });
  const today = (dateResult.rows ?? dateResult)[0].today;
  const configured = success(await endDate(a.token, id.deadlineA, 0, '2099-12-12'), 'First end date');
  assert.equal(configured.start_date, today);
  assert.equal(configured.end_date, '2099-12-12');
  assert.equal(configured.date_revision, 1);
  assert.deepEqual(success(await rows(a.token, 'renewal_history'), 'Read first-save history'), []);
  assert.equal(one(await rows(a.token, 'deadlines', filter('id', id.deadlineA2)), 'Read independent slot').end_date, null);
  pass('initial Casablanca start date, past-date rejection and independent slots');

  sql(`
    do $reminders$
    begin
    update app_private.deadlines set start_date = date '${today}' - 1 where id = ${id.deadlineA};
    insert into app_private.reminder_ledger
      (id, user_id, deadline_id, date_revision, local_day, scheduled_at, state)
    values
      (${id.pendingA}, ${a.id}, ${id.deadlineA}, 1, date '2099-12-11', clock_timestamp(), 'pending'),
      (${id.acceptedA}, ${a.id}, ${id.deadlineA}, 1, date '2099-12-12', clock_timestamp(), 'accepted'),
      (${id.pendingB}, ${b.id}, ${id.deadlineB}, 1, date '2099-12-11', clock_timestamp(), 'pending');
    insert into app_private.device_installations(id, proof_digest, user_id)
      values
        (${id.installationA}, decode(repeat('00', 32), 'hex'), ${a.id}),
        (${id.installationB}, decode(repeat('aa', 32), 'hex'), ${b.id});
    insert into app_private.device_deliveries
      (id, reminder_id, installation_id, date_revision, binding_generation, state, lease_owner, lease_until)
    values
      (${id.deliveryA}, ${id.pendingA}, ${id.installationA}, 1, 0, 'leased', gen_random_uuid(), now() + interval '5 minutes');
    insert into app_private.delivery_attempts
      (id, delivery_id, attempt_number, date_revision, binding_generation, locale, title, body)
    values
      (${id.attemptA}, ${id.deliveryA}, 1, 1, 0, 'ar', 'Test title', 'Test body');
      begin
        insert into app_private.deadlines(user_id, template_id, instance_id, type_id)
          values (${b.id}, ${id.templateB}, ${id.instanceA}, ${id.typeB});
        raise exception 'A foreign-owner deadline unexpectedly passed its constraint';
      exception when foreign_key_violation then
        null;
      end;
      begin
        update app_private.deadlines set end_date = 'infinity'::date where id = ${id.deadlineA};
        raise exception 'An infinite deadline date unexpectedly passed its constraint';
      exception when check_violation then
        null;
      end;
      begin
        insert into app_private.reminder_ledger(user_id, deadline_id, date_revision, local_day, scheduled_at, state)
          values (${a.id}, ${id.deadlineA}, 1, date '2099-12-11', clock_timestamp(), 'pending');
        raise exception 'A duplicate daily reminder unexpectedly passed its constraint';
      exception when unique_violation then
        null;
      end;
      begin
        insert into app_private.device_deliveries(reminder_id, installation_id, date_revision, binding_generation)
          values (${id.pendingA}, ${id.installationB}, 1, 0);
        raise exception 'A foreign-owner installation unexpectedly passed delivery binding validation';
      exception when check_violation then
        null;
      end;
    end;
    $reminders$;
  `);
  const priorStart = one(await rows(a.token, 'deadlines', filter('id', id.deadlineA)), 'Read pre-renewal start').start_date;
  assert.notEqual(priorStart, today);
  pass('database rejects cross-owner slots and installation bindings, infinite dates and duplicate reminder days');
  sql(`
    alter table app_private.renewal_history add constraint phase2_test_reject_history
      check (deadline_id <> ${id.deadlineA}::uuid or new_end_date <> date '2103-12-13') not valid;
  `);
  try {
    denied(await endDate(a.token, id.deadlineA, 1, '2103-12-13'), '23514');
  } finally {
    sql('alter table app_private.renewal_history drop constraint phase2_test_reject_history;');
  }
  const afterRollback = one(await rows(a.token, 'deadlines', filter('id', id.deadlineA)), 'Read rolled-back renewal');
  assert.equal(afterRollback.end_date, configured.end_date);
  assert.equal(afterRollback.date_revision, configured.date_revision);
  assert.equal(one(await rows(a.token, 'notification_attempts', filter('id', id.attemptA)), 'Read rolled-back attempt').state, 'prepared');
  pass('late history insertion failure rolls back dates and prepared-delivery cancellation');

  denied(await endDate(a.token, id.deadlineA, 0, '2101-12-12'), '40001');
  denied(await endDate(a.token, id.deadlineA, 1, '1999-01-01'), '22023');
  const unchanged = success(await endDate(a.token, id.deadlineA, 0, '2099-12-12'), 'Replay acknowledged date');
  assert.equal(unchanged.write_version, configured.write_version);
  assert.equal(unchanged.start_date, priorStart);
  assert.equal(one(await rows(a.token, 'notification_history', filter('id', id.pendingA)), 'Read pending work').state, 'pending');
  assert.deepEqual(success(await rows(a.token, 'renewal_history'), 'Read failed-renewal history'), []);
  pass('failed and unchanged renewals preserve dates, history and pending work');

  const concurrent = await Promise.all([
    endDate(a.token, id.deadlineA, 1, '2100-12-12'),
    endDate(a.token, id.deadlineA, 1, '2101-12-12'),
  ]);
  assert.equal(concurrent.filter((result) => result.ok).length, 1, 'Exactly one changed concurrent save must win');
  denied(concurrent.find((result) => !result.ok), '40001');
  const renewed = concurrent.find((result) => result.ok).data;
  assert.equal(renewed.date_revision, 2);
  assert.equal(renewed.start_date, today);
  const history = one(await rows(a.token, 'renewal_history'), 'Read renewal history');
  assert.equal(history.old_start_date, priorStart);
  assert.equal(history.old_end_date, configured.end_date);
  assert.equal(history.new_end_date, renewed.end_date);
  assert.deepEqual(success(await rows(b.token, 'renewal_history', filter('deadline_id', id.deadlineA)), 'Read unrelated history'), []);
  assert.equal(one(await rows(a.token, 'notification_history', filter('id', id.pendingA)), 'Read cancelled work').state, 'cancelled');
  assert.equal(one(await rows(a.token, 'notification_history', filter('id', id.acceptedA)), 'Read accepted work').state, 'accepted');
  assert.equal(one(await rows(b.token, 'notification_history', filter('id', id.pendingB)), 'Read unrelated pending work').state, 'pending');
  assert.deepEqual(success(await rows(b.token, 'notification_history', filter('id', id.pendingA)), 'Read unrelated ledger'), []);
  assert.equal(one(await rows(a.token, 'notification_attempts', filter('id', id.attemptA)), 'Read invalidated attempt').state, 'cancelled');
  assert.deepEqual(success(await rows(b.token, 'notification_attempts', filter('id', id.attemptA)), 'Read unrelated attempt'), []);
  denied(await request('/rest/v1/renewal_history', {
    token: a.token, method: 'PATCH', body: { new_end_date: '1999-01-01' },
  }));
  pass('atomic concurrent renewal, archived dates and revision-scoped cancellation');

  success(await rpc(a.token, 'set_language', { p_language: 'en' }), 'Save locale');
  assert.equal(one(await rows(a.token, 'profiles'), 'Read changed locale').language, 'en');
  const afterLocale = one(await rows(a.token, 'deadlines', filter('id', id.deadlineA)), 'Read unchanged dates');
  assert.equal(afterLocale.date_revision, renewed.date_revision);
  assert.equal(afterLocale.start_date, renewed.start_date);
  pass('language updates preserve start date and date revision');

  const denyAdminSave = {
    p_template_id: null, p_status: 'published', p_icon: 'fixture', p_sort_order: 0,
    p_name_en: 'English', p_name_fr: 'Français', p_name_ar: 'العربية',
  };
  denied(await rpc(a.token, 'save_category_template', denyAdminSave), '42501');
  denied(await rpc(admin.token, 'save_category_template', denyAdminSave), '42501');
  const unverifiedAdmin = await rows(admin.token, 'deadlines');
  if (unverifiedAdmin.ok) assert.deepEqual(unverifiedAdmin.data, []);
  else assert.ok([401, 403].includes(unverifiedAdmin.status));
  const factor = success(await request('/auth/v1/factors', {
    token: admin.token, method: 'POST', body: { factor_type: 'totp', friendly_name: 'Phase 2 test' },
  }), 'Enroll local administrator MFA');
  const factorPath = `/auth/v1/factors/${factor.id}`;
  const challenge = success(await request(`${factorPath}/challenge`, {
    token: admin.token, method: 'POST', body: {},
  }), 'Challenge local administrator MFA');
  const elevated = success(await request(`${factorPath}/verify`, {
    token: admin.token, method: 'POST', body: { challenge_id: challenge.id, code: totp(factor.totp.secret) },
  }), 'Verify local administrator MFA');
  const claims = JSON.parse(Buffer.from(elevated.access_token.split('.')[1], 'base64url').toString());
  assert.equal(claims.aal, 'aal2');
  one(await rows(elevated.access_token, 'deadlines', filter('id', id.deadlineA)), 'Read A as verified admin');
  one(await rows(elevated.access_token, 'deadlines', filter('id', id.deadlineB)), 'Read B as verified admin');
  denied(await rpc(elevated.access_token, 'save_category_template', { ...denyAdminSave, p_name_ar: '' }));
  const template = success(await rpc(elevated.access_token, 'save_category_template', denyAdminSave), 'Publish complete translations');
  assert.equal(uuid(one(await rows(elevated.access_token, 'category_templates', filter('id', uuid(template))), 'Read published template').id), uuid(template));
  pass('live AAL2 enforcement and atomic three-language publication');

  const details = success(await rpc(elevated.access_token, 'update_deadline_details', {
    p_deadline_id: id.deadlineA.slice(1, -1),
    p_expected_version: renewed.write_version,
    p_amount_mad: 42,
    p_notes: 'Phase 2 fixture details',
  }), 'Update deadline details');
  assert.equal(details.start_date, renewed.start_date);
  assert.equal(details.end_date, renewed.end_date);
  assert.equal(details.date_revision, renewed.date_revision);
  assert.equal(details.write_version, renewed.write_version + 1);
  pass('admin details edit preserves protected renewal fields');

  const rule = (token, deadline) => rpc(token, 'effective_deadline_rule', {
    p_deadline_id: deadline.slice(1, -1),
  });
  const ruleParams = {
    p_scope: 'template', p_scope_id: id.templateA.slice(1, -1),
    p_lead_days: 5, p_local_minute: 480, p_repeat_daily: true, p_overdue_days: 0,
    p_priority: 'normal',
  };
  assert.equal(one(await rule(a.token, id.deadlineA), 'Read global rule').scope, 'global');
  assert.deepEqual(success(await rule(b.token, id.deadlineA), 'Query another owner’s rule'), []);
  denied(await rpc(a.token, 'save_notification_rule', ruleParams), '42501');
  success(await rpc(elevated.access_token, 'save_notification_rule', ruleParams), 'Save template rule');
  const templateRule = one(await rule(a.token, id.deadlineA), 'Read template rule');
  assert.equal(templateRule.scope, 'template');
  assert.equal(templateRule.lead_days, 5);
  const typeParams = {
    ...ruleParams, p_scope: 'type', p_scope_id: id.typeA.slice(1, -1),
    p_lead_days: 1, p_local_minute: 420,
  };
  success(await rpc(elevated.access_token, 'save_notification_rule', typeParams), 'Save deadline type rule');
  const typeRule = one(await rule(a.token, id.deadlineA), 'Read deadline type rule');
  assert.equal(typeRule.scope, 'type');
  assert.equal(typeRule.lead_days, 1);
  assert.equal(one(await rule(b.token, id.deadlineB), 'Read unaffected rule').scope, 'global');
  success(await rpc(elevated.access_token, 'remove_notification_rule', {
    p_scope: typeParams.p_scope, p_scope_id: typeParams.p_scope_id,
  }), 'Remove deadline type rule');
  assert.equal(one(await rule(a.token, id.deadlineA), 'Read fallback rule').scope, 'template');
  success(await rpc(elevated.access_token, 'remove_notification_rule', {
    p_scope: ruleParams.p_scope, p_scope_id: ruleParams.p_scope_id,
  }), 'Remove template rule');
  assert.equal(one(await rule(a.token, id.deadlineA), 'Read restored global rule').scope, 'global');
  pass('authorized effective rules inherit from type, template and global precedence');

  const asAdmin = (name, body) => rpc(elevated.access_token, name, body);
  const assignment = {
    p_template_id: template, p_user_ids: [a.id.slice(1, -1)],
    p_all: false, p_active: true, p_preview: true,
  };
  const preview = success(await asAdmin('set_category_assignments', assignment), 'Preview selected assignment');
  assert.deepEqual(preview.owner_ids.map(uuid), [a.id]);
  assert.deepEqual(success(await rows(a.token, 'category_templates', filter('id', uuid(template))), 'Read preview-only template'), []);
  success(await asAdmin('set_category_assignments', { ...assignment, p_preview: false }), 'Assign selected owner');
  const assigned = one(await rows(a.token, 'category_assignments', filter('template_id', uuid(template))), 'Read selected assignment');
  assert.deepEqual(success(await rows(b.token, 'category_templates', filter('id', uuid(template))), 'Read unassigned template'), []);
  const firstDestination = one(await rows(a.token, 'category_instances', filter('template_id', uuid(template))), 'Read default inherited instance');
  const otherDestination = success(await asAdmin('save_category_instance', {
    p_instance_id: null, p_assignment_id: assigned.id, p_active: true, p_sort_order: 1,
    p_custom_name: false, p_name_en: null, p_name_fr: null, p_name_ar: null,
  }), 'Create second inherited instance');
  const move = {
    p_type_id: id.typeA.slice(1, -1), p_target_template_id: template, p_preview: false,
    p_instance_map: {
      [id.instanceA.slice(1, -1)]: firstDestination.id,
      [id.instanceA2.slice(1, -1)]: otherDestination,
    },
  };
  denied(await asAdmin('move_deadline_type', {
    ...move, p_instance_map: { ...move.p_instance_map, [id.instanceA.slice(1, -1)]: id.instanceB.slice(1, -1) },
  }), '22023');
  assert.equal(one(await rows(a.token, 'deadlines', filter('id', id.deadlineA)), 'Read source after bad move').template_id, id.templateA.slice(1, -1));
  success(await asAdmin('move_deadline_type', move), 'Move type retaining its deadline identities');
  const moved = one(await rows(a.token, 'deadlines', filter('id', id.deadlineA)), 'Read moved deadline');
  assert.equal(moved.template_id, template);
  assert.equal(moved.instance_id, firstDestination.id);
  assert.equal(moved.end_date, renewed.end_date);
  assert.equal(moved.date_revision, renewed.date_revision);
  const type = {
    p_type_id: move.p_type_id, p_template_id: template, p_status: 'archived', p_icon: 'test',
    p_sort_order: 0, p_name_en: 'Type A', p_name_fr: 'Type A', p_name_ar: 'Type A',
  };
  success(await asAdmin('save_deadline_type', type), 'Archive configured type');
  assert.deepEqual(success(await rows(a.token, 'deadlines', filter('id', id.deadlineA)), 'Read archived deadline'), []);
  assert.equal(one(await rows(a.token, 'renewal_history'), 'Read retained archive history').id, history.id);
  denied(await asAdmin('delete_catalog_item', { p_kind: 'type', p_id: move.p_type_id }), '23503');
  success(await asAdmin('save_deadline_type', { ...type, p_status: 'published' }), 'Restore archived type');
  assert.equal(one(await rows(a.token, 'deadlines', filter('id', id.deadlineA)), 'Read restored deadline').end_date, renewed.end_date);
  pass('selected assignment preview, owner-safe move, archive and identity-preserving restore');

  sql(`update app_private.profiles set status = 'deactivated' where user_id = ${a.id};`);
  const inactive = await rows(a.token, 'deadlines');
  if (inactive.ok) assert.deepEqual(inactive.data, []);
  else assert.ok([401, 403].includes(inactive.status));
  denied(await endDate(a.token, id.deadlineA, 2, '2102-12-12'), '42501');
  pass('existing token loses access immediately after deactivation');

  success(await request('/auth/v1/logout?scope=local', {
    token: b.token, method: 'POST',
  }), 'Revoke the active fixture session');
  const revoked = await rows(b.token, 'deadlines');
  if (revoked.ok) assert.deepEqual(revoked.data, []);
  else assert.ok([401, 403].includes(revoked.status));
  denied(await endDate(b.token, id.deadlineB, 1, '2102-12-12'), '42501');
  pass('revoked managed Auth session loses access through its existing token');

  console.log(`Phase 2 direct API verification passed (${passed} groups).`);
} catch (error) {
  console.error(`Phase 2 direct API verification failed after ${passed} groups: ${error.message}`);
  process.exitCode = 1;
} finally {
  rmSync(project, { recursive: true, force: true });
}
