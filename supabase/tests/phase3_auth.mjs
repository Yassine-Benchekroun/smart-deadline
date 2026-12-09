import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { setTimeout } from 'node:timers/promises';
import { createAccountHandler } from '../functions/account-admin/handler.ts';
import { denied, localAuthFixture, newPassword, one, success, uuid } from './local_auth_fixture.mjs';

const subject = {
  invite: 'Your Smart Deadline invitation',
  recovery: 'Reset your Smart Deadline password',
  reauthentication: 'Confirm your Smart Deadline password change',
};
let fixture;
let deno;
let passed = 0;

function pass(label) {
  passed += 1;
  console.log(`PASS ${passed}: ${label}`);
}

function claim(token, field) {
  return JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString())[field];
}

async function mailCode(mailUrl, email, expectedSubject) {
  const mail = new URL(mailUrl);
  assert.equal(mail.hostname, '127.0.0.1', 'Mail capture must be local');

  async function get(path) {
    const response = await fetch(new URL(path, mail), {
      signal: AbortSignal.timeout(4_000), redirect: 'error',
    });
    assert.ok(response.ok, `Local mail capture returned HTTP ${response.status}`);
    return response.json();
  }

  for (let attempt = 0; attempt < 15; attempt += 1) {
    const { messages } = await get('/api/v1/messages?limit=50');
    const matched = messages.find((message) => message.Subject === expectedSubject
      && message.To?.some((recipient) => recipient.Address === email));
    if (matched) {
      const message = await get(`/api/v1/message/${encodeURIComponent(matched.ID)}`);
      const code = message.HTML?.match(/<strong>\s*([0-9]{6,8})\s*<\/strong>/i)?.[1];
      assert.ok(code, 'Expected an OTP from the checked-in mail template');
      return code;
    }
    await setTimeout(1_000);
  }
  throw new Error('Expected authentication email was not captured');
}

try {
  fixture = localAuthFixture(process.env.SMART_DEADLINE_TEST_STACK ?? 'phase3-verification');
  const { request, rpc, rows, createUser, signIn, elevate, sql, origin, publishableKey, serviceKey } = fixture;
  const edgeMode = process.env.SMART_DEADLINE_TEST_EDGE ?? 'portable';
  assert.ok(['native', 'deno', 'portable'].includes(edgeMode), 'Unknown local Edge test mode');
  const handlerConfig = { url: origin.href, publishableKey, serviceKey };
  const localHandler = createAccountHandler(handlerConfig);
  const bearer = (token) => token ? { authorization: `Bearer ${token}` } : {};
  const edgeUrl = new URL('/functions/v1/account-admin', origin);
  const denoUrl = 'http://127.0.0.1:8000/';
  if (edgeMode === 'deno') {
    let startFailed = false;
    deno = spawn('deno', [
      'run', '--no-prompt', `--allow-net=0.0.0.0:8000,${origin.host}`,
      '--allow-env=SUPABASE_URL,SUPABASE_PUBLISHABLE_KEYS,SUPABASE_SECRET_KEYS',
      'supabase/functions/account-admin/index.ts',
    ], {
      env: {
        ...process.env,
        SUPABASE_URL: origin.origin,
        SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: publishableKey }),
        SUPABASE_SECRET_KEYS: JSON.stringify({ default: serviceKey }),
      },
      stdio: 'ignore',
    });
    deno.on('error', () => { startFailed = true; });
    let ready = false;
    for (let attempt = 0; attempt < 20 && !startFailed && deno.exitCode === null; attempt += 1) {
      const response = await fetch(denoUrl, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(1_000),
      }).catch(() => null);
      if (response?.status === 401 && (await response.json()).error === 'SESSION_REQUIRED') {
        ready = true;
        break;
      }
      await setTimeout(250);
    }
    assert.ok(ready && deno.exitCode === null, 'Local Deno account handler did not start');
  }
  async function action(token, data, handler) {
    if (edgeMode === 'native' && !handler) {
      return request(edgeUrl.pathname, { token, method: 'POST', body: data });
    }
    const accountRequest = new Request(edgeMode === 'deno' && !handler ? denoUrl : edgeUrl, {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...bearer(token) },
      body: JSON.stringify(data),
    });
    const response = edgeMode === 'deno' && !handler
      ? await fetch(accountRequest, { redirect: 'error', signal: AbortSignal.timeout(15_000) })
      : await (handler ?? localHandler)(accountRequest);
    return { ok: response.ok, status: response.status, data: await response.json() };
  }

  const state = (token) => rpc(token, 'auth_state', {});
  async function noProfile(token) {
    const result = await rows(token, 'profiles');
    if (result.ok) assert.deepEqual(result.data, []);
    else denied(result);
  }
  const otp = (email, type, token) => request('/auth/v1/verify', {
    method: 'POST', body: { email, type, token },
  });
  const setPassword = (token, password, nonce) => request('/auth/v1/user', {
    token, method: 'PUT', body: { password, nonce },
  });
  const change = (name, userId) => ({ action: name, request_id: randomUUID(), user_id: userId });

  const setup = await createUser('phase3-owner', { role: 'admin' });
  const setupId = setup.id.slice(1, -1);
  denied(await state());
  const beforeBootstrap = success(await state(setup.token), 'Read owner before trusted bootstrap');
  assert.equal(beforeBootstrap.status, 'pending');
  assert.equal(beforeBootstrap.role, 'user');
  assert.equal(beforeBootstrap.needs_password, false);
  denied(await rpc(setup.token, 'bootstrap_first_admin', { p_user_id: setupId, p_language: 'en' }));
  const onboardedOwner = success(await rpc(setup.token, 'complete_onboarding', { p_language: 'en' }),
    'Complete ordinary owner account setup');
  assert.equal(onboardedOwner.status, 'active');
  assert.equal(onboardedOwner.role, 'user');
  sql(`select app_private.bootstrap_first_admin(${setup.id}::uuid, 'en');`);
  sql(`
    do $verify$
    begin
      begin
        perform app_private.bootstrap_first_admin(${setup.id}::uuid, 'en');
        raise exception 'The first-admin bootstrap executed twice';
      exception when sqlstate '55000' then
        null;
      end;
    end $verify$;
  `);
  assert.equal(success(await state(setup.token), 'Check pre-bootstrap token'), null);
  pass('managed profile provisioning, protected role and one-time owner bootstrap');

  const owner = await signIn(setup.email, setup.password);
  const ownerState = success(await state(owner.access_token), 'Read unverified administrator state');
  assert.equal(ownerState.role, 'admin');
  assert.equal(ownerState.needs_mfa, true);
  const inviteEmail = `phase3-invite-${randomUUID()}@example.test`;
  const invitation = { action: 'invite', request_id: randomUUID(), email: inviteEmail };
  denied(await action(undefined, invitation), 'SESSION_REQUIRED');
  denied(await action(owner.access_token, invitation), 'ACTION_DENIED');
  const elevated = await elevate(owner.access_token, 'Phase 3 administrator');
  const admin = elevated.access_token;
  assert.equal(claim(admin, 'aal'), 'aal2');
  assert.equal(success(await state(admin), 'Read verified administrator state').needs_mfa, false);
  pass('real managed TOTP gates privileged account actions');

  const invited = success(await action(admin, invitation), 'Send managed invitation');
  assert.equal(invited.state, 'completed');
  assert.ok(invited.target_user_id, 'Invitation must record its managed identity');
  const inviteAgain = success(await action(admin, invitation), 'Replay acknowledged invitation');
  assert.equal(inviteAgain.target_user_id, invited.target_user_id);
  const inviteToken = await mailCode(fixture.mailUrl, inviteEmail, subject.invite);
  const invitedSession = success(await otp(inviteEmail, 'invite', inviteToken), 'Redeem captured invitation');
  const invitedToken = invitedSession.access_token;
  denied(await otp(inviteEmail, 'invite', inviteToken));
  const invitedProfile = success(await state(invitedToken), 'Read invited profile');
  assert.equal(invitedProfile.status, 'pending');
  assert.equal(invitedProfile.needs_password, true);
  await noProfile(invitedToken);
  denied(await rpc(invitedToken, 'complete_onboarding', { p_language: 'ar' }));
  const firstPassword = newPassword();
  success(await setPassword(invitedToken, firstPassword), 'Set initial managed password');
  denied(await rpc(invitedToken, 'complete_onboarding', { p_language: 'ar' }));
  const initialSignIn = await signIn(inviteEmail, firstPassword);
  const active = success(await rpc(initialSignIn.access_token, 'complete_onboarding', { p_language: 'ar' }),
    'Complete onboarding with the password-authenticated session');
  assert.equal(active.status, 'active');
  assert.equal(active.role, 'user');
  assert.equal(active.language, 'ar');
  assert.equal(active.needs_password, false);
  denied(await action(initialSignIn.access_token, { ...invitation, request_id: randomUUID() }), 'ACTION_DENIED');
  pass('real invitation email, single-use OTP and password-plus-locale onboarding');

  const session = initialSignIn;
  const refreshed = success(await request('/auth/v1/token?grant_type=refresh_token', {
    method: 'POST', body: { refresh_token: session.refresh_token },
  }), 'Refresh managed session');
  assert.ok(refreshed.refresh_token && refreshed.refresh_token !== session.refresh_token,
    'Managed refresh token must rotate');
  assert.equal(success(await state(refreshed.access_token), 'Read after refresh').language, 'ar');
  success(await request('/auth/v1/logout?scope=local', { token: refreshed.access_token, method: 'POST' }),
    'Revoke the current managed session');
  assert.equal(success(await state(refreshed.access_token), 'Check revoked access token'), null);
  pass('password sign-in, refresh rotation and immediate managed session revocation');

  success(await request('/auth/v1/recover', { method: 'POST', body: { email: inviteEmail } }),
    'Request managed recovery');
  const recoveryCode = await mailCode(fixture.mailUrl, inviteEmail, subject.recovery);
  const recovery = success(await otp(inviteEmail, 'recovery', recoveryCode), 'Redeem captured recovery OTP');
  assert.equal(success(await state(recovery.access_token), 'Read recovery session state').needs_password, true);
  await noProfile(recovery.access_token);
  denied(await rpc(recovery.access_token, 'complete_onboarding', { p_language: 'ar' }));
  const replacementPassword = newPassword();
  success(await setPassword(recovery.access_token, replacementPassword), 'Set recovery password');
  denied(await otp(inviteEmail, 'recovery', recoveryCode));
  denied(await request('/auth/v1/token?grant_type=password', {
    method: 'POST', body: { email: inviteEmail, password: firstPassword },
  }));
  const recovered = await signIn(inviteEmail, replacementPassword);
  assert.equal(success(await state(recovered.access_token), 'Read recovered session').language, 'ar');
  pass('real recovery email, one-time code and replacement password');

  const userId = invited.target_user_id;
  const oldSession = uuid(claim(recovered.access_token, 'session_id'));
  // Age only this synthetic session while leaving its signed access token valid.
  sql(`update auth.sessions set created_at = clock_timestamp() - interval '25 hours' where id = ${oldSession};`);
  denied(await action(recovered.access_token, change('delete', userId)), 'ACTION_DENIED');
  assert.equal(success(await state(recovered.access_token), 'Read old but active session').status, 'active');
  const changedPassword = newPassword();
  denied(await setPassword(recovered.access_token, changedPassword), 'reauthentication_needed');
  success(await request('/auth/v1/reauthenticate', { token: recovered.access_token }),
    'Request secure password-change code');
  const nonce = await mailCode(fixture.mailUrl, inviteEmail, subject.reauthentication);
  success(await setPassword(recovered.access_token, changedPassword, nonce), 'Change password with captured nonce');
  const changed = await signIn(inviteEmail, changedPassword);
  pass('aged sessions cannot self-delete and password changes can require a real email nonce');

  denied(await action(admin, { ...invitation, request_id: randomUUID() }), 'ACTION_CONFLICT');
  const searchParams = { p_query: inviteEmail, p_limit: 10 };
  denied(await rpc(recovered.access_token, 'search_accounts', searchParams), '42501');
  const found = one(await rpc(admin, 'search_accounts', searchParams), 'Find invited account by email');
  assert.equal(found.user_id, userId);
  denied(await rpc(recovered.access_token, 'update_account_name', {
    p_user_id: setupId, p_display_name: 'Untrusted update',
  }), '42501');
  success(await rpc(admin, 'update_account_name', { p_user_id: userId, p_display_name: 'Phase 3 fixture' }),
    'Edit account as verified administrator');
  const named = one(await rpc(admin, 'search_accounts', searchParams), 'Read admin edit');
  assert.equal(named.display_name, 'Phase 3 fixture');
  pass('account search and edits require live administrator authorization');

  const template = success(await rpc(admin, 'save_category_template', {
    p_template_id: null, p_status: 'published', p_icon: 'fixture', p_sort_order: 0,
    p_name_en: 'Fixture', p_name_fr: 'Exemple', p_name_ar: 'نموذج',
  }), 'Create assigned category for lifecycle checks');
  const type = success(await rpc(admin, 'save_deadline_type', {
    p_type_id: null, p_template_id: template, p_status: 'published', p_icon: 'test',
    p_sort_order: 0, p_name_en: 'Type', p_name_fr: 'Type', p_name_ar: 'نوع',
  }), 'Create assigned deadline type');
  success(await rpc(admin, 'set_category_assignments', {
    p_template_id: template, p_user_ids: [userId], p_all: false, p_active: true, p_preview: false,
  }), 'Assign the deadline to the lifecycle fixture account');
  const deadline = one(await rows(changed.access_token, 'deadlines', `&type_id=eq.${type}`),
    'Read assigned deadline');
  const saved = success(await rpc(changed.access_token, 'set_deadline_end_date', {
    p_deadline_id: deadline.id, p_expected_revision: deadline.date_revision, p_end_date: '2099-12-12',
  }), 'Save fixture deadline before deactivation');
  const job = randomUUID();
  const installation = randomUUID();
  sql(`
    do $lifecycle$
    begin
      insert into app_private.reminder_ledger(id, user_id, deadline_id, date_revision, local_day, scheduled_at)
        values (${uuid(job)}, ${uuid(userId)}, ${uuid(saved.id)}, 1, date '2099-12-11', clock_timestamp());
      insert into app_private.device_installations(id, user_id, session_id, proof_digest, permission_granted)
        values (${uuid(installation)}, ${uuid(userId)}, ${uuid(claim(changed.access_token, 'session_id'))},
          decode(repeat('ab', 32), 'hex'), true);
    end $lifecycle$;
  `);
  const deactivate = change('deactivate', userId);
  const transientHandler = createAccountHandler({
    ...handlerConfig,
    fetch: (url, options) => new URL(url).pathname === `/auth/v1/admin/users/${userId}`
      && options?.method === 'PUT' ? Promise.resolve(new Response(null, { status: 503 })) : fetch(url, options),
  });
  const paused = await action(admin, deactivate, transientHandler);
  assert.equal(paused.status, 202, 'A provider failure must leave a retryable account action');
  assert.equal(paused.data?.state, 'pending');
  const blocked = await rows(changed.access_token, 'profiles');
  if (blocked.ok) assert.deepEqual(blocked.data, []);
  else denied(blocked);
  assert.equal(one(await rows(admin, 'notification_history', `&id=eq.${job}`),
    'Read affected reminder after deactivation').state, 'cancelled');
  const detached = sql(`
    select user_id is null and session_id is null and fcm_token is null
      and not permission_granted and binding_generation = 1 as severed
    from app_private.device_installations where id = ${uuid(installation)};
  `, { readOnly: true });
  assert.equal((detached.rows ?? detached)[0]?.severed, true);
  const resumed = success(await action(admin, { action: 'retry', request_id: deactivate.request_id }),
    'Retry original durable action against managed Auth');
  assert.equal(resumed.state, 'completed');
  denied(await request('/auth/v1/token?grant_type=password', {
    method: 'POST', body: { email: inviteEmail, password: changedPassword },
  }));
  const reactivated = success(await action(admin, change('activate', userId)), 'Reactivate blocked user');
  assert.equal(reactivated.state, 'completed');
  assert.equal(success(await state(changed.access_token), 'Old token after reactivation'), null);
  const returned = await signIn(inviteEmail, changedPassword);
  assert.equal(success(await state(returned.access_token), 'New session after reactivation').status, 'active');
  pass('provider outage leaves retryable lifecycle work and old sessions stay denied after activation');

  denied(await action(admin, change('deactivate', setupId)));
  denied(await action(admin, change('delete', setupId)));
  assert.equal(success(await state(admin), 'Read protected owner after invalid removal').status, 'active');
  denied(await action(returned.access_token, change('delete', setupId)), 'ACTION_DENIED');
  pass('the last active administrator and other users are protected from deletion');

  const selected = await rows(returned.access_token, 'profiles');
  assert.ok(selected.ok && selected.data?.length === 1, 'Expected the authenticated account before removal');
  const deleted = success(await action(returned.access_token, change('delete', userId)), 'Delete own account');
  assert.equal(deleted.state, 'completed');
  const missingIdentity = await request(`/auth/v1/admin/users/${userId}`, { key: serviceKey, token: serviceKey });
  assert.equal(missingIdentity.status, 404, 'Managed identity must be removed');
  const visible = success(await rows(admin, 'profiles', `&user_id=eq.${userId}`), 'Read account after deletion');
  assert.deepEqual(visible, []);
  assert.deepEqual(success(await rows(admin, 'deadlines', `&id=eq.${saved.id}`), 'Read erased deadline'), []);
  assert.deepEqual(success(await rows(admin, 'notification_history', `&id=eq.${job}`), 'Read erased reminder'), []);
  denied(await request('/auth/v1/token?grant_type=password', {
    method: 'POST', body: { email: inviteEmail, password: changedPassword },
  }));
  pass('confirmed account deletion removes the app profile and managed Auth identity');

  console.log(`Phase 3 real Auth and account lifecycle verification passed (${passed} groups, ${edgeMode} mode).`);
} catch (error) {
  console.error(`Phase 3 verification failed after ${passed} groups: ${error.message}`);
  const location = error.stack?.split('\n').find((line) => /^\s+at .*phase3_auth\.mjs:\d+:\d+\)?$/.test(line));
  if (location) console.error(location.trim());
  process.exitCode = 1;
} finally {
  deno?.kill();
  fixture?.dispose();
}
