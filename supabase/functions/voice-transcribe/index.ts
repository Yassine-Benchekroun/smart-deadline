import { createVoiceHandler } from './handler.ts';

function configuredKey(mapName: string, legacyName: string): string {
  const map = Deno.env.get(mapName);
  if (map) {
    const value: unknown = JSON.parse(map);
    if (value && typeof value === 'object' && 'default' in value &&
        typeof value.default === 'string' && value.default) return value.default;
  }
  const legacy = Deno.env.get(legacyName);
  if (!legacy) throw new Error('Supabase keys are missing');
  return legacy;
}

const url = Deno.env.get('SUPABASE_URL');
if (!url) throw new Error('Supabase URL is missing');

// Provider keys are server-only secrets. When one is missing the function
// answers VOICE_NOT_CONFIGURED instead of failing; values are never logged.
const globalSeconds = Number(Deno.env.get('VOICE_GLOBAL_DAILY_SECONDS'));

Deno.serve(createVoiceHandler({
  url,
  publishableKey: configuredKey('SUPABASE_PUBLISHABLE_KEYS', 'SUPABASE_ANON_KEY'),
  serviceKey: configuredKey('SUPABASE_SECRET_KEYS', 'SUPABASE_SERVICE_ROLE_KEY'),
  deepgramKey: Deno.env.get('DEEPGRAM_API_KEY')?.trim() || undefined,
  geminiKey: Deno.env.get('GEMINI_API_KEY')?.trim() || undefined,
  geminiModel: Deno.env.get('GEMINI_MODEL')?.trim() || undefined,
  globalDailySeconds: Deno.env.get('VOICE_GLOBAL_DAILY_SECONDS')?.trim() && Number.isInteger(globalSeconds)
    ? globalSeconds
    : undefined,
}));
