// voice-transcribe: turns a voice recording into task suggestions.
//
// GET  -> today's voice allowance for the signed-in account.
// POST -> body is the whole recording (Content-Type audio/*). The function
//         checks the caller, measures the audio, reserves seconds from the
//         daily allowance, transcribes with Deepgram, cleans the transcript and
//         asks Gemini for tasks, deadline dates for the user's own items and
//         new items, written in the app language (X-App-Language: en, fr or
//         ar). Nothing is saved here: the app saves only what the user
//         confirms.
//
// Audio stays in memory for the request only. Logs hold the user id, the
// duration, the outcome and an estimated cost, never audio or text.

import { inspectAudio } from './audio.ts';
import { cleanTranscript } from './transcript.ts';
import {
  appLanguage,
  buildContext,
  defaultGeminiModel,
  emptyContext,
  type Extraction,
  extractTasks,
  type VoiceContext,
} from './extraction.ts';

type RecordBody = Record<string, unknown>;

export type VoiceDependencies = {
  url: string;
  publishableKey: string;
  serviceKey: string;
  deepgramKey?: string;
  geminiKey?: string;
  geminiModel?: string;
  globalDailySeconds?: number;
  fetch?: typeof fetch;
  now?: () => Date;
  log?: (entry: RecordBody) => void;
};

export const userDailySeconds = 300;
export const maximumRecordingSeconds = 60;
export const maximumAudioBytes = 6 * 1024 * 1024;
export const defaultGlobalDailySeconds = 12_000;
export const timeZone = 'Africa/Casablanca';
// Rough list prices used only for the cost estimate in logs.
const deepgramUsdPerMinute = 0.0058;

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function record(value: unknown): RecordBody {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? value as RecordBody : {};
}

function reply(status: number, body: RecordBody): Response {
  return Response.json(body, { status, headers: { 'cache-control': 'no-store' } });
}

function usage(data: RecordBody): RecordBody {
  return {
    limit_seconds: Number(data.limit_seconds ?? userDailySeconds),
    used_seconds_today: Number(data.used_seconds ?? 0),
    remaining_seconds_today: Number(data.remaining_seconds ?? 0),
    resets_at: typeof data.resets_at === 'string' ? data.resets_at : null,
  };
}

/** Reads the request body, stopping as soon as it is larger than the limit. */
async function readAudio(request: Request): Promise<Uint8Array<ArrayBuffer> | null> {
  const reader = request.body?.getReader();
  if (!reader) return null;
  const chunks: Uint8Array[] = [];
  let length = 0;
  try {
    while (true) {
      const chunk = await reader.read();
      if (chunk.done) break;
      length += chunk.value.byteLength;
      if (length > maximumAudioBytes) {
        await reader.cancel();
        return null;
      }
      chunks.push(chunk.value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(length);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return bytes;
}

export function createVoiceHandler(dependencies: VoiceDependencies): (request: Request) => Promise<Response> {
  const origin = new URL(dependencies.url);
  const fetcher = dependencies.fetch ?? fetch;
  const now = dependencies.now ?? (() => new Date());
  const log = dependencies.log ?? ((entry: RecordBody) => console.log(JSON.stringify(entry)));
  const globalCap = Number.isInteger(dependencies.globalDailySeconds) && dependencies.globalDailySeconds! >= 0
    ? dependencies.globalDailySeconds!
    : defaultGlobalDailySeconds;
  const configured = Boolean(dependencies.deepgramKey && dependencies.geminiKey);

  async function rpc(name: string, body: RecordBody, bearer?: string) {
    return await rpcValue(name, body, bearer).then(({ response, payload }) => ({ response, data: record(payload) }));
  }

  async function rpcValue(name: string, body: RecordBody, bearer?: string) {
    const key = bearer ? dependencies.publishableKey : dependencies.serviceKey;
    const headers: Record<string, string> = {
      apikey: key,
      'content-type': 'application/json',
      'content-profile': 'api',
      'accept-profile': 'api',
    };
    const authorization = bearer ??
      (dependencies.serviceKey.split('.').length === 3 ? 'Bearer ' + dependencies.serviceKey : undefined);
    if (authorization) headers.authorization = authorization;
    const response = await fetcher(new URL('/rest/v1/rpc/' + name, origin), {
      method: 'POST',
      headers,
      body: JSON.stringify(body),
      redirect: 'error',
      signal: AbortSignal.timeout(12_000),
    });
    const payload: unknown = await response.json().catch(() => null);
    return { response, payload };
  }

  /**
   * The user's own items, read with their own token so the database decides
   * what they can see. Without it, voice still finds tasks.
   */
  async function itemsOf(authorization: string, language: ReturnType<typeof appLanguage>): Promise<VoiceContext> {
    try {
      const result = await rpcValue('dashboard_snapshot', {}, authorization);
      return result.response.ok ? buildContext(result.payload, language) : emptyContext;
    } catch {
      return emptyContext;
    }
  }

  /** The caller's user id, checked by the database with their own token. */
  async function caller(authorization: string): Promise<string | null | 'error'> {
    const result = await rpc('voice_caller', {}, authorization);
    if (result.response.status === 401 || result.response.status === 403) return null;
    if (!result.response.ok) return result.data.code === '42501' ? null : 'error';
    return typeof result.data.user_id === 'string' && uuid.test(result.data.user_id) ? result.data.user_id : 'error';
  }

  async function finish(reservation: string, seconds: number | null) {
    const result = await rpc('voice_finish', {
      p_reservation_id: reservation,
      p_user_limit: userDailySeconds,
      p_seconds: seconds,
    });
    if (!result.response.ok) throw new Error('Usage could not be saved');
    return result.data;
  }

  async function transcribe(audio: Uint8Array<ArrayBuffer>, mimeType: string) {
    const query = new URLSearchParams({
      model: 'nova-3',
      language: 'multi',
      smart_format: 'true',
      filler_words: 'false',
      punctuate: 'true',
    });
    for (const hint of ['ar', 'fr', 'en']) query.append('language_hint', hint);
    const response = await fetcher('https://api.deepgram.com/v1/listen?' + query, {
      method: 'POST',
      headers: { authorization: 'Token ' + dependencies.deepgramKey, 'content-type': mimeType },
      body: audio,
      redirect: 'error',
      signal: AbortSignal.timeout(45_000),
    });
    if (!response.ok) {
      await response.body?.cancel();
      return null;
    }
    const payload = record(await response.json().catch(() => null));
    const duration = Number(record(payload.metadata).duration);
    const channels = record(payload.results).channels as unknown[] | undefined;
    const alternatives = record(channels?.[0]).alternatives as unknown[] | undefined;
    const transcript = record(alternatives?.[0]).transcript;
    if (typeof transcript !== 'string') return null;
    return { transcript, duration: Number.isFinite(duration) && duration > 0 ? duration : null };
  }

  async function status(userId: string): Promise<Response> {
    const result = await rpc('voice_status', {
      p_user_id: userId,
      p_user_limit: userDailySeconds,
      p_global_cap: globalCap,
    });
    if (!result.response.ok) return reply(503, { error: 'VOICE_UNAVAILABLE' });
    const today = usage(result.data);
    const code = !configured
      ? 'VOICE_NOT_CONFIGURED'
      : Number(today.used_seconds_today) >= userDailySeconds
      ? 'VOICE_DAILY_LIMIT_REACHED'
      : result.data.global_available === false
      ? 'VOICE_GLOBAL_LIMIT_REACHED'
      : null;
    return reply(200, {
      ...today,
      max_recording_seconds: maximumRecordingSeconds,
      available: code === null,
      code,
    });
  }

  async function process(request: Request, userId: string, authorization: string): Promise<Response> {
    const started = Date.now();
    const declaredLength = Number(request.headers.get('content-length') ?? 0);
    if (declaredLength > maximumAudioBytes) return reply(413, { error: 'AUDIO_TOO_LARGE' });
    const audio = await readAudio(request);
    if (!audio) return reply(413, { error: 'AUDIO_TOO_LARGE' });
    if (audio.byteLength < 64) return reply(400, { error: 'INVALID_AUDIO' });
    const info = inspectAudio(audio, request.headers.get('content-type'));
    if (!info) return reply(415, { error: 'INVALID_AUDIO' });
    if (info.seconds > maximumRecordingSeconds + 0.5) return reply(413, { error: 'AUDIO_TOO_LONG' });

    // Reserve before any paid call. The database checks the account's daily
    // seconds, the app-wide cap and the request rate in one locked step.
    const reserved = await rpc('voice_reserve', {
      p_user_id: userId,
      p_user_limit: userDailySeconds,
      p_global_cap: globalCap,
      p_max_seconds: maximumRecordingSeconds,
    });
    if (!reserved.response.ok) return reply(503, { error: 'VOICE_UNAVAILABLE' });
    if (reserved.data.ok !== true) {
      const code = String(reserved.data.code);
      log({ event: 'voice', user_id: userId, outcome: code });
      return reply(429, { error: code, ...usage(reserved.data) });
    }
    const reservation = String(reserved.data.reservation_id);
    const granted = Number(reserved.data.reserved_seconds);
    // Recorders stop a fraction of a second late; up to half a second over
    // the reservation is accepted and never charged beyond it.
    if (info.seconds > granted + 0.5) {
      // Longer than what is left today: refuse before transcribing.
      const released = await finish(reservation, null);
      log({ event: 'voice', user_id: userId, duration_s: info.seconds, outcome: 'too_long_for_allowance' });
      return reply(429, { error: 'VOICE_DAILY_LIMIT_REACHED', ...usage(released) });
    }

    let heard: { transcript: string; duration: number | null } | null;
    try {
      heard = await transcribe(audio, info.mimeType);
    } catch {
      heard = null;
    }
    audio.fill(0);
    if (!heard) {
      // Nothing was transcribed: give every reserved second back.
      const released = await finish(reservation, null);
      log({ event: 'voice', user_id: userId, duration_s: info.seconds, outcome: 'transcription_failed' });
      return reply(502, { error: 'TRANSCRIPTION_FAILED', ...usage(released) });
    }

    // The full recording counts, silences included.
    const duration = Math.max(info.seconds, heard.duration ?? 0);
    const charged = Math.min(Math.max(Math.ceil(duration - 0.05), 1), granted);
    const committed = await finish(reservation, charged);
    const transcript = cleanTranscript(heard.transcript);

    const language = appLanguage(request.headers.get('x-app-language'));
    let found: Extraction = { tasks: [], new_items: [], deadlines: [] };
    let extraction: 'ok' | 'manual' | 'empty' = transcript ? 'ok' : 'empty';
    let extractionError: string | null = null;
    if (transcript) {
      const context = await itemsOf(authorization, language);
      const result = await extractTasks(transcript, {
        apiKey: dependencies.geminiKey!,
        model: dependencies.geminiModel || defaultGeminiModel,
        fetch: fetcher,
        now: now(),
        timeZone,
        language,
        context,
      }).catch(() => ({ ok: false as const, reason: 'failed' as const }));
      if (result.ok) {
        found = { tasks: result.tasks, new_items: result.new_items, deadlines: result.deadlines };
      } else {
        extraction = 'manual';
        extractionError = result.reason === 'quota' ? 'EXTRACTION_QUOTA' : 'EXTRACTION_FAILED';
      }
    }

    log({
      event: 'voice',
      user_id: userId,
      duration_s: Math.round(duration * 10) / 10,
      charged_s: charged,
      outcome: extraction === 'manual' ? 'transcribed_extraction_' + extractionError : 'ok',
      tasks: found.tasks.length,
      deadlines: found.deadlines.length,
      new_items: found.new_items.length,
      est_cost_usd: Math.round((charged / 60) * deepgramUsdPerMinute * 10000) / 10000,
      ms: Date.now() - started,
    });

    return reply(200, {
      transcript,
      tasks: found.tasks,
      new_items: found.new_items,
      deadlines: found.deadlines,
      language,
      extraction,
      fallback: extraction === 'manual',
      extraction_error: extractionError,
      audio_duration_seconds: Math.round(duration * 10) / 10,
      charged_seconds: charged,
      timezone: timeZone,
      ...usage(committed),
    });
  }

  return async (request: Request): Promise<Response> => {
    if (request.method !== 'GET' && request.method !== 'POST') {
      return reply(405, { error: 'METHOD_NOT_ALLOWED' });
    }
    const authorization = request.headers.get('authorization');
    if (!authorization || !/^Bearer [^\s]{1,8192}$/i.test(authorization)) {
      return reply(401, { error: 'SESSION_REQUIRED' });
    }
    try {
      const userId = await caller(authorization);
      if (userId === null) return reply(401, { error: 'SESSION_REQUIRED' });
      if (userId === 'error') return reply(503, { error: 'VOICE_UNAVAILABLE' });
      if (request.method === 'GET') return await status(userId);
      if (!configured) {
        log({ event: 'voice', user_id: userId, outcome: 'not_configured' });
        return reply(503, { error: 'VOICE_NOT_CONFIGURED', message: 'voice service not configured' });
      }
      return await process(request, userId, authorization);
    } catch {
      return reply(503, { error: 'VOICE_UNAVAILABLE' });
    }
  };
}
