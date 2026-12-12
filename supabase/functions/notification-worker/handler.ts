// Phase 7 push worker. Supabase Cron calls it every minute with a dedicated
// secret. The database decides eligibility; this function only performs the
// provider handoff and records each outcome through fenced RPC calls.

type RecordBody = Record<string, unknown>;

export type ServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
};

type Dependencies = {
  url: string;
  serviceKey: string;
  workerSecret: string;
  serviceAccount: ServiceAccount;
  fetch?: typeof fetch;
  now?: () => number;
  batchSize?: number;
  budgetMs?: number;
};

type Outcome = {
  outcome: 'accepted' | 'retry' | 'failed' | 'unregistered' | 'uncertain';
  code: string;
  providerId?: string;
  retryAfter?: number;
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const scope = 'https://www.googleapis.com/auth/firebase.messaging';
const providerTimeoutMs = 10_000;

function record(value: unknown): RecordBody {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as RecordBody
    : {};
}

function reply(status: number, body: RecordBody): Response {
  return Response.json(body, { status, headers: { 'cache-control': 'no-store' } });
}

function base64Url(bytes: Uint8Array | string): string {
  const data = typeof bytes === 'string' ? new TextEncoder().encode(bytes) : bytes;
  let binary = '';
  for (const byte of data) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function pemBytes(pem: string): Uint8Array<ArrayBuffer> {
  const body = pem.replace(/-----(BEGIN|END) PRIVATE KEY-----/g, '').replace(/\s+/g, '');
  const binary = atob(body);
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

// Constant-time comparison of the shared Cron secret.
export function sameSecret(given: string, expected: string): boolean {
  const left = new TextEncoder().encode(given);
  const right = new TextEncoder().encode(expected);
  let difference = left.length ^ right.length;
  for (let index = 0; index < Math.max(left.length, right.length); index++) {
    difference |= (left[index] ?? 0) ^ (right[index] ?? 0);
  }
  return difference === 0 && right.length >= 32;
}

export async function signedAssertion(account: ServiceAccount, issuedAt: number): Promise<string> {
  const header = base64Url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claims = base64Url(JSON.stringify({
    iss: account.client_email,
    scope,
    aud: account.token_uri ?? 'https://oauth2.googleapis.com/token',
    iat: issuedAt,
    exp: issuedAt + 3600,
  }));
  const key = await crypto.subtle.importKey(
    'pkcs8', pemBytes(account.private_key), { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign'],
  );
  const signature = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(`${header}.${claims}`));
  return `${header}.${claims}.${base64Url(new Uint8Array(signature))}`;
}

// Classify an FCM HTTP v1 response. A structured provider error is definite;
// a gateway page or network failure leaves the handoff uncertain.
export function classify(status: number, payload: unknown, retryAfterHeader: string | null): Outcome {
  const data = record(payload);
  if (status >= 200 && status < 300 && typeof data.name === 'string') {
    return { outcome: 'accepted', code: 'accepted', providerId: data.name };
  }
  const error = record(data.error);
  const details = Array.isArray(error.details) ? error.details.map(record) : [];
  const fcmCode = details.map((detail) => detail.errorCode).find((code) => typeof code === 'string');
  const code = String(fcmCode ?? error.status ?? '');
  const seconds = Number(retryAfterHeader);
  const retryAfter = Number.isFinite(seconds) && seconds >= 0 ? Math.min(seconds, 3600) : undefined;
  if (!code) return { outcome: 'uncertain', code: `http_${status}` };
  switch (code) {
    case 'UNREGISTERED':
      return { outcome: 'unregistered', code };
    case 'QUOTA_EXCEEDED':
    case 'RESOURCE_EXHAUSTED':
      return { outcome: 'retry', code, retryAfter: Math.max(retryAfter ?? 60, 60) };
    case 'UNAVAILABLE':
    case 'INTERNAL':
      return { outcome: 'retry', code, retryAfter };
    default:
      return { outcome: 'failed', code: code.replace(/[^A-Za-z0-9_]/g, '').slice(0, 64) || 'failed' };
  }
}

export function fcmMessage(start: RecordBody): RecordBody {
  const data = record(start.data);
  const high = start.priority === 'high';
  return {
    message: {
      token: start.token,
      notification: { title: start.title, body: start.body },
      data: Object.fromEntries(Object.entries(data).map(([key, value]) => [key, String(value)])),
      android: {
        priority: high ? 'high' : 'normal',
        ttl: `${Number(start.ttl_seconds)}s`,
        notification: {
          tag: start.tag,
          channel_id: 'deadline_reminders',
          notification_priority: high ? 'PRIORITY_HIGH' : 'PRIORITY_DEFAULT',
          visibility: 'PRIVATE',
        },
      },
    },
  };
}

export function createNotificationWorker(dependencies: Dependencies): (request: Request) => Promise<Response> {
  const origin = new URL(dependencies.url);
  const fetcher = dependencies.fetch ?? fetch;
  const now = dependencies.now ?? Date.now;
  const batchSize = dependencies.batchSize ?? 50;
  const budgetMs = dependencies.budgetMs ?? 40_000;
  let cachedToken: { value: string; expiresAt: number } | null = null;
  const serverBearer = dependencies.serviceKey.split('.').length === 3
    ? 'Bearer ' + dependencies.serviceKey
    : undefined;

  async function rpc(name: string, body: RecordBody): Promise<unknown> {
    const headers: Record<string, string> = {
      apikey: dependencies.serviceKey,
      'content-type': 'application/json',
      'content-profile': 'api',
      'accept-profile': 'api',
    };
    if (serverBearer) headers.authorization = serverBearer;
    const response = await fetcher(new URL('/rest/v1/rpc/' + name, origin), {
      method: 'POST', headers, body: JSON.stringify(body), redirect: 'error', signal: AbortSignal.timeout(12_000),
    });
    const payload: unknown = await response.json().catch(() => null);
    if (!response.ok) throw new Error(`Worker RPC ${name} failed with HTTP ${response.status}`);
    return payload;
  }

  async function accessToken(): Promise<string> {
    if (cachedToken && cachedToken.expiresAt > now() + 60_000) return cachedToken.value;
    const account = dependencies.serviceAccount;
    const assertion = await signedAssertion(account, Math.floor(now() / 1000));
    const response = await fetcher(account.token_uri ?? 'https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }),
      redirect: 'error',
      signal: AbortSignal.timeout(providerTimeoutMs),
    });
    const data = record(await response.json().catch(() => null));
    if (!response.ok || typeof data.access_token !== 'string') throw new Error('Google authorization failed');
    cachedToken = { value: data.access_token, expiresAt: now() + Number(data.expires_in ?? 3600) * 1000 };
    return cachedToken.value;
  }

  async function handoff(start: RecordBody, token: string): Promise<Outcome> {
    let response: Response;
    try {
      response = await fetcher(
        `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(dependencies.serviceAccount.project_id)}/messages:send`,
        {
          method: 'POST',
          headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
          body: JSON.stringify(fcmMessage(start)),
          redirect: 'error',
          signal: AbortSignal.timeout(providerTimeoutMs),
        },
      );
    } catch {
      return { outcome: 'uncertain', code: 'network_error' };
    }
    const payload: unknown = await response.json().catch(() => null);
    return classify(response.status, payload, response.headers.get('retry-after'));
  }

  return async (request: Request): Promise<Response> => {
    if (request.method !== 'POST') return reply(405, { error: 'METHOD_NOT_ALLOWED' });
    const header = request.headers.get('authorization') ?? '';
    const given = header.startsWith('Bearer ') ? header.slice(7) : '';
    if (!sameSecret(given, dependencies.workerSecret)) return reply(401, { error: 'WORKER_SECRET_REQUIRED' });

    const started = now();
    const summary = { claimed: 0, sent: 0, accepted: 0, retry: 0, failed: 0, unregistered: 0, uncertain: 0, skipped: 0 };
    let token: string;
    try {
      // Authorization happens before any claim, outside the final gate.
      token = await accessToken();
    } catch {
      return reply(503, { error: 'PROVIDER_AUTHORIZATION_FAILED' });
    }

    try {
      const worker = crypto.randomUUID();
      while (now() - started < budgetMs) {
        const claims = await rpc('notification_worker_claim', { p_worker: worker, p_limit: batchSize });
        const batch = Array.isArray(claims) ? claims.map(record) : [];
        if (batch.length === 0) break;
        summary.claimed += batch.length;
        for (const claim of batch) {
          if (!uuid.test(String(claim.delivery_id)) || now() - started >= budgetMs) continue;
          const start = record(await rpc('notification_worker_start', {
            p_delivery_id: claim.delivery_id, p_fence: claim.fence,
          }));
          if (start.action !== 'send' || !uuid.test(String(start.attempt_id))) {
            summary.skipped++;
            continue;
          }
          summary.sent++;
          const result = await handoff(start, token);
          summary[result.outcome]++;
          await rpc('notification_worker_finish', {
            p_attempt_id: start.attempt_id,
            p_fence: start.fence,
            p_outcome: result.outcome,
            p_provider_code: result.code,
            p_provider_id: result.providerId ?? null,
            p_retry_after_seconds: result.retryAfter ?? null,
          });
        }
        if (batch.length < batchSize) break;
      }
      return reply(200, summary);
    } catch {
      // Unfinished handoffs stay fenced; the next sweep records them as uncertain.
      return reply(503, { error: 'WORKER_UNAVAILABLE', ...summary });
    }
  };
}
