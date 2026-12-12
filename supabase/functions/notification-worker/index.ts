import { createNotificationWorker, type ServiceAccount } from './handler.ts';

function configuredKey(mapName: string, legacyName: string): string {
  const map = Deno.env.get(mapName);
  if (map) {
    const value: unknown = JSON.parse(map);
    if (value && typeof value === 'object' && 'default' in value &&
        typeof value.default === 'string' && value.default) return value.default;
  }
  const legacy = Deno.env.get(legacyName);
  if (!legacy) throw new Error('Worker database key is missing');
  return legacy;
}

function required(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`${name} is missing`);
  return value;
}

const account = JSON.parse(required('FCM_SERVICE_ACCOUNT')) as ServiceAccount;
if (!account.project_id || !account.client_email || !account.private_key) {
  throw new Error('FCM_SERVICE_ACCOUNT is incomplete');
}

Deno.serve(createNotificationWorker({
  url: required('SUPABASE_URL'),
  serviceKey: configuredKey('SUPABASE_SECRET_KEYS', 'SUPABASE_SERVICE_ROLE_KEY'),
  workerSecret: required('NOTIFICATION_WORKER_SECRET'),
  serviceAccount: account,
}));
