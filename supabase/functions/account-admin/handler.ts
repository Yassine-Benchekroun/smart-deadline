type RecordBody = Record<string, unknown>;
type Dependencies = {
  url: string;
  publishableKey: string;
  serviceKey: string;
  fetch?: typeof fetch;
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const actions = ['invite', 'deactivate', 'activate', 'delete', 'retry'];
const states = ['pending', 'running', 'failed', 'completed'];
const maximumRequestBytes = 4096;

function record(value: unknown): RecordBody {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as RecordBody
    : {};
}

async function readBody(request: Request): Promise<RecordBody> {
  const reader = request.body?.getReader();
  if (!reader) throw new Error('Request body required');
  const bytes = new Uint8Array(maximumRequestBytes);
  let length = 0;
  try {
    while (true) {
      const chunk = await reader.read();
      if (chunk.done) break;
      if (length + chunk.value.byteLength > maximumRequestBytes) {
        await reader.cancel();
        throw new Error('Request too large');
      }
      bytes.set(chunk.value, length);
      length += chunk.value.byteLength;
    }
    return record(JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(0, length))));
  } finally {
    reader.releaseLock();
  }
}

function isUuid(value: unknown): value is string {
  return typeof value === 'string' && uuid.test(value);
}

function reply(status: number, body: RecordBody): Response {
  return Response.json(body, { status, headers: { 'cache-control': 'no-store' } });
}

function outcome(data: RecordBody): Response {
  if (!isUuid(data.id) || !actions.includes(String(data.action)) || !states.includes(String(data.state))) {
    return reply(503, { error: 'ACCOUNT_ACTION_UNAVAILABLE' });
  }
  return reply(data.state === 'completed' ? 200 : 202, {
    id: data.id,
    action: data.action,
    target_user_id: isUuid(data.target_user_id) ? data.target_user_id : null,
    state: data.state,
  });
}

function denied(response: Response, data: RecordBody): Response {
  if (response.status === 401) return reply(401, { error: 'SESSION_REQUIRED' });
  if (response.status === 403 || data.code === '42501') return reply(403, { error: 'ACTION_DENIED' });
  if (response.status === 429) return reply(429, { error: 'ACTION_RATE_LIMITED' });
  if (response.status === 409 || data.code === '40001') return reply(409, { error: 'ACTION_CONFLICT' });
  if (response.status === 400 || data.code === '22023') return reply(400, { error: 'INVALID_ACTION' });
  return reply(503, { error: 'ACCOUNT_ACTION_UNAVAILABLE' });
}

export function createAccountHandler(dependencies: Dependencies): (request: Request) => Promise<Response> {
  const origin = new URL(dependencies.url);
  const fetcher = dependencies.fetch ?? fetch;

  async function send(path: string, key: string, method: string, body: RecordBody, bearer?: string) {
    const headers: Record<string, string> = { apikey: key, 'content-type': 'application/json' };
    if (bearer) headers.authorization = bearer;
    if (path.startsWith('/rest/')) {
      headers['content-profile'] = 'api';
      headers['accept-profile'] = 'api';
    }
    const response = await fetcher(new URL(path, origin), {
      method,
      headers,
      body: JSON.stringify(body),
      redirect: 'error',
      signal: AbortSignal.timeout(12_000),
    });
    const payload: unknown = await response.json().catch(() => null);
    return { response, payload, data: record(payload) };
  }

  const serverBearer = dependencies.serviceKey.split('.').length === 3
    ? 'Bearer ' + dependencies.serviceKey
    : undefined;
  const serverRpc = (name: string, arguments_: RecordBody) =>
    send('/rest/v1/rpc/' + name, dependencies.serviceKey, 'POST', arguments_, serverBearer);
  const authAdmin = (path: string, method: string, body: RecordBody) =>
    send('/auth/v1/' + path, dependencies.serviceKey, method, body, serverBearer);

  async function perform(claim: RecordBody): Promise<{ ok: boolean; target: string | null }> {
    if (claim.action === 'invite' && typeof claim.email === 'string') {
      const invite = await authAdmin('invite', 'POST', { email: claim.email });
      const id = invite.data.id ?? record(invite.data.user).id;
      if (invite.response.ok && isUuid(id)) return { ok: true, target: id };
      if (invite.data.error_code === 'email_exists' || invite.data.error_code === 'user_already_exists') {
        const reconciled = await serverRpc('reconcile_account_invite', {
          p_request_id: claim.id,
          p_claim_id: claim.claim_id,
        });
        if (reconciled.response.ok && isUuid(reconciled.payload)) {
          return { ok: true, target: reconciled.payload };
        }
      }
      return { ok: false, target: null };
    }

    if (!isUuid(claim.target_user_id)) return { ok: false, target: null };
    const target = claim.target_user_id;
    const path = 'admin/users/' + target;
    if (claim.action === 'delete') {
      const removed = await authAdmin(path, 'DELETE', { should_soft_delete: false });
      return { ok: removed.response.ok || removed.response.status === 404, target };
    }
    if (claim.action === 'activate' || claim.action === 'deactivate') {
      const updated = await authAdmin(path, 'PUT', {
        ban_duration: claim.action === 'activate' ? 'none' : '876000h',
      });
      return { ok: updated.response.ok, target };
    }
    return { ok: false, target };
  }

  return async (request: Request): Promise<Response> => {
    if (request.method !== 'POST') return reply(405, { error: 'METHOD_NOT_ALLOWED' });
    const caller = request.headers.get('authorization');
    if (!caller || !/^Bearer [^\s]{1,8192}$/i.test(caller)) {
      return reply(401, { error: 'SESSION_REQUIRED' });
    }
    if (!/^application\/json(?:\s*;|$)/i.test(request.headers.get('content-type') ?? '') ||
        Number(request.headers.get('content-length')) > maximumRequestBytes) {
      return reply(400, { error: 'INVALID_ACTION' });
    }

    let data: RecordBody;
    try {
      data = await readBody(request);
    } catch {
      return reply(400, { error: 'INVALID_ACTION' });
    }

    const { action, request_id: requestId, user_id: userId, email } = data;
    if (typeof action !== 'string' || !actions.includes(action) || !isUuid(requestId) ||
        Object.keys(data).some((key) => !['action', 'request_id', 'user_id', 'email'].includes(key))) {
      return reply(400, { error: 'INVALID_ACTION' });
    }
    if (action === 'invite'
        ? typeof email !== 'string' || email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || userId != null
        : email != null || (action === 'retry' ? userId != null : !isUuid(userId))) {
      return reply(400, { error: 'INVALID_ACTION' });
    }

    try {
      // PostgREST verifies the original caller JWT. The RPC checks the live session and app role.
      const start = await send('/rest/v1/rpc/begin_account_action', dependencies.publishableKey, 'POST', {
        p_action: action,
        p_request_id: requestId,
        p_user_id: userId ?? null,
        p_email: email ?? null,
      }, caller);
      if (!start.response.ok) return denied(start.response, start.data);
      if (String(start.data.id).toLowerCase() !== requestId.toLowerCase()) {
        return reply(503, { error: 'ACCOUNT_ACTION_UNAVAILABLE' });
      }
      if (start.data.state === 'completed') return outcome(start.data);

      const claim = await serverRpc('claim_account_action', { p_request_id: requestId });
      if (!claim.response.ok || String(claim.data.id).toLowerCase() !== requestId.toLowerCase()) {
        return outcome(start.data);
      }
      if (!isUuid(claim.data.claim_id)) return outcome(claim.data);

      let providerResult: { ok: boolean; target: string | null };
      try {
        providerResult = await perform(claim.data);
      } catch {
        providerResult = { ok: false, target: null };
      }
      const finish = await serverRpc('finish_account_action', {
        p_request_id: requestId,
        p_claim_id: claim.data.claim_id,
        p_success: providerResult.ok,
        p_target_user_id: providerResult.target,
      });
      return finish.response.ok ? outcome(finish.data) : outcome(claim.data);
    } catch {
      return reply(503, { error: 'ACCOUNT_ACTION_UNAVAILABLE' });
    }
  };
}
