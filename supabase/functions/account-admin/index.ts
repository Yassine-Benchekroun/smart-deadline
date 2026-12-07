import { createAccountHandler } from './handler.ts';

function configuredKey(mapName: string, legacyName: string): string {
  const map = Deno.env.get(mapName);
  if (map) {
    const value: unknown = JSON.parse(map);
    if (value && typeof value === 'object' && 'default' in value &&
        typeof value.default === 'string' && value.default) return value.default;
  }
  const legacy = Deno.env.get(legacyName);
  if (!legacy) throw new Error('Account administration keys are missing');
  return legacy;
}

const url = Deno.env.get('SUPABASE_URL');
if (!url) throw new Error('Supabase URL is missing');

Deno.serve(createAccountHandler({
  url,
  publishableKey: configuredKey('SUPABASE_PUBLISHABLE_KEYS', 'SUPABASE_ANON_KEY'),
  serviceKey: configuredKey('SUPABASE_SECRET_KEYS', 'SUPABASE_SERVICE_ROLE_KEY'),
}));
