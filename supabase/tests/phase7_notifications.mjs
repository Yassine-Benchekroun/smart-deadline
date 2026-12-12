import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { createNotificationWorker } from '../functions/notification-worker/handler.ts';
import { denied, localAuthFixture, success } from './local_auth_fixture.mjs';

let fixture;
let passed = 0;

function pass(label) {
  console.log(`PASS ${++passed}: ${label}`);
}

const rawId = ({ id }) => id.slice(1, -1);
const proof = () => randomBytes(32).toString('base64url');

try {
  fixture = localAuthFixture(process.env.SMART_DEADLINE_TEST_STACK ?? 'phase7-verification');
  const { createUser, elevate, request, rpc, serviceKey } = fixture;
  const sql = (statement, options) => {
    const result = fixture.sql(statement, options);
    return options?.readOnly ? (result.rows ?? result) : result;
  };
  const service = (name, body) => request(`/rest/v1/rpc/${name}`, {
    key: serviceKey, token: serviceKey, method: 'POST', body,
  });
  const worker = randomUUID();

  const alice = await createUser('phase7-alice');
  const bob = await createUser('phase7-bob');
  const carol = await createUser('phase7-carol');
  const operator = await createUser('phase7-operator');
  for (const [account, language] of [[alice, 'ar'], [bob, 'fr'], [carol, 'en'], [operator, 'en']]) {
    success(await rpc(account.token, 'complete_onboarding', { p_language: language }), 'Onboard reminder fixture');
  }
  sql(`update app_private.user_roles set role = 'admin' where user_id = ${operator.id};`);
  const admin = (await elevate(operator.token, 'Phase 7')).access_token;
  const adminCall = (operation, body) => rpc(admin, operation, body);

  const car = success(await adminCall('save_category_template', {
    p_template_id: null, p_status: 'published', p_icon: 'car', p_sort_order: 1,
    p_name_en: 'Car', p_name_fr: 'Voiture', p_name_ar: 'السيارة',
  }), 'Publish car template');
  const insurance = success(await adminCall('save_deadline_type', {
    p_type_id: null, p_template_id: car, p_status: 'published', p_icon: 'insurance', p_sort_order: 1,
    p_name_en: 'Vehicle insurance', p_name_fr: 'Assurance automobile', p_name_ar: 'التأمين على السيارة',
  }), 'Publish insurance type');
  const personal = success(await adminCall('save_category_template', {
    p_template_id: null, p_status: 'published', p_icon: 'person', p_sort_order: 2,
    p_name_en: 'Personal documents', p_name_fr: 'Documents personnels', p_name_ar: 'الوثائق الشخصية',
  }), 'Publish personal template');
  const passport = success(await adminCall('save_deadline_type', {
    p_type_id: null, p_template_id: personal, p_status: 'published', p_icon: 'passport', p_sort_order: 1,
    p_name_en: 'Passport', p_name_fr: 'Passeport', p_name_ar: 'جواز السفر',
  }), 'Publish passport type');
  const cin = success(await adminCall('save_deadline_type', {
    p_type_id: null, p_template_id: personal, p_status: 'published', p_icon: 'id', p_sort_order: 2,
    p_name_en: 'National ID card', p_name_fr: 'Carte nationale', p_name_ar: 'البطاقة الوطنية',
  }), 'Publish CIN type');
  success(await adminCall('set_category_assignments', {
    p_template_id: car, p_user_ids: [rawId(alice), rawId(bob)], p_all: false, p_active: true, p_preview: false,
  }), 'Assign the car template');
  success(await adminCall('set_category_assignments', {
    p_template_id: personal, p_user_ids: [rawId(carol)], p_all: false, p_active: true, p_preview: false,
  }), 'Assign the personal template');
  const rule = (scope, id, extra) => adminCall('save_notification_rule', {
    p_scope: scope, p_scope_id: id, p_lead_days: 3, p_local_minute: 600, p_repeat_daily: true,
    p_overdue_days: 0, p_priority: 'normal', ...extra,
  });
  success(await rule('type', passport, { p_lead_days: 1, p_overdue_days: 2, p_priority: 'high' }), 'Passport overdue rule');
  success(await rule('type', cin, { p_repeat_daily: false }), 'CIN one-shot rule');

  const slots = async (account) => {
    const snapshot = success(await rpc(account.token, 'dashboard_snapshot', {}), 'Read dashboard');
    return Object.fromEntries(snapshot.groups.flatMap(({ types }) => types.map((t) => [t.id, t])));
  };
  const setEnd = async (account, slot, end) => success(await rpc(account.token, 'set_deadline_end_date', {
    p_deadline_id: slot.deadline_id, p_expected_revision: slot.date_revision, p_end_date: end,
  }), 'Save end date');
  const aliceInsurance = (await slots(alice))[insurance];
  const bobInsurance = (await slots(bob))[insurance];
  const carolSlots = await slots(carol);
  await setEnd(alice, aliceInsurance, '2029-12-12');
  await setEnd(bob, bobInsurance, '2029-12-12');
  await setEnd(carol, carolSlots[passport], '2029-12-12');
  await setEnd(carol, carolSlots[cin], '2029-12-12');

  // Device binding: proof-protected, owner scoped and session bound.
  const devices = {};
  const register = async (account, label, token, granted = true, existing) => {
    const device = existing ?? { id: randomUUID(), proof: proof() };
    const result = success(await rpc(account.token, 'register_installation', {
      p_installation_id: device.id, p_proof: device.proof, p_fcm_token: token, p_permission_granted: granted,
    }), `Register ${label}`);
    devices[label] = { ...device, token };
    return result;
  };
  denied(await rpc(undefined, 'register_installation', {
    p_installation_id: randomUUID(), p_proof: proof(), p_fcm_token: 'x', p_permission_granted: true,
  }));
  const first = await register(alice, 'alice', 'fcm-alice-1');
  assert.equal(first.push_enabled, true);
  await register(bob, 'bob', 'fcm-bob-1');
  await register(carol, 'carol', 'fcm-carol-1');
  denied(await rpc(bob.token, 'register_installation', {
    p_installation_id: devices.alice.id, p_proof: proof(), p_fcm_token: 'stolen', p_permission_granted: true,
  }), '42501');
  denied(await rpc(bob.token, 'unregister_installation', {
    p_installation_id: devices.alice.id, p_proof: devices.alice.proof,
  }), '42501');
  denied(await rpc(alice.token, 'notification_worker_claim', { p_worker: worker }));
  denied(await rpc(admin, 'notification_worker_start', { p_delivery_id: randomUUID(), p_fence: 1 }));
  const visible = success(await fixture.rows(alice.token, 'device_installations'), 'Read own installations');
  assert.deepEqual(visible.map(({ id }) => id), [devices.alice.id]);
  assert.ok(!('fcm_token' in visible[0]));
  pass('installations need a session and matching proof, expose no token and the worker API is service-only');

  const instant = (day, minute = 600) => sql(
    `select app_private.local_due_instant('${day}'::date, ${minute}) as at;`, { readOnly: true },
  )[0].at;
  const sent = [];
  async function tick(at, outcome = () => ({ outcome: 'accepted' })) {
    const claims = success(await service('notification_worker_claim', { p_worker: worker, p_limit: 50, p_now: at }),
      'Claim reminder work');
    const results = [];
    for (const claim of claims) {
      const start = success(await service('notification_worker_start', {
        p_delivery_id: claim.delivery_id, p_fence: claim.fence, p_now: at,
      }), 'Start delivery');
      if (start.action !== 'send') {
        results.push(start);
        continue;
      }
      const decided = outcome(start);
      if (decided.outcome !== 'none') {
        const finish = success(await service('notification_worker_finish', {
          p_attempt_id: start.attempt_id, p_fence: start.fence, p_outcome: decided.outcome,
          p_provider_code: decided.code ?? null, p_provider_id: decided.outcome === 'accepted' ? `msg-${randomUUID()}` : null,
          p_retry_after_seconds: decided.retryAfter ?? null, p_now: at,
        }), 'Finish delivery');
        start.finish = finish;
      }
      sent.push({ ...start, day: at.slice(0, 10) });
      results.push(start);
    }
    return results;
  }
  const sends = (results) => results.filter(({ action }) => action === 'send');
  const byToken = (results) => Object.fromEntries(sends(results)
    .filter(({ token }) => token !== 'fcm-carol-1').map((r) => [r.token, r]));

  assert.deepEqual(sends(await tick(instant('2029-12-08'))), []);
  assert.deepEqual(sends(await tick(instant('2029-12-09', 599))), []);
  let day = byToken(await tick(instant('2029-12-09')));
  assert.deepEqual(Object.keys(day).sort(), ['fcm-alice-1', 'fcm-bob-1']);
  assert.equal(day['fcm-alice-1'].locale, 'ar');
  assert.match(day['fcm-alice-1'].body, /^التأمين على السيارة \(السيارة\): تنتهي الصلاحية بعد 3 أيام، في 12\/12\/2029\.$/);
  assert.match(day['fcm-alice-1'].title, /Smart Deadline/);
  assert.equal(day['fcm-bob-1'].body, 'Assurance automobile (Voiture) expire dans 3 jours, le 12/12/2029.');
  assert.equal(day['fcm-bob-1'].data.route, 'deadline');
  assert.equal(day['fcm-bob-1'].data.deadline_id, bobInsurance.deadline_id);
  assert.ok(day['fcm-bob-1'].ttl_seconds > 0 && day['fcm-bob-1'].ttl_seconds <= 3600);
  assert.deepEqual(sends(await tick(instant('2029-12-09', 700))), []);
  pass('the D-3 reminder starts at the local rule time in each recipient language and is sent once per day');

  // Alice renews before the next send. Bob changes language after his second reminder.
  await setEnd(alice, (await slots(alice))[insurance], '2037-12-12');
  day = byToken(await tick(instant('2029-12-10')));
  assert.deepEqual(Object.keys(day), ['fcm-bob-1']);
  assert.equal(day['fcm-bob-1'].body, 'Assurance automobile (Voiture) expire dans 2 jours, le 12/12/2029.');
  success(await rpc(bob.token, 'set_language', { p_language: 'en' }), 'Bob switches to English');
  day = byToken(await tick(instant('2029-12-11')));
  assert.equal(day['fcm-bob-1'].body, 'Vehicle insurance (Car) expires tomorrow, 12/12/2029.');
  day = byToken(await tick(instant('2029-12-12')));
  assert.equal(day['fcm-bob-1'].body, 'Vehicle insurance (Car) expires today, 12/12/2029.');
  assert.ok(!('fcm-alice-1' in day));
  pass('renewal stops old reminders, and a language change applies to the next reminder');

  // Carol: passport has lead 1 with two overdue days; CIN is one-shot with lead 3.
  for (const date of ['2029-12-13', '2029-12-14', '2029-12-15']) await tick(instant(date));
  const carolDays = {};
  for (const date of ['2029-12-09', '2029-12-10', '2029-12-11', '2029-12-12', '2029-12-13', '2029-12-14', '2029-12-15']) {
    carolDays[date] = sent.filter(({ token, day: sentDay }) => token === 'fcm-carol-1' && sentDay === date)
      .map(({ body }) => body);
  }
  assert.deepEqual(carolDays['2029-12-09'], ['National ID card (Personal documents) expires in 3 days, on 12/12/2029.']);
  assert.deepEqual(carolDays['2029-12-10'], []);
  assert.deepEqual(carolDays['2029-12-11'], ['Passport (Personal documents) expires tomorrow, 12/12/2029.']);
  assert.deepEqual(carolDays['2029-12-12'], ['Passport (Personal documents) expires today, 12/12/2029.']);
  assert.deepEqual(carolDays['2029-12-13'], ['Passport (Personal documents) expired yesterday, 12/12/2029.']);
  assert.deepEqual(carolDays['2029-12-14'], ['Passport (Personal documents) expired 2 days ago, on 12/12/2029.']);
  assert.deepEqual(carolDays['2029-12-15'], []);
  const passportSend = sent.find(({ token, body }) => token === 'fcm-carol-1' && body.startsWith('Passport'));
  assert.equal(passportSend.priority, 'high');
  pass('type rules control lead, one-shot reminders, bounded overdue reminders and priority');

  assert.deepEqual(sends(await tick(instant('2029-12-13'))), []);
  day = byToken(await tick(instant('2037-12-09')));
  assert.equal(day['fcm-alice-1'].body, 'التأمين على السيارة (السيارة): تنتهي الصلاحية بعد 3 أيام، في 12/12/2037.');
  pass('the renewed revision is reminded with unchanged lead and time in 2037');

  // Retryable provider rejection, then an unregistered token.
  const retryAt = instant('2037-12-10');
  let results = await tick(retryAt, () => ({ outcome: 'retry', code: 'QUOTA_EXCEEDED', retryAfter: 120 }));
  assert.equal(sends(results)[0].finish.state, 'pending');
  assert.deepEqual(sends(await tick(retryAt)), []);
  const later = new Date(Date.parse(retryAt) + 10 * 60 * 1000).toISOString();
  results = await tick(later, () => ({ outcome: 'unregistered', code: 'UNREGISTERED' }));
  assert.equal(sends(results)[0].finish.state, 'failed');
  const tokenAfter = sql(`select fcm_token from app_private.device_installations where id = '${devices.alice.id}';`,
    { readOnly: true })[0].fcm_token;
  assert.equal(tokenAfter, null);
  assert.deepEqual(sends(await tick(new Date(Date.parse(later) + 60_000).toISOString())), []);
  pass('retryable rejections wait for backoff and an unregistered token is revoked for its binding generation');

  // A new token can receive the released daily key. A lost handoff becomes uncertain.
  await register(alice, 'alice', 'fcm-alice-2', true, devices.alice);
  const rebound = new Date(Date.parse(later) + 2 * 60_000).toISOString();
  day = byToken(await tick(rebound));
  assert.ok(day['fcm-alice-2'], 'A newly bound installation should receive the reminder after a proven failure');
  const lostAt = instant('2037-12-11');
  results = await tick(lostAt, () => ({ outcome: 'none' }));
  const lost = sends(results)[0];
  const afterLease = new Date(Date.parse(lostAt) + 3 * 60_000).toISOString();
  assert.deepEqual(sends(await tick(afterLease)), []);
  const late = success(await service('notification_worker_finish', {
    p_attempt_id: lost.attempt_id, p_fence: lost.fence, p_outcome: 'accepted', p_now: afterLease,
  }), 'Late finish');
  assert.equal(late.recorded, false);
  const lostState = sql(`select r.state from app_private.reminder_ledger r join app_private.device_deliveries d
    on d.reminder_id = r.id join app_private.delivery_attempts a on a.delivery_id = d.id
    where a.id = '${lost.attempt_id}';`, { readOnly: true })[0].state;
  assert.equal(lostState, 'uncertain');
  pass('a proven failure releases the key for a new binding and an expired handoff is recorded as uncertain without resend');

  // Two installations and concurrent workers claim disjoint deliveries.
  await register(alice, 'alice-tablet', 'fcm-alice-tablet');
  const both = instant('2037-12-12');
  const claimA = service('notification_worker_claim', { p_worker: randomUUID(), p_limit: 1, p_now: both });
  const claimB = service('notification_worker_claim', { p_worker: randomUUID(), p_limit: 1, p_now: both });
  const claims = (await Promise.all([claimA, claimB])).flatMap((result) => success(result, 'Concurrent claim'));
  assert.equal(claims.length, 2);
  assert.notEqual(claims[0].delivery_id, claims[1].delivery_id);
  pass('concurrent claims are disjoint and one logical reminder fans out to each current installation');

  // History is owner scoped and keeps the localized payload.
  const aliceHistory = success(await rpc(alice.token, 'notification_history_page', {}), 'Alice history');
  assert.ok(aliceHistory.length >= 4);
  assert.ok(aliceHistory.every(({ locale }) => locale === null || locale === 'ar'));
  assert.ok(aliceHistory.some(({ state }) => state === 'uncertain'));
  assert.ok(aliceHistory.some(({ outdated }) => outdated));
  denied(await rpc(bob.token, 'notification_history_page', { p_owner_id: rawId(alice) }), '42501');
  const adminView = success(await rpc(admin, 'notification_history_page', { p_owner_id: rawId(bob) }), 'Admin view');
  assert.equal(adminView.filter(({ state }) => state === 'accepted').length, 4);
  assert.deepEqual(adminView.map(({ locale }) => locale).sort(), ['en', 'en', 'fr', 'fr']);
  pass('notification history keeps each localized payload, is owner scoped and visible to the administrator');

  // The Edge worker handler runs against the real local API with a stand-in Google endpoint.
  const dave = await createUser('phase7-dave');
  success(await rpc(dave.token, 'complete_onboarding', { p_language: 'fr' }), 'Onboard Dave');
  success(await adminCall('set_category_assignments', {
    p_template_id: car, p_user_ids: [rawId(dave)], p_all: false, p_active: true, p_preview: false,
  }), 'Assign Dave');
  const today = sql("select app_private.casablanca_date(clock_timestamp())::text as today;", { readOnly: true })[0].today;
  const soon = new Date(`${today}T00:00:00Z`);
  soon.setUTCDate(soon.getUTCDate() + 2);
  success(await rule('type', insurance, { p_local_minute: 0 }), 'Insurance reminders start at midnight');
  await setEnd(dave, (await slots(dave))[insurance], soon.toISOString().slice(0, 10));
  await register(dave, 'dave', 'fcm-dave-1');
  const { generateKeyPairSync } = await import('node:crypto');
  const pem = generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' });
  const pushed = [];
  const run = createNotificationWorker({
    url: fixture.origin.href,
    serviceKey,
    workerSecret: 's'.repeat(40),
    serviceAccount: { project_id: 'local-test', client_email: 'worker@local.test', private_key: pem },
    fetch: async (input, init) => {
      const url = new URL(String(input));
      if (url.hostname === 'oauth2.googleapis.com') {
        return Response.json({ access_token: 'local-google-token', expires_in: 3600 });
      }
      if (url.hostname === 'fcm.googleapis.com') {
        pushed.push(JSON.parse(init.body).message);
        return Response.json({ name: `projects/local-test/messages/${pushed.length}` });
      }
      assert.equal(url.origin, fixture.origin.origin, 'Worker must only call the local API');
      return fetch(input, init);
    },
  });
  const invoke = () => run(new Request('http://local.test/functions/v1/notification-worker', {
    method: 'POST', headers: { authorization: `Bearer ${'s'.repeat(40)}` },
  }));
  const summary = await (await invoke()).json();
  assert.equal(summary.accepted, 1, JSON.stringify(summary));
  assert.equal(pushed.length, 1);
  assert.equal(pushed[0].token, 'fcm-dave-1');
  assert.equal(pushed[0].notification.body, `Assurance automobile (Voiture) expire dans 2 jours, le ${
    soon.toISOString().slice(0, 10).split('-').reverse().join('/')}.`);
  assert.equal(pushed[0].android.notification.channel_id, 'deadline_reminders');
  assert.equal((await (await invoke()).json()).claimed, 0);
  const daveHistory = success(await rpc(dave.token, 'notification_history_page', {}), 'Dave history');
  assert.equal(daveHistory[0].state, 'accepted');
  pass('the Edge worker handler claims due work from the real API, sends one push and records acceptance');

  // Logout removes the binding.
  assert.equal(success(await rpc(carol.token, 'unregister_installation', {
    p_installation_id: devices.carol.id, p_proof: devices.carol.proof,
  }), 'Unregister'), true);
  const carolDevice = sql(`select user_id, fcm_token from app_private.device_installations where id = '${devices.carol.id}';`,
    { readOnly: true })[0];
  assert.deepEqual([carolDevice.user_id, carolDevice.fcm_token], [null, null]);
  pass('logout removes the device binding');

  console.log(`Phase 7 notification verification passed (${passed} groups).`);
} catch (error) {
  console.error(`Phase 7 verification failed after ${passed} groups: ${error.stack ?? error.message}`);
  process.exitCode = 1;
} finally {
  fixture?.dispose();
}
