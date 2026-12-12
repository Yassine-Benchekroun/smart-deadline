import assert from 'node:assert/strict';
import { denied, localAuthFixture, success } from './local_auth_fixture.mjs';

// Phase 9: private Realtime refresh signals against the local Realtime server.
// A minimal Phoenix client keeps the check independent of client libraries.

let fixture;
let passed = 0;
const sockets = [];

function pass(label) {
  console.log(`PASS ${++passed}: ${label}`);
}

const rawId = ({ id }) => id.slice(1, -1);
const stack = process.env.SMART_DEADLINE_TEST_STACK ?? 'phase9-verification';
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

class Channel {
  constructor(origin, apikey, topic, token) {
    const url = new URL('/realtime/v1/websocket', origin);
    url.protocol = 'ws:';
    url.searchParams.set('apikey', apikey);
    url.searchParams.set('vsn', '1.0.0');
    this.topic = `realtime:${topic}`;
    this.token = token;
    this.ref = 0;
    this.replies = new Map();
    this.events = [];
    this.socket = new WebSocket(url);
    sockets.push(this);
    this.socket.addEventListener('message', ({ data }) => {
      const message = JSON.parse(data);
      if (message.event === 'phx_reply' && this.replies.has(message.ref)) {
        this.replies.get(message.ref)(message.payload);
        this.replies.delete(message.ref);
      } else if (message.topic === this.topic && message.event === 'broadcast') {
        this.events.push(message.payload);
      } else if (message.topic === this.topic && ['phx_error', 'phx_close', 'system'].includes(message.event)) {
        this.events.push({ system: message.event, payload: message.payload });
      }
    });
    this.opened = new Promise((resolve, reject) => {
      this.socket.addEventListener('open', resolve, { once: true });
      this.socket.addEventListener('error', () => reject(new Error('Realtime socket failed')), { once: true });
    });
    this.heartbeat = setInterval(() => this.push('phoenix', 'heartbeat', {}), 20_000);
  }

  push(topic, event, payload) {
    const ref = String(++this.ref);
    const reply = new Promise((resolve) => this.replies.set(ref, resolve));
    this.socket.send(JSON.stringify({ topic, event, payload, ref }));
    return Promise.race([reply, sleep(10_000).then(() => ({ status: 'timeout' }))]);
  }

  async join() {
    await this.opened;
    return this.push(this.topic, 'phx_join', {
      config: { broadcast: { self: false, ack: true }, presence: { key: '' }, postgres_changes: [], private: true },
      ...(this.token ? { access_token: this.token } : {}),
    });
  }

  broadcast(event, payload) {
    return this.push(this.topic, 'broadcast', { type: 'broadcast', event, payload });
  }

  refreshes() {
    return this.events.filter((e) => e.event === 'refresh');
  }

  clear() {
    this.events.length = 0;
  }

  close() {
    clearInterval(this.heartbeat);
    this.socket.close();
  }
}

// Realtime delivers committed broadcasts asynchronously; wait for the expected
// recipients, then a short grace period so stray deliveries are seen too.
async function settle(expect, timeout = 8_000) {
  const until = Date.now() + timeout;
  while (Date.now() < until && !expect.every((c) => c.refreshes().length > 0)) await sleep(100);
  await sleep(1_000);
}

try {
  fixture = localAuthFixture(stack);
  const { createUser, elevate, rpc, origin, publishableKey } = fixture;
  const sql = (statement) => fixture.sql(statement);

  const alice = await createUser('phase9-alice');
  const bob = await createUser('phase9-bob');
  const operator = await createUser('phase9-operator');
  for (const [account, language] of [[alice, 'ar'], [bob, 'fr'], [operator, 'en']]) {
    success(await rpc(account.token, 'complete_onboarding', { p_language: language }), 'Onboard fixture');
  }
  sql(`update app_private.user_roles set role = 'admin' where user_id = ${operator.id};`);
  const admin = (await elevate(operator.token, 'Phase 9')).access_token;
  const adminCall = (operation, body) => rpc(admin, operation, body);

  const car = success(await adminCall('save_category_template', {
    p_template_id: null, p_status: 'published', p_icon: 'car', p_sort_order: 1,
    p_name_en: 'Car 1', p_name_fr: 'Voiture 1', p_name_ar: 'السيارة 1',
  }), 'Publish car');
  const insurance = success(await adminCall('save_deadline_type', {
    p_type_id: null, p_template_id: car, p_status: 'published', p_icon: 'insurance', p_sort_order: 1,
    p_name_en: 'Vehicle insurance', p_name_fr: 'Assurance automobile', p_name_ar: 'التأمين على السيارة',
  }), 'Publish insurance');
  success(await adminCall('set_category_assignments', {
    p_template_id: car, p_user_ids: [rawId(alice)], p_all: false, p_active: true, p_preview: false,
  }), 'Assign car to Alice only');

  // 1. Topic authorization.
  const aliceChannel = new Channel(origin, publishableKey, `user:${rawId(alice)}`, alice.token);
  const bobChannel = new Channel(origin, publishableKey, `user:${rawId(bob)}`, bob.token);
  const adminChannel = new Channel(origin, publishableKey, `user:${rawId(operator)}`, admin);
  for (const channel of [aliceChannel, bobChannel, adminChannel]) {
    assert.equal((await channel.join()).status, 'ok', 'An active account joins its own private topic');
  }
  const intruder = new Channel(origin, publishableKey, `user:${rawId(alice)}`, bob.token);
  assert.equal((await intruder.join()).status, 'error', 'Another account cannot join a private topic');
  const anonymous = new Channel(origin, publishableKey, `user:${rawId(alice)}`, null);
  assert.equal((await anonymous.join()).status, 'error', 'A caller without a session cannot join');
  pass('accounts join only their own private topic; other accounts and anonymous callers are refused');

  // 2. Clients cannot publish refresh signals, even on their own topic.
  const aliceSecond = new Channel(origin, publishableKey, `user:${rawId(alice)}`, alice.token);
  assert.equal((await aliceSecond.join()).status, 'ok');
  aliceChannel.clear();
  await aliceSecond.broadcast('refresh', { forged: true });
  await sleep(1_500);
  assert.equal(aliceChannel.refreshes().length, 0, 'A client broadcast must not reach subscribers');
  aliceSecond.close();
  pass('a forged client broadcast is not delivered');

  const clearAll = () => [aliceChannel, bobChannel, adminChannel].forEach((c) => c.clear());

  // 3. A catalog rename reaches the assigned account and administrators only, without data.
  clearAll();
  success(await adminCall('save_category_template', {
    p_template_id: car, p_status: 'published', p_icon: 'car', p_sort_order: 1,
    p_name_en: 'Family car', p_name_fr: 'Voiture familiale', p_name_ar: 'سيارة العائلة',
  }), 'Rename car');
  await settle([aliceChannel, adminChannel]);
  assert.ok(aliceChannel.refreshes().length > 0, 'Assigned account is told to refresh');
  assert.ok(adminChannel.refreshes().length > 0, 'Administrators are told to refresh');
  assert.equal(bobChannel.refreshes().length, 0, 'Unrelated account receives nothing');
  for (const event of aliceChannel.refreshes()) {
    assert.deepEqual(Object.keys(event.payload ?? {}).filter((k) => k !== 'id'), [], 'Signals carry no data');
  }
  pass('a catalog rename signals the assigned account and administrators, carries no data and skips others');

  // 4. A user renewal reaches that user and administrators.
  const snapshot = success(await rpc(alice.token, 'dashboard_snapshot', {}), 'Read dashboard');
  const slot = snapshot.groups.flatMap(({ types }) => types).find((t) => t.id === insurance);
  clearAll();
  success(await rpc(alice.token, 'set_deadline_end_date', {
    p_deadline_id: slot.deadline_id, p_expected_revision: slot.date_revision, p_end_date: '2029-12-12',
  }), 'Alice saves an end date');
  await settle([aliceChannel, adminChannel]);
  assert.ok(aliceChannel.refreshes().length > 0);
  assert.ok(adminChannel.refreshes().length > 0);
  assert.equal(bobChannel.refreshes().length, 0);
  pass('a deadline save signals its owner and administrators only');

  // 5. A rejected write sends nothing.
  clearAll();
  denied(await rpc(alice.token, 'set_deadline_end_date', {
    p_deadline_id: slot.deadline_id, p_expected_revision: slot.date_revision, p_end_date: '2030-01-01',
  }));
  await sleep(2_000);
  assert.equal(aliceChannel.refreshes().length, 0, 'A rolled-back write must not signal');
  pass('a rejected write sends no signal');

  // 6. Assigning a category reaches the newly assigned account.
  clearAll();
  success(await adminCall('set_category_assignments', {
    p_template_id: car, p_user_ids: [rawId(alice), rawId(bob)], p_all: false, p_active: true, p_preview: false,
  }), 'Assign car to Bob too');
  await settle([bobChannel]);
  assert.ok(bobChannel.refreshes().length > 0, 'New assignment arrives without manual refresh');
  pass('a new assignment signals the newly assigned account');

  // 7. Rule changes reach accounts holding the category.
  clearAll();
  success(await adminCall('save_notification_rule', {
    p_scope: 'template', p_scope_id: car, p_lead_days: 5, p_local_minute: 540,
    p_repeat_daily: true, p_overdue_days: 0, p_priority: 'high',
  }), 'Save a car rule');
  await settle([aliceChannel, bobChannel]);
  assert.ok(aliceChannel.refreshes().length > 0 && bobChannel.refreshes().length > 0);
  pass('a category rule change signals every account holding that category');

  // 8. Deactivation signals the account, its data access ends, and it cannot rejoin.
  clearAll();
  sql(`update app_private.profiles set status = 'deactivated' where user_id = ${bob.id};`);
  await settle([bobChannel]);
  assert.ok(bobChannel.refreshes().length > 0, 'The deactivated device is told to refresh');
  const afterDeactivation = await rpc(bob.token, 'dashboard_snapshot', {});
  assert.equal(afterDeactivation.ok, false, 'The refetch after the signal is denied');
  const rejoin = new Channel(origin, publishableKey, `user:${rawId(bob)}`, bob.token);
  assert.equal((await rejoin.join()).status, 'error', 'A deactivated account cannot join again');
  pass('deactivation signals the device, denies the refetch and blocks a new subscription');

  console.log(`Phase 9 Realtime verification passed (${passed} groups).`);
} finally {
  for (const channel of sockets) channel.close();
  fixture?.dispose();
}
