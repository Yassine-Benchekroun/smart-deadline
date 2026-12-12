import assert from 'node:assert/strict';
import { generateKeyPairSync, verify } from 'node:crypto';
import { test } from 'node:test';

import {
  classify, createNotificationWorker, fcmMessage, sameSecret, signedAssertion,
} from '../functions/notification-worker/handler.ts';

const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
const account = {
  project_id: 'smart-deadline-test',
  client_email: 'worker@smart-deadline-test.iam.gserviceaccount.com',
  private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
};
const secret = 'w'.repeat(48);
const delivery = '0d8f2f0e-5b8a-4c1b-9a47-2b0f86a4d001';
const attempt = '0d8f2f0e-5b8a-4c1b-9a47-2b0f86a4d002';
const start = {
  action: 'send', attempt_id: attempt, fence: 3, token: 'device-token', title: 'Urgent · Smart Deadline · Car',
  body: 'Vehicle insurance (Car) expires in 3 days, on 12/12/2029.', locale: 'en', priority: 'high',
  tag: 'reminder-1', ttl_seconds: 1800, data: { route: 'deadline', deadline_id: 'd', reminder_id: 'r', date_revision: '2' },
};

function json(status, body, headers = {}) {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });
}

function harness(fcmResponse) {
  const calls = [];
  const finishes = [];
  let claimed = false;
  const run = createNotificationWorker({
    url: 'https://local.test',
    serviceKey: 'fixture.server.token',
    workerSecret: secret,
    serviceAccount: account,
    now: () => Date.parse('2029-12-09T10:00:00Z'),
    fetch: async (input, init) => {
      const url = new URL(String(input));
      calls.push(url.pathname);
      assert.equal(init.redirect, 'error');
      if (url.hostname === 'oauth2.googleapis.com') {
        const form = new URLSearchParams(String(init.body));
        assert.equal(form.get('grant_type'), 'urn:ietf:params:oauth:grant-type:jwt-bearer');
        return json(200, { access_token: 'google-token', expires_in: 3600 });
      }
      if (url.hostname === 'fcm.googleapis.com') {
        assert.equal(url.pathname, '/v1/projects/smart-deadline-test/messages:send');
        assert.equal(new Headers(init.headers).get('authorization'), 'Bearer google-token');
        const body = JSON.parse(init.body);
        assert.equal(body.message.token, 'device-token');
        return fcmResponse();
      }
      const headers = new Headers(init.headers);
      assert.equal(headers.get('apikey'), 'fixture.server.token');
      assert.equal(headers.get('authorization'), 'Bearer fixture.server.token');
      const body = JSON.parse(init.body);
      if (url.pathname.endsWith('/notification_worker_claim')) {
        const result = claimed ? [] : [{ delivery_id: delivery, fence: 2 }];
        claimed = true;
        return json(200, result);
      }
      if (url.pathname.endsWith('/notification_worker_start')) {
        assert.deepEqual(body, { p_delivery_id: delivery, p_fence: 2 });
        return json(200, start);
      }
      if (url.pathname.endsWith('/notification_worker_finish')) {
        finishes.push(body);
        return json(200, { recorded: true });
      }
      throw new Error(`Unexpected request ${url}`);
    },
  });
  const call = (authorization = `Bearer ${secret}`) => run(new Request('https://local.test/functions/v1/notification-worker', {
    method: 'POST', headers: { authorization },
  }));
  return { call, calls, finishes };
}

test('the Cron secret is compared in constant time and must be long', () => {
  assert.equal(sameSecret(secret, secret), true);
  assert.equal(sameSecret('w'.repeat(47), secret), false);
  assert.equal(sameSecret('short', 'short'), false);
});

test('the Google assertion is an RS256 JWT for the FCM scope', async () => {
  const jwt = await signedAssertion(account, 1_900_000_000);
  const [header, claims, signature] = jwt.split('.');
  assert.deepEqual(JSON.parse(Buffer.from(header, 'base64url')), { alg: 'RS256', typ: 'JWT' });
  const body = JSON.parse(Buffer.from(claims, 'base64url'));
  assert.equal(body.scope, 'https://www.googleapis.com/auth/firebase.messaging');
  assert.equal(body.aud, 'https://oauth2.googleapis.com/token');
  assert.equal(body.exp - body.iat, 3600);
  assert.ok(verify('sha256', Buffer.from(`${header}.${claims}`), publicKey, Buffer.from(signature, 'base64url')));
});

test('provider responses map to accepted, retry, revoked, failed and uncertain outcomes', () => {
  const fcmError = (status, errorCode) => ({
    error: { status, details: [{ '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode }] },
  });
  assert.deepEqual(classify(200, { name: 'projects/p/messages/1' }, null),
    { outcome: 'accepted', code: 'accepted', providerId: 'projects/p/messages/1' });
  assert.equal(classify(404, fcmError('NOT_FOUND', 'UNREGISTERED'), null).outcome, 'unregistered');
  assert.deepEqual(classify(429, fcmError('RESOURCE_EXHAUSTED', 'QUOTA_EXCEEDED'), '5'),
    { outcome: 'retry', code: 'QUOTA_EXCEEDED', retryAfter: 60 });
  assert.deepEqual(classify(503, fcmError('UNAVAILABLE', 'UNAVAILABLE'), '120'),
    { outcome: 'retry', code: 'UNAVAILABLE', retryAfter: 120 });
  assert.equal(classify(400, fcmError('INVALID_ARGUMENT', 'INVALID_ARGUMENT'), null).outcome, 'failed');
  assert.equal(classify(403, fcmError('PERMISSION_DENIED', 'SENDER_ID_MISMATCH'), null).code, 'SENDER_ID_MISMATCH');
  assert.deepEqual(classify(502, null, null), { outcome: 'uncertain', code: 'http_502' });
});

test('the Android message carries a stable tag, TTL, channel and string route data', () => {
  const message = fcmMessage(start).message;
  assert.equal(message.android.notification.tag, 'reminder-1');
  assert.equal(message.android.ttl, '1800s');
  assert.equal(message.android.priority, 'high');
  assert.equal(message.android.notification.channel_id, 'deadline_reminders');
  assert.deepEqual(message.data, start.data);
  assert.equal(message.notification.title, start.title);
});

test('the worker refuses callers without the secret before any upstream request', async () => {
  const { call, calls } = harness(() => json(200, { name: 'x' }));
  assert.equal((await call('Bearer wrong')).status, 401);
  assert.equal((await call('')).status, 401);
  assert.deepEqual(calls, []);
});

test('a run authorizes first, then claims, starts, sends and records the provider outcome', async () => {
  const { call, calls, finishes } = harness(() => json(200, { name: 'projects/p/messages/42' }));
  const response = await call();
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    claimed: 1, sent: 1, accepted: 1, retry: 0, failed: 0, unregistered: 0, uncertain: 0, skipped: 0,
  });
  assert.equal(calls[0], '/token');
  assert.deepEqual(finishes, [{
    p_attempt_id: attempt, p_fence: 3, p_outcome: 'accepted', p_provider_code: 'accepted',
    p_provider_id: 'projects/p/messages/42', p_retry_after_seconds: null,
  }]);
});

test('a network failure during handoff is recorded as uncertain', async () => {
  const { call, finishes } = harness(() => { throw new TypeError('connection reset'); });
  assert.equal((await call()).status, 200);
  assert.equal(finishes[0].p_outcome, 'uncertain');
  assert.equal(finishes[0].p_provider_code, 'network_error');
});
