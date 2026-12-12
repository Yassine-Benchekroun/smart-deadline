import assert from 'node:assert/strict';
import { denied, localAuthFixture, one, success, uuid } from './local_auth_fixture.mjs';

let fixture;
let passed = 0;

function pass(label) {
  console.log(`PASS ${++passed}: ${label}`);
}

function casablancaParts(instant) {
  return Object.fromEntries(new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Africa/Casablanca', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
  }).formatToParts(new Date(instant)).map(({ type, value }) => [type, value]));
}

function localDate(instant) {
  const { year, month, day } = casablancaParts(instant);
  return `${year}-${month}-${day}`;
}

const rawId = ({ id }) => id.slice(1, -1);
const filter = (key, value) => `&${key}=eq.${encodeURIComponent(value)}`;

try {
  fixture = localAuthFixture(process.env.SMART_DEADLINE_TEST_STACK ?? 'phase5-verification');
  const { createUser, elevate, request, rpc, rows, sql } = fixture;
  const alice = await createUser('phase5-alice');
  const bob = await createUser('phase5-bob', { role: 'admin' });
  const operator = await createUser('phase5-operator');
  for (const [account, language] of [[alice, 'ar'], [bob, 'fr'], [operator, 'en']]) {
    success(await rpc(account.token, 'complete_onboarding', { p_language: language }), 'Onboard dashboard fixture');
  }
  sql(`update app_private.user_roles set role = 'admin' where user_id = ${operator.id};`);
  const admin = (await elevate(operator.token, 'Phase 5')).access_token;
  const adminCall = (operation, body) => rpc(admin, operation, body);
  const dashboard = (token, owner) => rpc(token, 'dashboard_snapshot', owner ? { p_owner_id: rawId(owner) } : {});
  const snapshot = async (token, owner) => success(await dashboard(token, owner), 'Read scoped dashboard');

  denied(await dashboard(undefined));
  denied(await dashboard(operator.token, alice), '42501');
  denied(await dashboard(admin), '42501');
  denied(await dashboard(bob.token, alice), '42501');
  const empty = await snapshot(alice.token);
  assert.deepEqual(empty.groups, []);
  assert.match(empty.today, /^\d{4}-\d{2}-\d{2}$/);
  assert.match(empty.server_now, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$/);
  assert.match(empty.next_day_at, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$/);
  assert.equal(empty.today, localDate(empty.server_now));
  const expectedTomorrow = new Date(`${empty.today}T00:00:00Z`);
  expectedTomorrow.setUTCDate(expectedTomorrow.getUTCDate() + 1);
  assert.equal(localDate(empty.next_day_at), expectedTomorrow.toISOString().slice(0, 10));
  const { hour, minute, second } = casablancaParts(empty.next_day_at);
  assert.deepEqual([hour, minute, second], ['00', '00', '00']);
  const timeRemaining = Date.parse(empty.next_day_at) - Date.parse(empty.server_now);
  assert.ok(timeRemaining > 0 && timeRemaining <= 26 * 60 * 60 * 1000);
  pass('the Casablanca date and next midnight share a server clock and dashboard access requires the right session');

  const templateParams = {
    p_template_id: null, p_status: 'published', p_icon: 'home', p_sort_order: 1,
    p_name_en: 'Fixture home', p_name_fr: 'Maison de test', p_name_ar: 'منزل تجريبي',
  };
  const templateId = success(await adminCall('save_category_template', templateParams), 'Publish dashboard template');
  const typeParams = {
    p_type_id: null, p_template_id: templateId, p_status: 'published', p_icon: 'water', p_sort_order: 1,
    p_name_en: 'Water', p_name_fr: 'Eau', p_name_ar: 'الماء',
  };
  const typeId = success(await adminCall('save_deadline_type', typeParams), 'Publish water type');
  const otherTypeId = success(await adminCall('save_deadline_type', {
    ...typeParams, p_sort_order: 2, p_icon: 'electricity',
    p_name_en: 'Electricity', p_name_fr: 'Électricité', p_name_ar: 'الكهرباء',
  }), 'Publish electricity type');
  success(await adminCall('save_deadline_type', { ...typeParams, p_status: 'draft' }), 'Create hidden draft');

  const assign = (owners, active) => adminCall('set_category_assignments', {
    p_template_id: templateId, p_user_ids: owners.map(rawId), p_all: false, p_active: active, p_preview: false,
  });
  success(await assign([alice], true), 'Give only Alice a dashboard instance');
  assert.deepEqual((await snapshot(bob.token)).groups, []);
  success(await assign([bob], true), 'Give Bob an independent dashboard instance');

  const [aliceGroup] = (await snapshot(alice.token)).groups;
  const [bobGroup] = (await snapshot(bob.token)).groups;
  assert.notEqual(aliceGroup.id, bobGroup.id);
  assert.deepEqual(aliceGroup.names, { en: 'Fixture home', fr: 'Maison de test', ar: 'منزل تجريبي' });
  assert.deepEqual(aliceGroup.types.map(({ id }) => id), [typeId, otherTypeId]);
  assert.deepEqual(aliceGroup.types[0].names, { en: 'Water', fr: 'Eau', ar: 'الماء' });
  assert.notEqual(aliceGroup.types[0].deadline_id, bobGroup.types[0].deadline_id);
  assert.deepEqual((await snapshot(alice.token, alice)).groups, [aliceGroup]);
  assert.deepEqual((await snapshot(admin, bob)).groups, [bobGroup]);
  assert.deepEqual(new Set(Object.keys(aliceGroup.types[0])), new Set([
    'id', 'deadline_id', 'icon', 'names', 'start_date', 'end_date', 'date_revision', 'write_version',
    'notes', 'amount_mad', 'lead_days',
  ]));
  const aSlot = aliceGroup.types[0];
  const bSlot = bobGroup.types[0];
  assert.deepEqual([aSlot.start_date, aSlot.end_date, aSlot.notes, aSlot.amount_mad], [null, null, null, null]);
  assert.equal(aSlot.date_revision, 0);
  pass('published translated rows are owner scoped, maintain independent slots and exclude draft rows and private rule fields');

  const globalRule = one(await rows(admin, 'notification_rules', filter('scope', 'global')), 'Read initial global lead');
  assert.ok(aliceGroup.types.every(({ lead_days }) => lead_days === globalRule.lead_days));
  const ruleParams = {
    p_scope: 'template', p_scope_id: templateId, p_lead_days: 7, p_local_minute: 540,
    p_repeat_daily: true, p_overdue_days: 0, p_priority: 'normal',
  };
  success(await adminCall('save_notification_rule', ruleParams), 'Set category lead');
  success(await adminCall('save_notification_rule', {
    ...ruleParams, p_scope: 'type', p_scope_id: typeId, p_lead_days: 0,
  }), 'Set zero-day type override');
  assert.deepEqual((await snapshot(alice.token)).groups[0].types.map(({ lead_days }) => lead_days), [0, 7]);
  success(await adminCall('remove_notification_rule', { p_scope: 'type', p_scope_id: typeId }), 'Remove type override');
  assert.deepEqual((await snapshot(alice.token)).groups[0].types.map(({ lead_days }) => lead_days), [7, 7]);
  success(await adminCall('remove_notification_rule', { p_scope: 'template', p_scope_id: templateId }), 'Remove category override');
  assert.deepEqual((await snapshot(alice.token)).groups[0].types.map(({ lead_days }) => lead_days),
    [globalRule.lead_days, globalRule.lead_days]);
  pass('the read API derives effective lead through zero-day type, category and global fallback');

  const dateSave = (token, slot, expected, endDate) => rpc(token, 'set_deadline_end_date', {
    p_deadline_id: slot.deadline_id, p_expected_revision: expected, p_end_date: endDate,
  });
  denied(await dateSave(bob.token, aSlot, 0, '2099-12-12'), '42501');
  denied(await dateSave(alice.token, aSlot, 0, '2000-01-01'), '22023');
  assert.equal((await snapshot(alice.token)).groups[0].types[0].end_date, null);
  const configured = success(await dateSave(alice.token, aSlot, 0, '2099-12-12'), 'Configure Alice slot');
  assert.equal(configured.start_date, localDate(configured.updated_at));
  assert.equal(configured.date_revision, 1);
  assert.deepEqual(success(await rows(alice.token, 'renewal_history'), 'Read initial history'), []);
  const adminSaved = success(await dateSave(admin, bSlot, 0, '2099-12-20'), 'Configure selected Bob slot as admin');
  assert.equal(adminSaved.start_date, localDate(adminSaved.updated_at));
  assert.equal((await snapshot(bob.token)).groups[0].types[0].end_date, '2099-12-20');
  assert.equal((await snapshot(alice.token)).groups[0].types[0].end_date, '2099-12-12');
  pass('date-only writes use Casablanca acceptance, reject past dates and keep other accounts independent');

  const saveDetails = (token, version, notes) => rpc(token, 'update_deadline_details', {
    p_deadline_id: aSlot.deadline_id, p_expected_version: version,
    p_amount_mad: '123.40', p_notes: notes,
  });
  denied(await saveDetails(bob.token, configured.write_version, 'Cross-account edit'), '42501');
  const details = success(await saveDetails(alice.token, configured.write_version, 'Synthetic invoice'),
    'Save owner detail fields separately');
  assert.equal(details.date_revision, configured.date_revision);
  assert.equal(details.start_date, configured.start_date);
  assert.equal(details.end_date, configured.end_date);
  assert.equal(details.write_version, configured.write_version + 1);
  denied(await saveDetails(alice.token, configured.write_version, 'Stale edit'), '40001');
  const detailProjection = (await snapshot(alice.token)).groups[0].types[0];
  assert.equal(detailProjection.amount_mad, '123.40');
  assert.equal(detailProjection.notes, 'Synthetic invoice');
  assert.equal(detailProjection.write_version, details.write_version);
  assert.deepEqual(success(await rows(alice.token, 'renewal_history'), 'Read history after a details-only edit'), []);

  const race = await Promise.all([
    dateSave(alice.token, aSlot, 1, '2099-12-14'),
    dateSave(alice.token, aSlot, 1, '2099-12-16'),
  ]);
  assert.equal(race.filter(({ ok }) => ok).length, 1);
  const renewed = success(race.find(({ ok }) => ok), 'Apply the successful changed date');
  denied(race.find(({ ok }) => !ok), '40001');
  const replayed = success(await dateSave(alice.token, aSlot, 1, renewed.end_date), 'Replay the accepted date');
  assert.deepEqual(replayed, renewed);
  assert.equal(renewed.start_date, localDate(renewed.updated_at));
  assert.equal(renewed.date_revision, 2);
  const history = one(await rows(alice.token, 'renewal_history', filter('deadline_id', aSlot.deadline_id)),
    'Read a single retained renewal');
  assert.deepEqual([history.old_start_date, history.old_end_date, history.new_start_date, history.new_end_date],
    [configured.start_date, configured.end_date, renewed.start_date, renewed.end_date]);
  assert.deepEqual([history.old_revision, history.new_revision, history.actor_id], [1, 2, rawId(alice)]);
  assert.deepEqual(success(await rows(bob.token, 'renewal_history', filter('deadline_id', aSlot.deadline_id)),
    'Exclude another account’s renewal history'), []);
  assert.equal(one(await rows(admin, 'renewal_history', filter('deadline_id', aSlot.deadline_id)),
    'Read history as a verified administrator').id, history.id);
  denied(await request(`/rest/v1/renewal_history?id=eq.${history.id}`, {
    token: alice.token, method: 'PATCH', body: { notes: 'unauthorized change' },
  }));
  pass('separate details preserve the date revision, and concurrent or replayed renewals create one immutable history row');

  const secondRenewal = success(await dateSave(alice.token, aSlot, 2, '2099-12-22'), 'Accept a second renewal');
  sql(`update app_private.renewal_history entry
    set accepted_at = original.accepted_at
    from app_private.renewal_history original
    where original.id = ${uuid(history.id)} and entry.deadline_id = ${uuid(aSlot.deadline_id)};`);
  const historyPage = (cursor) => {
    const params = new URLSearchParams({
      deadline_id: `eq.${aSlot.deadline_id}`, order: 'accepted_at.desc,id.asc', limit: '1',
    });
    if (cursor) {
      const timestamp = cursor.accepted_at.replace(/\+00:00$/, 'Z');
      params.set('or', `(accepted_at.lt.${timestamp},and(accepted_at.eq.${timestamp},id.gt.${cursor.id}))`);
    }
    return rows(alice.token, 'renewal_history', `&${params}`);
  };
  const firstPage = one(await historyPage(), 'Read the first renewal history page');
  const secondPage = one(await historyPage(firstPage), 'Read the same-time renewal on the next page');
  assert.equal(firstPage.accepted_at, secondPage.accepted_at);
  assert.ok(firstPage.id < secondPage.id);
  assert.deepEqual(success(await historyPage(secondPage), 'Read beyond the last page'), []);

  success(await assign([alice], false), 'Revoke Alice’s current assignment');
  assert.deepEqual((await snapshot(alice.token)).groups, []);
  assert.equal(one(await rows(alice.token, 'renewal_history', filter('id', history.id)),
    'Read archive history after revocation').id, history.id);
  denied(await dateSave(alice.token, aSlot, 3, '2099-12-25'), '42501');
  assert.equal((await snapshot(bob.token)).groups[0].types[0].end_date, '2099-12-20');
  success(await assign([alice], true), 'Restore Alice’s assignment');
  assert.equal((await snapshot(alice.token)).groups[0].types[0].end_date, secondRenewal.end_date);
  sql(`update app_private.profiles set status = 'deactivated' where user_id = ${alice.id};`);
  denied(await dashboard(alice.token), '42501');
  assert.deepEqual((await snapshot(admin, alice)).groups, []);
  pass('history pages keep same-time renewals distinct and remain authorized after assignment revocation');

  console.log(`Phase 5 dashboard and deadline verification passed (${passed} groups).`);
} catch (error) {
  console.error(`Phase 5 verification failed after ${passed} groups: ${error.message}`);
  const location = error.stack?.split('\n').find((line) => /^\s+at .*phase5_deadlines\.mjs:\d+:\d+\)?$/.test(line));
  if (location) console.error(location.trim());
  process.exitCode = 1;
} finally {
  fixture?.dispose();
}
