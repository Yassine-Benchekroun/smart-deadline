import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { mkdtempSync, rmSync, rmdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const requestTimeout = 15_000;

export function uuid(value) {
  assert.ok(/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(value), 'Expected a fixture UUID');
  return `'${value}'`;
}

function errorCode(data) {
  const code = data?.error_code ?? data?.code ?? data?.error;
  return /^[a-z0-9_]{1,64}$/i.test(String(code ?? '')) ? code : 'none';
}

export function success(result, label) {
  assert.ok(result.ok, `${label} returned HTTP ${result.status} (${errorCode(result.data)})`);
  return result.data;
}

export function one(result, label) {
  const data = success(result, label);
  assert.equal(data.length, 1, `${label} should return exactly one row`);
  return data[0];
}

export function denied(result, code) {
  assert.equal(result.ok, false, 'Protected operation unexpectedly succeeded');
  if (code) assert.equal(errorCode(result.data), code);
}

export function totp(secret) {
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
    throw new Error(`Local CLI command failed: ${label}${detail ? ` (${detail})` : ''}`);
  }
}

export function newPassword() {
  return `Sd-!${randomBytes(24).toString('base64url')}`;
}

export function localAuthFixture(stack) {
  assert.match(stack, /^phase[2345]-verification$/, 'Expected a named disposable local stack');
  const config = JSON.parse(cli(
    ['stack', 'status', '--stack', stack, '--env', '--output-format', 'json'],
    'inspect disposable local stack',
  ));
  const origin = new URL(config.API_URL);
  const database = new URL(config.DB_URL);
  for (const address of [origin, database]) {
    assert.equal(address.hostname, '127.0.0.1', 'Fixture requires an isolated loopback runtime');
  }
  const publishableKey = config.PUBLISHABLE_KEY ?? config.ANON_KEY;
  const serviceKey = config.SERVICE_ROLE_KEY ?? config.SECRET_KEY;
  assert.ok(publishableKey && serviceKey, 'Expected local Auth signing keys');
  const project = mkdtempSync(join(tmpdir(), 'smartdeadline-auth-fixture-'));
  const sqlFile = join(project, 'fixture.sql');

  function sql(statement, { readOnly = false } = {}) {
    writeFileSync(sqlFile, statement, { mode: 0o600 });
    const args = ['db', 'query', '--stack', stack, '--file', sqlFile, '--output-format', 'json'];
    if (readOnly) args.push('--read-only');
    const result = cli(args, readOnly ? 'read-only fixture query' : 'fixture setup');
    if (readOnly) return JSON.parse(result);
  }

  async function request(path, {
    token, key = publishableKey, method = 'GET', body, schema = 'api',
  } = {}) {
    const target = new URL(path, origin);
    assert.equal(target.origin, origin.origin, 'Fixture refuses to send credentials outside its local API');
    const headers = { apikey: key };
    if (token) headers.authorization = `Bearer ${token}`;
    if (path.startsWith('/rest/')) {
      headers['accept-profile'] = schema;
      headers['content-profile'] = schema;
    }
    if (body !== undefined) headers['content-type'] = 'application/json';
    const response = await fetch(target, {
      method,
      headers,
      redirect: 'error',
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(requestTimeout),
    });
    let data = null;
    try {
      data = await response.json();
    } catch {
      // Only status is reported when a provider does not return JSON.
    }
    return { ok: response.ok, status: response.status, data };
  }

  async function signIn(email, password) {
    return success(await request('/auth/v1/token?grant_type=password', {
      method: 'POST',
      body: { email, password },
    }), 'Sign in fixture user');
  }

  async function createUser(label, metadata = {}) {
    const email = `${label}-${randomUUID()}@example.test`;
    const password = newPassword();
    const user = success(await request('/auth/v1/admin/users', {
      key: serviceKey,
      token: serviceKey,
      method: 'POST',
      body: { email, password, email_confirm: true, user_metadata: metadata },
    }), `Create fixture user ${label}`);
    const session = await signIn(email, password);
    assert.ok(session.access_token && session.refresh_token, 'Auth did not issue a session');
    return { id: uuid(user.id), email, password, token: session.access_token, session };
  }

  async function elevate(token, friendlyName) {
    const factor = success(await request('/auth/v1/factors', {
      token, method: 'POST', body: { factor_type: 'totp', friendly_name: friendlyName },
    }), 'Enroll local administrator MFA');
    const factorPath = `/auth/v1/factors/${factor.id}`;
    const challenge = success(await request(`${factorPath}/challenge`, {
      token, method: 'POST', body: {},
    }), 'Challenge local administrator MFA');
    return success(await request(`${factorPath}/verify`, {
      token, method: 'POST', body: { challenge_id: challenge.id, code: totp(factor.totp.secret) },
    }), 'Verify local administrator MFA');
  }

  return {
    origin,
    publishableKey,
    serviceKey,
    mailUrl: config.MAILPIT_URL ?? config.INBUCKET_URL,
    request,
    rpc: (token, name, body) => request(`/rest/v1/rpc/${name}`, { token, method: 'POST', body }),
    rows: (token, name, query = '') => request(`/rest/v1/${name}?select=*${query}`, { token }),
    createUser,
    signIn,
    elevate,
    sql,
    dispose() {
      rmSync(sqlFile, { force: true });
      rmdirSync(project);
    },
  };
}
