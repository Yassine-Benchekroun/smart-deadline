import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { denied, localAuthFixture, success } from './local_auth_fixture.mjs';

let fixture;
let passed = 0;

function pass(label) {
  console.log(`PASS ${++passed}: ${label}`);
}

const rawId = ({ id }) => id.slice(1, -1);
const stack = process.env.SMART_DEADLINE_TEST_STACK ?? 'phase8-verification';

// A direct database session for transactions that must stay open while
// another request runs. The URL never leaves loopback and is never printed.
const databaseUrl = JSON.parse(execFileSync('npx', [
  '--no-install', 'supabase', 'stack', 'status', '--stack', stack, '--env', '--output-format', 'json',
], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], timeout: 60_000 })).DB_URL;
assert.equal(new URL(databaseUrl).hostname, '127.0.0.1');

function psql(script) {
  return new Promise((resolve, reject) => {
    const child = spawn('psql', ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', databaseUrl], {
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    let out = '';
    let err = '';
    child.stdout.on('data', (chunk) => { out += chunk; });
    child.stderr.on('data', (chunk) => { err += chunk; });
    child.on('close', (code) => {
      if (code === 0) resolve(out.trim());
      else reject(new Error(`psql failed: ${err.match(/ERROR:[^\n]*/)?.[0] ?? code}`));
    });
    child.stdin.end(script);
  });
}

// Claims of a real session, so database checks see the same live session.
function claimsOf(token) {
  return Buffer.from(token.split('.')[1], 'base64url').toString('utf8');
}
const literal = (value) => `'${String(value).replaceAll("'", "''")}'`;

try {
  fixture = localAuthFixture(stack);
  const { createUser, elevate, request, rpc, serviceKey } = fixture;
  const sql = (statement, options) => {
    const result = fixture.sql(statement, options);
    return options?.readOnly ? (result.rows ?? result) : result;
  };
  const service = (name, body) => request(`/rest/v1/rpc/${name}`, {
    key: serviceKey, token: serviceKey, method: 'POST', body,
  });
  const worker = randomUUID();

  // Casablanca wall times across historical transitions.
  const transitions = sql(`select
      (app_private.local_due_instant('2024-03-10', 150) at time zone 'UTC')::text as repeated,
      (app_private.local_due_instant('2024-04-14', 150) at time zone 'UTC')::text as skipped,
      (app_private.local_due_instant('2024-04-14', 600) at time zone 'UTC')::text as summer,
      (app_private.local_due_instant('2029-12-09', 600) at time zone 'UTC')::text as standard;`,
  { readOnly: true })[0];
  assert.deepEqual(transitions, {
    repeated: '2024-03-10 01:30:00',
    skipped: '2024-04-14 02:00:00',
    summer: '2024-04-14 09:00:00',
    standard: '2029-12-09 10:00:00',
  });
  pass('a repeated wall time uses its first occurrence and a skipped one the next valid instant');

  const alice = await createUser('phase8-alice');
  const bob = await createUser('phase8-bob');
  const operator = await createUser('phase8-operator');
  for (const [account, language] of [[alice, 'ar'], [bob, 'fr'], [operator, 'en']]) {
    success(await rpc(account.token, 'complete_onboarding', { p_language: language }), 'Onboard fixture');
  }
  sql(`update app_private.user_roles set role = 'admin' where user_id = ${operator.id};`);
  const admin = (await elevate(operator.token, 'Phase 8')).access_token;
  const adminCall = (operation, body) => rpc(admin, operation, body);
  const car = success(await adminCall('save_category_template', {
    p_template_id: null, p_status: 'published', p_icon: 'car', p_sort_order: 1,
    p_name_en: 'Car 1', p_name_fr: 'Voiture 1', p_name_ar: 'السيارة 1',
  }), 'Publish car');
  const insurance = success(await adminCall('save_deadline_type', {
    p_type_id: null, p_template_id: car, p_status: 'published', p_icon: 'insurance', p_sort_order: 1,
    p_name_en: 'Vehicle insurance', p_name_fr: 'Assurance automobile', p_name_ar: 'التأمين على السيارة',
  }), 'Publish insurance');
  const inspection = success(await adminCall('save_deadline_type', {
    p_type_id: null, p_template_id: car, p_status: 'published', p_icon: 'inspection', p_sort_order: 2,
    p_name_en: 'Technical inspection', p_name_fr: 'Visite technique', p_name_ar: 'الفحص التقني',
  }), 'Publish inspection');
  success(await adminCall('set_category_assignments', {
    p_template_id: car, p_user_ids: [rawId(alice), rawId(bob)], p_all: false, p_active: true, p_preview: false,
  }), 'Assign car');

  const slots = async (account) => {
    const snapshot = success(await rpc(account.token, 'dashboard_snapshot', {}), 'Read dashboard');
    return Object.fromEntries(snapshot.groups.flatMap(({ types }) => types.map((t) => [t.id, t])));
  };
  const setEnd = (account, slot, end) => rpc(account.token, 'set_deadline_end_date', {
    p_deadline_id: slot.deadline_id, p_expected_revision: slot.date_revision, p_end_date: end,
  });
  for (const account of [alice, bob]) {
    const own = await slots(account);
    success(await setEnd(account, own[insurance], '2029-12-12'), 'Insurance end');
    success(await setEnd(account, own[inspection], '2029-12-12'), 'Inspection end');
  }
  const register = async (account, token) => success(await rpc(account.token, 'register_installation', {
    p_installation_id: randomUUID(), p_proof: randomBytes(32).toString('base64url'),
    p_fcm_token: token, p_permission_granted: true,
  }), 'Register device');
  await register(alice, 'fcm-alice');
  await register(bob, 'fcm-bob');

  const instant = (day, minute = 600) => sql(
    `select app_private.local_due_instant('${day}'::date, ${minute}) as at;`, { readOnly: true },
  )[0].at;
  const plus = (at, minutes) => new Date(Date.parse(at) + minutes * 60_000).toISOString();
  const claim = async (at) => success(await service('notification_worker_claim', {
    p_worker: worker, p_limit: 50, p_now: at,
  }), 'Claim');
  const start = async (item, at) => success(await service('notification_worker_start', {
    p_delivery_id: item.delivery_id, p_fence: item.fence, p_now: at,
  }), 'Start');
  const finish = async (started, at, outcome = 'accepted') => success(await service('notification_worker_finish', {
    p_attempt_id: started.attempt_id, p_fence: started.fence, p_outcome: outcome, p_now: at,
  }), 'Finish');
  async function tick(at) {
    const sent = [];
    for (const item of await claim(at)) {
      const started = await start(item, at);
      if (started.action === 'send') {
        await finish(started, at);
        sent.push(started);
      }
    }
    return sent;
  }
  const bodies = (sent, token) => sent.filter((s) => s.token === token).map((s) => s.body).sort();

  // Mandatory fixture, with Alice's renewal accepted on 2029-12-10 before 10:00.
  let sent = await tick(instant('2029-12-09'));
  assert.deepEqual(bodies(sent, 'fcm-alice'), [
    'التأمين على السيارة (السيارة 1): تنتهي الصلاحية بعد 3 أيام، في 12/12/2029.',
    'الفحص التقني (السيارة 1): تنتهي الصلاحية بعد 3 أيام، في 12/12/2029.',
  ]);
  assert.equal(bodies(sent, 'fcm-bob').length, 2);
  const aliceInsurance = (await slots(alice))[insurance];
  const renewed = JSON.parse((await psql(`
    begin;
    select set_config('request.jwt.claims', ${literal(claimsOf(alice.token))}, true);
    select set_config('request.jwt.claim.sub', ${literal(rawId(alice))}, true);
    select app_private.write_deadline_date(${literal(aliceInsurance.deadline_id)}::uuid,
      ${aliceInsurance.date_revision}, '2037-12-12', '2029-12-10 09:00:00+00');
    commit;`)).split('\n').findLast((line) => line.startsWith('{')));
  assert.deepEqual([renewed.start_date, renewed.end_date, renewed.date_revision],
    ['2029-12-10', '2037-12-12', aliceInsurance.date_revision + 1]);
  const history = success(await fixture.rows(alice.token, 'renewal_history',
    `&deadline_id=eq.${aliceInsurance.deadline_id}`), 'History');
  assert.deepEqual([history[0].old_end_date, history[0].new_start_date, history[0].new_end_date],
    ['2029-12-12', '2029-12-10', '2037-12-12']);
  sent = await tick(instant('2029-12-10'));
  assert.deepEqual(bodies(sent, 'fcm-alice'), ['الفحص التقني (السيارة 1): تنتهي الصلاحية بعد يومين، في 12/12/2029.']);
  assert.equal(bodies(sent, 'fcm-bob').length, 2);
  pass('a renewal accepted on 2029-12-10 sets that start date, keeps history and stops only the renewed deadline');

  // A failed save keeps the active schedule; an unchanged date is not a renewal.
  const bobInspection = (await slots(bob))[inspection];
  denied(await setEnd(bob, { ...bobInspection, date_revision: bobInspection.date_revision - 1 }, '2031-01-01'), '40001');
  success(await setEnd(bob, bobInspection, '2029-12-12'), 'Unchanged date');
  sent = await tick(instant('2029-12-11'));
  assert.ok(bodies(sent, 'fcm-bob').some((body) => body.startsWith('Visite technique')));
  pass('rejected and unchanged saves keep the reminder schedule');

  // A claimed delivery becomes stale when the renewal commits before the start.
  const bobInsurance = (await slots(bob))[insurance];
  const atTwelfth = instant('2029-12-12');
  const queued = await claim(atTwelfth);
  assert.equal(queued.length, 3);
  success(await setEnd(bob, bobInsurance, '2033-06-30'), 'Bob renews while work is queued');
  const outcomes = [];
  for (const item of queued) outcomes.push(await start(item, atTwelfth));
  assert.equal(outcomes.filter(({ action }) => action === 'stale').length, 1);
  for (const started of outcomes.filter(({ action }) => action === 'send')) await finish(started, atTwelfth);
  assert.ok(outcomes.filter(({ action }) => action === 'send').every(({ body }) => !body.includes('Assurance')));
  pass('a queued delivery for a revision renewed before start cannot be handed off');

  // Rule changes: catch up the same day, wait for a later time, never send twice.
  success(await adminCall('save_notification_rule', {
    p_scope: 'type', p_scope_id: inspection, p_lead_days: 1, p_local_minute: 720, p_repeat_daily: true,
    p_overdue_days: 2, p_priority: 'normal',
  }), 'Inspection rule at 12:00 with overdue');
  assert.deepEqual(await tick(instant('2029-12-13')), []);
  sent = await tick(instant('2029-12-13', 720));
  assert.equal(sent.length, 2);
  assert.ok(sent.every(({ body }) => body.includes('a expiré hier') || body.includes('انتهت الصلاحية أمس')));
  success(await adminCall('save_notification_rule', {
    p_scope: 'type', p_scope_id: inspection, p_lead_days: 1, p_local_minute: 800, p_repeat_daily: true,
    p_overdue_days: 2, p_priority: 'normal',
  }), 'Move today later after the send');
  assert.deepEqual(await tick(instant('2029-12-13', 800)), []);
  success(await adminCall('save_notification_rule', {
    p_scope: 'type', p_scope_id: inspection, p_lead_days: 1, p_local_minute: 900, p_repeat_daily: true,
    p_overdue_days: 2, p_priority: 'normal',
  }), 'Move tomorrow later');
  assert.deepEqual(await tick(instant('2029-12-14', 800)), []);
  assert.equal((await tick(instant('2029-12-14', 900))).length, 2);
  success(await adminCall('save_notification_rule', {
    p_scope: 'type', p_scope_id: inspection, p_lead_days: 1, p_local_minute: 900, p_repeat_daily: true,
    p_overdue_days: 0, p_priority: 'normal',
  }), 'Turn overdue off');
  assert.deepEqual(await tick(instant('2029-12-15', 900)), []);
  pass('rule changes catch up the same day, respect a later time and never repeat a consumed day');

  // A renewal after today's send cannot earn a second reminder that day.
  const bobFresh = (await slots(bob))[insurance];
  const revisitDay = '2033-06-28';
  sent = await tick(instant(revisitDay));
  assert.equal(bodies(sent, 'fcm-bob').length, 1);
  success(await setEnd(bob, bobFresh, '2033-06-29'), 'Renew to a date still inside the window');
  assert.deepEqual(await tick(plus(instant(revisitDay), 30)), []);
  sent = await tick(instant('2033-06-29'));
  assert.deepEqual(bodies(sent, 'fcm-bob'), ['Assurance automobile (Voiture 1) expire aujourd’hui, le 29/06/2033.']);
  pass('a renewal after the daily send keeps that day consumed and the new revision continues the next day');

  // Race 1: an open start transaction makes the renewal wait; the started request remains in flight.
  const aliceNow = (await slots(alice))[insurance];
  const raceDay = '2037-12-09';
  const [raceClaim] = (await claim(instant(raceDay))).filter(Boolean);
  assert.ok(raceClaim);
  const gate = psql(`
    begin;
    select app_private.worker_start(${literal(raceClaim.delivery_id)}::uuid, ${raceClaim.fence},
      ${literal(instant(raceDay))}::timestamptz)::text;
    select pg_sleep(2);
    commit;`);
  await new Promise((resolve) => setTimeout(resolve, 500));
  const renewalStarted = Date.now();
  success(await setEnd(alice, aliceNow, '2041-01-01'), 'Renew while the gate is open');
  const waited = Date.now() - renewalStarted;
  const gateOutput = JSON.parse((await gate).split('\n').find((line) => line.startsWith('{')));
  assert.equal(gateOutput.action, 'send');
  assert.ok(waited >= 1000, `Renewal should wait for the open gate (waited ${waited} ms)`);
  const inFlight = sql(`select state from app_private.device_deliveries where id = '${raceClaim.delivery_id}';`,
    { readOnly: true })[0].state;
  assert.equal(inFlight, 'in_flight');
  const late = await finish(gateOutput, instant(raceDay));
  assert.equal(late.recorded, true);
  const marker = sql(`select coalesce((select has_prior_handoff from app_private.deadline_dispatch_state
    where deadline_id = '${aliceNow.deadline_id}' and date_revision = ${aliceNow.date_revision + 1}), false) as consumed;`,
  { readOnly: true })[0].consumed;
  assert.equal(marker, false);
  pass('renewal waits for an open start gate; the already started request completes without consuming the new revision');

  // Race 2: an open renewal transaction makes the start wait, then the start is refused.
  const bobLater = (await slots(bob))[insurance];
  success(await setEnd(bob, bobLater, '2041-03-03'), 'Bob sets a new window');
  const bobWindow = (await slots(bob))[insurance];
  const race2 = instant('2041-03-01');
  const [bobClaim] = await claim(race2);
  assert.ok(bobClaim);
  const renewal = psql(`
    begin;
    select set_config('request.jwt.claims', ${literal(claimsOf(bob.token))}, true);
    select set_config('request.jwt.claim.sub', ${literal(rawId(bob))}, true);
    select (app_private.write_deadline_date(${literal(bobWindow.deadline_id)}::uuid, ${bobWindow.date_revision},
      '2045-05-05', null) ->> 'date_revision');
    select pg_sleep(2);
    commit;`);
  await new Promise((resolve) => setTimeout(resolve, 500));
  const startBegan = Date.now();
  const refused = await start(bobClaim, race2);
  const startWaited = Date.now() - startBegan;
  await renewal;
  assert.equal(refused.action, 'stale');
  assert.ok(startWaited >= 1000, `Start should wait for the open renewal (waited ${startWaited} ms)`);
  pass('a start waits for an open renewal and is refused once the renewal commits');

  // Access removed between claim and start.
  const aliceInspection = (await slots(alice))[inspection];
  success(await setEnd(alice, aliceInspection, '2043-02-01'), 'Alice inspection window (lead 1 at 15:00)');
  const [revoked] = await claim(instant('2043-01-31', 900));
  assert.ok(revoked);
  success(await adminCall('set_category_assignments', {
    p_template_id: car, p_user_ids: [rawId(alice)], p_all: false, p_active: false, p_preview: false,
  }), 'Revoke Alice');
  const afterRevoke = await start(revoked, instant('2043-01-31', 900));
  assert.notEqual(afterRevoke.action, 'send');
  pass('assignment revocation between claim and start prevents the handoff');

  // Contention: workers and renewals interleave without deadlocks or duplicate handoffs.
  const carol = await createUser('phase8-carol');
  success(await rpc(carol.token, 'complete_onboarding', { p_language: 'en' }), 'Onboard Carol');
  const house = success(await adminCall('save_category_template', {
    p_template_id: null, p_status: 'published', p_icon: 'home', p_sort_order: 3,
    p_name_en: 'House', p_name_fr: 'Maison', p_name_ar: 'المنزل',
  }), 'Publish house');
  const bills = [];
  for (let index = 0; index < 6; index++) {
    bills.push(success(await adminCall('save_deadline_type', {
      p_type_id: null, p_template_id: house, p_status: 'published', p_icon: 'bill', p_sort_order: index + 1,
      p_name_en: `Bill ${index}`, p_name_fr: `Facture ${index}`, p_name_ar: `فاتورة ${index}`,
    }), 'Publish bill'));
  }
  success(await adminCall('set_category_assignments', {
    p_template_id: house, p_user_ids: [rawId(carol)], p_all: false, p_active: true, p_preview: false,
  }), 'Assign house');
  for (const bill of bills) success(await setEnd(carol, (await slots(carol))[bill], '2044-04-04'), 'Bill end');
  await register(carol, 'fcm-carol-phone');
  await register(carol, 'fcm-carol-tablet');
  const busy = instant('2044-04-02');
  const errors = [];
  const workerRun = async () => {
    const claims = success(await service('notification_worker_claim', {
      p_worker: randomUUID(), p_limit: 3, p_now: busy,
    }), 'Concurrent claim');
    for (const item of claims) {
      const result = await service('notification_worker_start', {
        p_delivery_id: item.delivery_id, p_fence: item.fence, p_now: busy,
      });
      if (!result.ok) { errors.push(result.data?.code ?? result.status); continue; }
      if (result.data.action === 'send') {
        const done = await service('notification_worker_finish', {
          p_attempt_id: result.data.attempt_id, p_fence: result.data.fence, p_outcome: 'accepted', p_now: busy,
        });
        if (!done.ok) errors.push(done.data?.code ?? done.status);
      }
    }
  };
  const current = await slots(carol);
  const renewals = bills.slice(0, 3).map((bill) => setEnd(carol, current[bill], '2044-04-03'));
  const results = await Promise.all([workerRun(), workerRun(), workerRun(), workerRun(), ...renewals]);
  for (const result of results.slice(4)) {
    if (!result.ok) errors.push(result.data?.code ?? result.status);
  }
  for (let round = 0; round < 3; round++) await workerRun();
  assert.deepEqual(errors, []);
  const duplicates = sql(`select count(*)::int as n from (
      select d.reminder_id, d.installation_id from app_private.device_deliveries d
      join app_private.delivery_attempts a on a.delivery_id = d.id and a.state = 'accepted'
      group by 1, 2 having count(*) > 1) x;`, { readOnly: true })[0].n;
  assert.equal(duplicates, 0);
  const perDay = sql(`select count(*)::int as n from app_private.reminder_ledger r
      join app_private.deadlines d on d.id = r.deadline_id
      where d.user_id = ${carol.id} and r.local_day = '2044-04-02' and r.state = 'accepted';`, { readOnly: true })[0].n;
  assert.equal(perDay, 6);
  pass('concurrent workers and renewals finish without deadlocks and with one accepted reminder per deadline and device');

  console.log(`Phase 8 integration verification passed (${passed} groups).`);
} catch (error) {
  console.error(`Phase 8 verification failed after ${passed} groups: ${error.stack ?? error.message}`);
  process.exitCode = 1;
} finally {
  fixture?.dispose();
}
