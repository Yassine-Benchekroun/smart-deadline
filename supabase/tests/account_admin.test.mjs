import assert from 'node:assert/strict';
import { test } from 'node:test';

import { createAccountHandler } from '../functions/account-admin/handler.ts';

const operation = '83b3f043-2749-4ddf-ac13-3abf956c7f39';
const claim = '7eef6352-4a1e-479f-b3fc-e1be13c45042';
const user = 'de9a4090-01f4-4d16-a874-725a25cab1bf';
const email = 'pending@example.test';
const invite = { action: 'invite', request_id: operation, email };
const record = { id: operation, action: 'invite', email, state: 'pending' };

function request(body, authorization = 'Bearer fixture-user-token') {
  return new Request('https://local.test/functions/v1/account-admin', {
    method: 'POST',
    headers: { authorization, 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });
}

function fixture(steps) {
  let index = 0;
  const run = createAccountHandler({
    url: 'https://local.test',
    publishableKey: 'fixture-public',
    serviceKey: 'fixture.server.token',
    fetch: async (url, init) => {
      const step = steps[index++];
      assert.ok(step, 'Unexpected upstream request');
      assert.equal(url.pathname, step.path);
      assert.equal(init.method, step.method ?? 'POST');
      assert.equal(init.redirect, 'error');
      const headers = new Headers(init.headers);
      assert.equal(headers.get('apikey'), step.caller ? 'fixture-public' : 'fixture.server.token');
      assert.equal(
        headers.get('authorization'),
        step.caller ? 'Bearer fixture-user-token' : 'Bearer fixture.server.token',
      );
      if (url.pathname.startsWith('/rest/')) {
        assert.equal(headers.get('content-profile'), 'api');
      }
      step.inspect?.(JSON.parse(init.body));
      return Response.json(step.body, { status: step.status ?? 200 });
    },
  });
  return { run, checked: () => assert.equal(index, steps.length) };
}

test('invalid and oversized requests stop before reaching any upstream service', async () => {
  const { run, checked } = fixture([]);
  assert.equal((await run(request(invite, ''))).status, 401);
  assert.equal((await run(request({ ...invite, user_id: user }))).status, 400);
  const body = new ReadableStream({
    start(controller) {
      controller.enqueue(new Uint8Array(3000));
      controller.enqueue(new Uint8Array(3000));
      controller.close();
    },
  });
  const oversized = new Request('https://local.test/functions/v1/account-admin', {
    method: 'POST',
    headers: { authorization: 'Bearer fixture-user-token', 'content-type': 'application/json' },
    body,
    duplex: 'half',
  });
  assert.equal((await run(oversized)).status, 400);
  checked();
});

test('a rejected caller cannot claim or perform a provider operation', async () => {
  const { run, checked } = fixture([{
    path: '/rest/v1/rpc/begin_account_action',
    caller: true,
    status: 403,
    body: { code: '42501', message: 'fixture-private-error' },
  }]);
  const response = await run(request(invite));
  assert.equal(response.status, 403);
  assert.deepEqual(await response.json(), { error: 'ACTION_DENIED' });
  checked();
});

test('invite success is acknowledged by the guarded operation and returns a safe projection', async () => {
  const { run, checked } = fixture([
    { path: '/rest/v1/rpc/begin_account_action', caller: true, body: record },
    { path: '/rest/v1/rpc/claim_account_action', body: { ...record, claim_id: claim, state: 'running' } },
    { path: '/auth/v1/invite', body: { id: user }, inspect: (body) => assert.deepEqual(body, { email }) },
    {
      path: '/rest/v1/rpc/finish_account_action',
      body: { ...record, target_user_id: user, state: 'completed' },
      inspect: (body) => assert.deepEqual(body, {
        p_request_id: operation, p_claim_id: claim, p_success: true, p_target_user_id: user,
      }),
    },
  ]);
  const response = await run(request(invite));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { id: operation, action: 'invite', target_user_id: user, state: 'completed' });
  checked();
});

test('an upstream failure remains retryable', async () => {
  const { run, checked } = fixture([
    { path: '/rest/v1/rpc/begin_account_action', caller: true, body: record },
    { path: '/rest/v1/rpc/claim_account_action', body: { ...record, claim_id: claim, state: 'running' } },
    { path: '/auth/v1/invite', status: 503, body: { message: 'fixture-private-error' } },
    {
      path: '/rest/v1/rpc/finish_account_action',
      body: { ...record, state: 'failed' },
      inspect: (body) => assert.equal(body.p_success, false),
    },
  ]);
  const response = await run(request(invite));
  assert.equal(response.status, 202);
  assert.deepEqual(await response.json(), { id: operation, action: 'invite', target_user_id: null, state: 'failed' });
  checked();
});

test('retry completes deletion if the provider already removed the authorized target', async () => {
  const deletion = { id: operation, action: 'delete', target_user_id: user, state: 'pending' };
  const { run, checked } = fixture([
    { path: '/rest/v1/rpc/begin_account_action', caller: true, body: deletion },
    { path: '/rest/v1/rpc/claim_account_action', body: { ...deletion, claim_id: claim, state: 'running' } },
    { path: '/auth/v1/admin/users/' + user, method: 'DELETE', status: 404, body: {} },
    {
      path: '/rest/v1/rpc/finish_account_action',
      body: { ...deletion, state: 'completed' },
      inspect: (body) => assert.equal(body.p_success, true),
    },
  ]);
  const response = await run(request({ action: 'retry', request_id: operation }));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ...deletion, state: 'completed' });
  checked();
});
