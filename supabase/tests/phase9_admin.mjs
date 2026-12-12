import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { denied, localAuthFixture, success } from './local_auth_fixture.mjs';

// Phase 9: administrator read models (overview, reminder problems, audit log).

let fixture;
let passed = 0;

function pass(label) {
  console.log(`PASS ${++passed}: ${label}`);
}

const rawId = ({ id }) => id.slice(1, -1);
const stack = process.env.SMART_DEADLINE_TEST_STACK ?? 'phase9-verification';
const addDays = (day, days) => {
  const date = new Date(`${day}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString().slice(0, 10);
};

try {
  fixture = localAuthFixture(stack);
  const { createUser, elevate, request, rpc, serviceKey } = fixture;
  const service = (name, body) => request(`/rest/v1/rpc/${name}`, {
    key: serviceKey, token: serviceKey, method: 'POST', body,
  });

  const alice = await createUser('phase9-admin-alice');
  const bob = await createUser('phase9-admin-bob');
  const operator = await createUser('phase9-admin-operator');
  for (const [account, language] of [[alice, 'en'], [bob, 'fr'], [operator, 'en']]) {
    success(await rpc(account.token, 'complete_onboarding', { p_language: language }), 'Onboard fixture');
  }
  fixture.sql(`update app_private.user_roles set role = 'admin' where user_id = ${operator.id};`);

  // Access: the read models need a verified administrator.
  for (const name of ['admin_overview', 'admin_reminder_problems', 'audit_log_page']) {
    denied(await rpc(alice.token, name, {}), '42501');
    denied(await rpc(operator.token, name, {}), '42501');
    denied(await request(`/rest/v1/rpc/${name}`, { method: 'POST', body: {} }));
  }
  pass('regular users, unverified administrators and anonymous callers are refused');

  const admin = (await elevate(operator.token, 'Phase 9 admin')).access_token;
  const adminCall = (operation, body = {}) => rpc(admin, operation, body);
  const before = success(await adminCall('admin_overview'), 'Read overview');

  const car = success(await adminCall('save_category_template', {
    p_template_id: null, p_status: 'published', p_icon: 'car', p_sort_order: 1,
    p_name_en: 'Admin car', p_name_fr: 'Voiture admin', p_name_ar: 'سيارة الإدارة',
  }), 'Publish car');
  const typeIds = [];
  for (const [index, name] of ['Insurance', 'Inspection', 'Tax'].entries()) {
    typeIds.push(success(await adminCall('save_deadline_type', {
      p_type_id: null, p_template_id: car, p_status: 'published', p_icon: 'doc', p_sort_order: index,
      p_name_en: name, p_name_fr: `${name} FR`, p_name_ar: `${name} AR`,
    }), 'Publish type'));
  }
  success(await adminCall('set_category_assignments', {
    p_template_id: car, p_user_ids: [rawId(alice), rawId(bob)], p_all: false, p_active: true, p_preview: false,
  }), 'Assign car');

  const today = before.today;
  const snapshot = success(await rpc(alice.token, 'dashboard_snapshot', {}), 'Read dashboard');
  const slots = Object.fromEntries(snapshot.groups.flatMap(({ types }) => types).map((t) => [t.id, t]));
  // A save can't set a past end date, so the expired record is aged in SQL.
  const ends = [addDays(today, 5), addDays(today, 1), addDays(today, 60)];
  for (const [index, type] of typeIds.entries()) {
    success(await rpc(alice.token, 'set_deadline_end_date', {
      p_deadline_id: slots[type].deadline_id, p_expected_revision: slots[type].date_revision, p_end_date: ends[index],
    }), 'Save end date');
  }
  fixture.sql(`update app_private.deadlines
    set start_date = '${addDays(today, -30)}', end_date = '${addDays(today, -1)}'
    where id = '${slots[typeIds[0]].deadline_id}';`);

  const after = success(await adminCall('admin_overview'), 'Read overview again');
  assert.equal(after.users_total - before.users_total, 0, 'Fixture accounts existed before the first read');
  assert.equal(after.categories_published - before.categories_published, 1);
  assert.equal(after.deadlines_total - before.deadlines_total, 6, 'Two accounts with three types each');
  assert.equal(after.deadlines_configured - before.deadlines_configured, 3);
  assert.equal(after.deadlines_expired - before.deadlines_expired, 1);
  assert.equal(after.deadlines_urgent - before.deadlines_urgent, 1, 'Default lead of three days');
  assert.ok(after.users_active >= 3 && after.users_active <= after.users_total);
  for (const value of Object.values(after)) {
    assert.ok(typeof value === 'number' || value === today, 'Overview holds only counts and the date');
  }
  pass('the overview counts accounts, categories and deadline states from the server date and rules');

  // Reminder problems: an uncertain handoff for Bob.
  const bobSnapshot = success(await rpc(bob.token, 'dashboard_snapshot', {}), 'Read Bob dashboard');
  const bobSlot = bobSnapshot.groups.flatMap(({ types }) => types).find((t) => t.id === typeIds[0]);
  success(await rpc(bob.token, 'set_deadline_end_date', {
    p_deadline_id: bobSlot.deadline_id, p_expected_revision: bobSlot.date_revision, p_end_date: '2031-03-10',
  }), 'Bob end date');
  success(await rpc(bob.token, 'register_installation', {
    p_installation_id: randomUUID(), p_proof: randomBytes(32).toString('base64url'),
    p_fcm_token: 'fcm-phase9-bob', p_permission_granted: true,
  }), 'Register Bob device');
  const at = '2031-03-07T10:00:00.000Z';
  const claimed = success(await service('notification_worker_claim', {
    p_worker: randomUUID(), p_limit: 50, p_now: at,
  }), 'Claim');
  let handed = 0;
  for (const item of claimed) {
    const started = success(await service('notification_worker_start', {
      p_delivery_id: item.delivery_id, p_fence: item.fence, p_now: at,
    }), 'Start');
    if (started.action !== 'send') continue;
    const ours = started.data.deadline_id === bobSlot.deadline_id;
    handed += ours ? 1 : 0;
    success(await service('notification_worker_finish', {
      p_attempt_id: started.attempt_id, p_fence: started.fence, p_outcome: ours ? 'uncertain' : 'accepted',
      p_provider_code: ours ? 'timeout' : null, p_provider_id: ours ? null : `msg-${randomUUID()}`,
      p_retry_after_seconds: null, p_now: at,
    }), 'Finish');
  }
  assert.equal(handed, 1, 'Bob reminder was handed off once');
  const problems = success(await adminCall('admin_reminder_problems', { p_limit: 100 }), 'Read problems');
  const problem = problems.find((p) => p.deadline_id === bobSlot.deadline_id);
  assert.ok(problem, 'The uncertain reminder is listed');
  assert.equal(problem.state, 'uncertain');
  assert.equal(problem.type_names.en, 'Insurance');
  assert.equal(problem.account, bob.email);
  assert.equal(problem.body, undefined, 'Message text and tokens are not exposed');
  assert.equal(problem.token, undefined);
  pass('failed and uncertain reminders are listed with account and type, without message text or tokens');

  // Audit log: readable labels and stable keyset paging.
  const first = success(await adminCall('audit_log_page', { p_limit: 2 }), 'Audit page 1');
  assert.equal(first.length, 2);
  const last = first.at(-1);
  const second = success(await adminCall('audit_log_page', {
    p_before: last.created_at, p_before_id: last.id, p_limit: 100,
  }), 'Audit page 2');
  const ids = [...first, ...second].map((e) => e.id);
  assert.equal(new Set(ids).size, ids.length, 'Pages do not overlap');
  const saved = [...first, ...second].find((e) => e.action === 'catalog.template_saved' && e.target === 'Admin car');
  assert.ok(saved, 'Catalog changes appear with their English name');
  assert.equal(saved.actor, operator.email);
  denied(await adminCall('audit_log_page', { p_before: last.created_at }), '22023');
  pass('the audit log pages without overlap and labels actors and targets');

  console.log(`Phase 9 administration verification passed (${passed} groups).`);
} finally {
  fixture?.dispose();
}
