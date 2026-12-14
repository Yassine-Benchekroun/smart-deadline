import assert from 'node:assert/strict';
import { test } from 'node:test';

import { createVoiceHandler } from '../functions/voice-transcribe/handler.ts';
import { inspectAudio } from '../functions/voice-transcribe/audio.ts';
import { cleanTranscript } from '../functions/voice-transcribe/transcript.ts';
import {
  appLanguage, buildContext, extractionSchema, localTimestamp, validateExtraction, validateTasks,
} from '../functions/voice-transcribe/extraction.ts';

const userId = 'de9a4090-01f4-4d16-a874-725a25cab1bf';
const fixedNow = new Date('2026-12-14T10:00:00Z');

// --- Audio fixtures ---------------------------------------------------------

/** A WAV file of silence: silence must count like speech. */
function wav(seconds, rate = 8000) {
  const dataBytes = Math.round(seconds * rate) * 2;
  const bytes = new Uint8Array(44 + dataBytes);
  const view = new DataView(bytes.buffer);
  const text = (offset, value) => [...value].forEach((c, i) => { bytes[offset + i] = c.charCodeAt(0); });
  text(0, 'RIFF'); view.setUint32(4, 36 + dataBytes, true); text(8, 'WAVE');
  text(12, 'fmt '); view.setUint32(16, 16, true); view.setUint16(20, 1, true); view.setUint16(22, 1, true);
  view.setUint32(24, rate, true); view.setUint32(28, rate * 2, true); view.setUint16(32, 2, true); view.setUint16(34, 16, true);
  text(36, 'data'); view.setUint32(40, dataBytes, true);
  return bytes;
}

function box(type, ...parts) {
  const body = parts.reduce((sum, part) => sum + part.length, 0);
  const bytes = new Uint8Array(8 + body);
  new DataView(bytes.buffer).setUint32(0, 8 + body);
  [...type].forEach((c, i) => { bytes[4 + i] = c.charCodeAt(0); });
  let offset = 8;
  for (const part of parts) { bytes.set(part, offset); offset += part.length; }
  return bytes;
}

/** A minimal M4A, the format the Android app records. */
function m4a(seconds) {
  const mvhd = new Uint8Array(100);
  const view = new DataView(mvhd.buffer);
  view.setUint32(12, 1000); // timescale
  view.setUint32(16, Math.round(seconds * 1000)); // duration
  return Buffer.concat([
    box('ftyp', new TextEncoder().encode('M4A isom')),
    box('moov', box('mvhd', mvhd)),
    box('mdat', new Uint8Array(256)),
  ]);
}

// --- Fake Supabase, Deepgram and Gemini ---------------------------------------

class FakeDatabase {
  constructor() {
    this.day = '2026-12-14';
    this.users = new Map();
    this.global = { used: 0, reserved: 0 };
    this.reservations = new Map();
    this.next = 0;
  }
  mine() {
    const key = `${userId}:${this.day}`;
    if (!this.users.has(key)) this.users.set(key, { used: 0, reserved: 0, requests: 0 });
    return this.users.get(key);
  }
  resets() {
    const next = new Date(this.day + 'T00:00:00Z');
    next.setUTCDate(next.getUTCDate() + 1);
    return next.toISOString().replace('.000Z', '+00:00');
  }
  status(limit, cap) {
    const mine = this.mine();
    return {
      limit_seconds: limit, used_seconds: Math.min(mine.used, limit),
      remaining_seconds: Math.max(limit - mine.used - mine.reserved, 0),
      global_available: this.global.used + this.global.reserved < cap, resets_at: this.resets(),
    };
  }
  reserve({ p_user_limit: limit, p_global_cap: cap, p_max_seconds: max }) {
    const mine = this.mine();
    const remaining = Math.max(limit - mine.used - mine.reserved, 0);
    const globalRemaining = Math.max(cap - this.global.used - this.global.reserved, 0);
    const code = limit - mine.used <= 0 ? 'VOICE_DAILY_LIMIT_REACHED'
      : globalRemaining <= 0 ? 'VOICE_GLOBAL_LIMIT_REACHED'
      : remaining <= 0 ? 'VOICE_DAILY_LIMIT_REACHED' : null;
    if (code) return { ok: false, code, ...this.status(limit, cap) };
    const seconds = Math.min(max, remaining, globalRemaining);
    const id = `00000000-0000-4000-8000-${String(++this.next).padStart(12, '0')}`;
    this.reservations.set(id, { seconds, mine });
    mine.reserved += seconds; mine.requests++; this.global.reserved += seconds;
    return { ok: true, reservation_id: id, reserved_seconds: seconds, ...this.status(limit, cap) };
  }
  finish({ p_reservation_id: id, p_user_limit: limit, p_seconds: seconds }) {
    const held = this.reservations.get(id);
    assert.ok(held, 'unknown reservation');
    this.reservations.delete(id);
    const charged = Math.min(seconds ?? 0, held.seconds);
    held.mine.reserved -= held.seconds; held.mine.used += charged;
    this.global.reserved -= held.seconds; this.global.used += charged;
    return { charged_seconds: charged, ...this.status(limit, 1e9) };
  }
}

function deepgramReply(transcript, duration) {
  return Response.json({ metadata: { duration }, results: { channels: [{ alternatives: [{ transcript }] }] } });
}

// The user's dashboard: two cars and a hidden house, named per language.
const ids = {
  vehicle: '10000000-0000-4000-8000-000000000001',
  home: '10000000-0000-4000-8000-000000000002',
  clio: '20000000-0000-4000-8000-000000000001',
  dacia: '20000000-0000-4000-8000-000000000002',
  house: '20000000-0000-4000-8000-000000000003',
  insurance: '30000000-0000-4000-8000-000000000001',
  inspection: '30000000-0000-4000-8000-000000000002',
  homeInsurance: '30000000-0000-4000-8000-000000000003',
  clioInsurance: '40000000-0000-4000-8000-000000000001',
  clioInspection: '40000000-0000-4000-8000-000000000002',
  daciaInsurance: '40000000-0000-4000-8000-000000000003',
  daciaInspection: '40000000-0000-4000-8000-000000000004',
  houseInsurance: '40000000-0000-4000-8000-000000000005',
};
const vehicleNames = { en: 'Vehicle', fr: 'Véhicule', ar: 'مركبة' };
const vehicleTypes = (insurance, inspection) => [
  { id: ids.insurance, deadline_id: insurance, names: { en: 'Insurance', fr: 'Assurance', ar: 'التأمين' }, end_date: null },
  { id: ids.inspection, deadline_id: inspection, names: { en: 'Technical inspection', fr: 'Visite technique', ar: 'الفحص التقني' }, end_date: '2027-01-10' },
];
const dashboard = {
  today: '2026-12-14',
  groups: [
    { id: ids.clio, template_id: ids.vehicle, custom_name: true, hidden: false,
      names: { en: 'Clio', fr: 'Clio', ar: 'Clio' }, category_names: vehicleNames,
      types: vehicleTypes(ids.clioInsurance, ids.clioInspection) },
    { id: ids.dacia, template_id: ids.vehicle, custom_name: true, hidden: false,
      names: { en: "Dad's car", fr: 'Voiture de papa', ar: 'سيارة أبي' }, category_names: vehicleNames,
      types: vehicleTypes(ids.daciaInsurance, ids.daciaInspection) },
    { id: ids.house, template_id: ids.home, custom_name: false, hidden: true,
      names: { en: 'Home', fr: 'Maison', ar: 'المنزل' }, category_names: { en: 'Home', fr: 'Maison', ar: 'المنزل' },
      types: [{ id: ids.homeInsurance, deadline_id: ids.houseInsurance, names: { en: 'Insurance' }, end_date: null }] },
  ],
};

function geminiReply(value) {
  return Response.json({ candidates: [{ content: { parts: [{ text: JSON.stringify(value) }] } }] });
}

function setup({
  db = new FakeDatabase(),
  deepgram = (_init) => deepgramReply('Uh, I need to, um, pay the the electricity bill tomorrow.', 47.2),
  gemini = () => geminiReply({ tasks: [{ title: 'Pay the electricity bill', due_at: '2026-12-15T09:00:00+01:00', priority: 'normal', notes: '', confidence: 0.9 }] }),
  caller = () => Response.json({ user_id: userId, role: 'user' }),
  keys = true,
  globalDailySeconds,
  snapshot = () => Response.json(dashboard),
} = {}) {
  const calls = { deepgram: 0, gemini: 0, deepgramUrls: [], geminiBodies: [], snapshots: 0 };
  const logs = [];
  const handler = createVoiceHandler({
    url: 'https://local.test',
    publishableKey: 'fixture-public',
    serviceKey: 'fixture.server.token',
    deepgramKey: keys ? 'fixture-deepgram' : undefined,
    geminiKey: keys ? 'fixture-gemini' : undefined,
    globalDailySeconds,
    now: () => fixedNow,
    log: (entry) => logs.push(entry),
    fetch: async (url, init) => {
      const address = new URL(url);
      if (address.hostname === 'api.deepgram.com') {
        calls.deepgram++;
        calls.deepgramUrls.push(address);
        assert.equal(new Headers(init.headers).get('authorization'), 'Token fixture-deepgram');
        return deepgram(init);
      }
      if (address.hostname === 'generativelanguage.googleapis.com') {
        calls.gemini++;
        calls.geminiBodies.push(JSON.parse(init.body));
        assert.equal(new Headers(init.headers).get('x-goog-api-key'), 'fixture-gemini');
        return gemini(calls.gemini);
      }
      const name = address.pathname.replace('/rest/v1/rpc/', '');
      const body = JSON.parse(init.body);
      const headers = new Headers(init.headers);
      if (name === 'voice_caller') {
        assert.equal(headers.get('apikey'), 'fixture-public');
        return caller(headers.get('authorization'));
      }
      if (name === 'dashboard_snapshot') {
        // Read with the user's own token, never the server key.
        assert.equal(headers.get('apikey'), 'fixture-public');
        assert.equal(headers.get('authorization'), 'Bearer fixture-user-token');
        assert.deepEqual(body, {});
        calls.snapshots++;
        return snapshot();
      }
      assert.equal(headers.get('apikey'), 'fixture.server.token', 'usage writes use the server key');
      if (name === 'voice_status') return Response.json(db.status(body.p_user_limit, body.p_global_cap));
      if (name === 'voice_reserve') return Response.json(db.reserve(body));
      if (name === 'voice_finish') return Response.json(db.finish(body));
      throw new Error('Unexpected request ' + address);
    },
  });
  return { handler, calls, db, logs };
}

function upload(bytes, { type = 'audio/wav', authorization = 'Bearer fixture-user-token', language } = {}) {
  const headers = { 'content-type': type };
  if (language) headers['x-app-language'] = language;
  if (authorization) headers.authorization = authorization;
  return new Request('https://local.test/functions/v1/voice-transcribe', { method: 'POST', headers, body: bytes });
}

// --- Tests ------------------------------------------------------------------

test('a user under the limit gets a cleaned transcript and tasks, and silence counts', async () => {
  const { handler, calls, db, logs } = setup();
  const response = await handler(upload(wav(47)));
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.transcript, 'I need to pay the electricity bill tomorrow.');
  assert.deepEqual(body.tasks, [{
    title: 'Pay the electricity bill', due_at: '2026-12-15T08:00:00.000Z', priority: 'normal', notes: '', confidence: 0.9,
  }]);
  assert.equal(body.fallback, false);
  // The whole 47.2 s recording counts, rounded up, even though it is silence.
  assert.equal(body.charged_seconds, 48);
  assert.equal(body.used_seconds_today, 48);
  assert.equal(body.remaining_seconds_today, 252);
  assert.equal(body.resets_at, '2026-12-15T00:00:00+00:00');
  assert.equal(db.mine().used, 48);
  assert.equal(db.mine().reserved, 0);
  // Deepgram settings.
  const query = calls.deepgramUrls[0].searchParams;
  assert.equal(query.get('model'), 'nova-3');
  assert.equal(query.get('language'), 'multi');
  assert.equal(query.get('filler_words'), 'false');
  assert.equal(query.get('smart_format'), 'true');
  assert.deepEqual(query.getAll('language_hint'), ['ar', 'fr', 'en']);
  // Gemini gets the cleaned text, the time and the time zone, never the raw text.
  const prompt = calls.geminiBodies[0].contents[0].parts[0].text;
  assert.ok(prompt.includes(localTimestamp(fixedNow, 'Africa/Casablanca')));
  assert.match(prompt, /Africa\/Casablanca/);
  assert.doesNotMatch(prompt, /\bum\b/);
  assert.equal(calls.geminiBodies[0].generationConfig.responseMimeType, 'application/json');
  // Logs carry no transcript or audio.
  assert.doesNotMatch(JSON.stringify(logs), /electricity/);
  assert.equal(logs[0].user_id, userId);
});

test('a user at 300 seconds gets 429 and neither provider is called', async () => {
  const { handler, calls, db } = setup();
  db.mine().used = 300;
  const response = await handler(upload(wav(5)));
  assert.equal(response.status, 429);
  const body = await response.json();
  assert.equal(body.error, 'VOICE_DAILY_LIMIT_REACHED');
  assert.equal(body.remaining_seconds_today, 0);
  assert.equal(body.resets_at, '2026-12-15T00:00:00+00:00');
  assert.equal(calls.deepgram, 0);
  assert.equal(calls.gemini, 0);
});

test('the global daily cap rejects before any provider call', async () => {
  const { handler, calls, db } = setup({ globalDailySeconds: 100 });
  db.global.used = 100;
  const response = await handler(upload(wav(5)));
  assert.equal(response.status, 429);
  assert.equal((await response.json()).error, 'VOICE_GLOBAL_LIMIT_REACHED');
  assert.equal(calls.deepgram + calls.gemini, 0);
});

test('parallel requests cannot go past 300 seconds', async () => {
  let release;
  const gate = new Promise((resolve) => { release = resolve; });
  const { handler, db } = setup({
    deepgram: async () => { await gate; return deepgramReply('call the bank', 60); },
  });
  db.mine().used = 200;
  const pending = Array.from({ length: 5 }, () => handler(upload(wav(60))));
  await new Promise((resolve) => setTimeout(resolve, 20));
  release();
  const responses = await Promise.all(pending);
  const statuses = responses.map((response) => response.status).sort();
  // 100 s were left: one 60 s recording fits; the second only had 40 s left,
  // which is less than its 60 s, so it is refused before transcription.
  assert.deepEqual(statuses, [200, 429, 429, 429, 429]);
  assert.equal(db.mine().used, 260);
  assert.ok(db.mine().used <= 300);
  assert.equal(db.mine().reserved, 0);
});

test('a recording longer than what is left today is refused and not charged', async () => {
  const { handler, calls, db } = setup();
  db.mine().used = 280;
  const response = await handler(upload(wav(30)));
  assert.equal(response.status, 429);
  assert.equal((await response.json()).remaining_seconds_today, 20);
  assert.equal(calls.deepgram, 0);
  assert.equal(db.mine().used, 280);
  assert.equal(db.mine().reserved, 0);
});

test('a Deepgram failure gives the whole reservation back', async () => {
  const { handler, calls, db } = setup({ deepgram: () => new Response('down', { status: 500 }) });
  const response = await handler(upload(wav(20)));
  assert.equal(response.status, 502);
  const body = await response.json();
  assert.equal(body.error, 'TRANSCRIPTION_FAILED');
  assert.equal(body.remaining_seconds_today, 300);
  assert.equal(db.mine().used, 0);
  assert.equal(db.mine().reserved, 0);
  assert.equal(calls.gemini, 0);
});

test('a Gemini quota error still returns the cleaned transcript and the seconds count', async () => {
  const { handler, calls, db } = setup({ gemini: () => Response.json({ error: { status: 'RESOURCE_EXHAUSTED' } }, { status: 429 }) });
  const response = await handler(upload(wav(10)));
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.fallback, true);
  assert.equal(body.extraction, 'manual');
  assert.equal(body.extraction_error, 'EXTRACTION_QUOTA');
  assert.equal(body.transcript, 'I need to pay the electricity bill tomorrow.');
  assert.deepEqual(body.tasks, []);
  assert.equal(calls.gemini, 1, 'a quota error is not retried');
  assert.equal(db.mine().used, 48);
});

test('an invalid Gemini answer is retried once, then falls back', async () => {
  const { handler, calls } = setup({ gemini: () => geminiReply({ tasks: [{ title: 'x', due_at: 'tomorrow', priority: 'normal', notes: '', confidence: 1 }] }) });
  const body = await (await handler(upload(wav(5)))).json();
  assert.equal(calls.gemini, 2);
  assert.equal(body.fallback, true);
  assert.equal(body.extraction_error, 'EXTRACTION_FAILED');
});

test('an invalid answer followed by a valid one uses the second', async () => {
  const good = { tasks: [{ title: 'Appeler maman', due_at: null, priority: 'normal', notes: '', confidence: 0.8 }] };
  const { handler, calls } = setup({ gemini: (n) => n === 1 ? geminiReply({ nope: true }) : geminiReply(good) });
  const body = await (await handler(upload(wav(5)))).json();
  assert.equal(calls.gemini, 2);
  assert.equal(body.fallback, false);
  assert.equal(body.tasks[0].due_at, null, 'no deadline is invented');
});

test('usage starts again on a new day', async () => {
  const { handler, db } = setup({ deepgram: () => deepgramReply('call the bank', 5) });
  db.mine().used = 300;
  assert.equal((await handler(upload(wav(5)))).status, 429);
  db.day = '2026-12-15';
  const response = await handler(upload(wav(5)));
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.used_seconds_today, 5);
  assert.equal(body.resets_at, '2026-12-16T00:00:00+00:00');
});

test('unauthenticated, oversized and invalid uploads stop before any paid call', async () => {
  const rejected = setup({ caller: () => Response.json({ code: '42501' }, { status: 400 }) });
  assert.equal((await rejected.handler(upload(wav(5), { authorization: null }))).status, 401);
  assert.equal((await rejected.handler(upload(wav(5)))).status, 401);

  const { handler, calls, db } = setup();
  assert.equal((await handler(upload(new Uint8Array(7 * 1024 * 1024)))).status, 413);
  const notAudio = new TextEncoder().encode('<html>'.repeat(40));
  assert.equal((await handler(upload(notAudio, { type: 'text/html' }))).status, 415);
  assert.equal((await handler(upload(notAudio))).status, 415, 'content must match the declared type');
  assert.equal((await handler(upload(wav(5), { type: 'audio/mpeg' }))).status, 415);
  assert.equal((await handler(upload(wav(61)))).status, 413, 'more than 60 seconds');
  assert.equal(calls.deepgram + calls.gemini, 0);
  assert.equal(db.mine().used + db.mine().reserved, 0);
});

test('missing provider keys answer "not configured" without calling anyone', async () => {
  const { handler, calls } = setup({ keys: false });
  const response = await handler(upload(wav(5)));
  assert.equal(response.status, 503);
  const body = await response.json();
  assert.equal(body.error, 'VOICE_NOT_CONFIGURED');
  assert.equal(body.message, 'voice service not configured');
  assert.doesNotMatch(JSON.stringify(body), /fixture/);
  assert.equal(calls.deepgram + calls.gemini, 0);
});

test('the status endpoint reports today\'s allowance', async () => {
  const { handler, db } = setup();
  db.mine().used = 78;
  const response = await handler(new Request('https://local.test/functions/v1/voice-transcribe', {
    headers: { authorization: 'Bearer fixture-user-token' },
  }));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    limit_seconds: 300, used_seconds_today: 78, remaining_seconds_today: 222,
    resets_at: '2026-12-15T00:00:00+00:00', max_recording_seconds: 60, available: true, code: null,
  });
  db.mine().used = 300;
  const full = await (await handler(new Request('https://local.test/functions/v1/voice-transcribe', {
    headers: { authorization: 'Bearer fixture-user-token' },
  }))).json();
  assert.equal(full.available, false);
  assert.equal(full.code, 'VOICE_DAILY_LIMIT_REACHED');
});

test('M4A recordings are measured from the file', () => {
  assert.equal(inspectAudio(m4a(12.5), 'audio/mp4').seconds, 12.5);
  assert.equal(inspectAudio(m4a(12.5), 'audio/x-m4a').format, 'mp4');
  assert.equal(inspectAudio(wav(3), 'audio/wav').seconds, 3);
  assert.equal(inspectAudio(m4a(3), 'audio/wav'), null);
});

test('fillers and stutters are removed, meaning is kept', () => {
  assert.equal(cleanTranscript('euh je je dois payer euh la facture demain'), 'je dois payer la facture demain');
  assert.equal(cleanTranscript('Hmm. Mhmm, call mom ahh tonight'), 'call mom tonight');
  assert.equal(cleanTranscript('ghda, ehh, khassni nkhless la facture'), 'ghda khassni nkhless la facture');
  assert.equal(cleanTranscript('to- tomorrow I I go'), 'tomorrow I go');
  assert.equal(cleanTranscript('ممم خاصني نخلص الضو غدا'), 'خاصني نخلص الضو غدا');
  // Meaningful words stay: Darija "ah"/"اه" (yes), "أهم" (most important), "shwiya shwiya" (slowly).
  assert.equal(cleanTranscript('ah, shwiya shwiya'), 'ah, shwiya shwiya');
  assert.equal(cleanTranscript('اه أهم حاجة'), 'اه أهم حاجة');
  assert.equal(cleanTranscript('  uh   um  '), '');
});

test('the task schema is enforced strictly', () => {
  const task = { title: 'Pay', due_at: null, priority: 'high', notes: '', confidence: 0.5 };
  assert.deepEqual(validateTasks({ tasks: [task] }), [task]);
  assert.equal(validateTasks({ tasks: [{ ...task, priority: 'urgent' }] }), null);
  assert.equal(validateTasks({ tasks: [{ ...task, confidence: 2 }] }), null);
  assert.equal(validateTasks({ tasks: [{ ...task, extra: 1 }] }), null);
  assert.equal(validateTasks({ tasks: [{ ...task, due_at: '2026-12-15' }] }), null);
  assert.equal(validateTasks([task]), null);
});

test('the prompt uses Casablanca local time and its UTC offset', () => {
  // Summer 2026 outside Ramadan: UTC+1, so 23:30 UTC is already the next day.
  assert.equal(localTimestamp(new Date('2026-06-14T23:30:00Z'), 'Africa/Casablanca'),
    '2026-06-15T00:30:00+01:00 (Monday)');
  assert.match(localTimestamp(fixedNow, 'Africa/Casablanca'), /^2026-12-14T1[01]:00:00\+0[01]:00 \(Monday\)$/);
});

// --- Deadlines, new items and the app language ---------------------------------

const englishContext = () => buildContext(dashboard, 'en');

test('the app language is read from the request, French by default', () => {
  assert.equal(appLanguage('en'), 'en');
  assert.equal(appLanguage('ar-MA'), 'ar');
  assert.equal(appLanguage('FR'), 'fr');
  assert.equal(appLanguage('de'), 'fr');
  assert.equal(appLanguage(null), 'fr');
});

test('the context lists visible items and sections in the app language, without ids or dates', () => {
  const context = buildContext(dashboard, 'fr');
  assert.deepEqual(context.categories.map((c) => [c.ref, c.name, c.sections.map((s) => s.name)]),
    [['c1', 'Véhicule', ['Assurance', 'Visite technique']]]);
  assert.deepEqual(context.items.map((i) => [i.ref, i.name]), [['i1', 'Clio'], ['i2', 'Voiture de papa']]);
  assert.deepEqual(buildContext(null, 'fr'), { categories: [], items: [] });
  const schema = extractionSchema(context, 'fr');
  assert.deepEqual(schema.properties.deadlines.items.properties.item.enum, ['i1', 'i2', 'n1', 'n2', 'n3', 'n4', 'n5']);
  assert.deepEqual(schema.properties.deadlines.items.properties.section.enum, ['t1', 't2']);
  assert.deepEqual(Object.keys(extractionSchema().properties), ['tasks']);
});

test('a spoken deadline sets the right section of the right item, written in the app language', async () => {
  const { handler, calls } = setup({
    deepgram: () => deepgramReply("L'assurance de la Clio se termine le 3 mars, et ajoute ma nouvelle voiture Dacia Logan, visite technique le 5 juin. Appeler le garage demain.", 9),
    gemini: () => geminiReply({
      tasks: [{ title: 'Call the garage', due_at: '2026-12-15T09:00:00+00:00', priority: 'normal', notes: '', confidence: 0.9 }],
      new_items: [{ ref: 'n1', category: 'c1', name: 'Dacia Logan' }],
      deadlines: [
        { item: 'i1', section: 't1', end_date: '2027-03-03', confidence: 0.95 },
        { item: 'n1', section: 't2', end_date: '2027-06-05', confidence: 0.9 },
      ],
    }),
  });
  const response = await handler(upload(wav(9), { language: 'en' }));
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.language, 'en');
  assert.equal(calls.snapshots, 1);
  assert.deepEqual(body.new_items, [{ ref: 'n1', template_id: ids.vehicle, name: 'Dacia Logan' }]);
  assert.deepEqual(body.deadlines, [
    { template_id: ids.vehicle, type_id: ids.insurance, instance_id: ids.clio, deadline_id: ids.clioInsurance,
      new_item_ref: null, end_date: '2027-03-03', confidence: 0.95 },
    { template_id: ids.vehicle, type_id: ids.inspection, instance_id: null, deadline_id: null,
      new_item_ref: 'n1', end_date: '2027-06-05', confidence: 0.9 },
  ]);
  assert.equal(body.tasks[0].title, 'Call the garage');

  // Gemini is told to write in English and sees names and short refs only.
  const sent = calls.geminiBodies[0];
  assert.match(sent.systemInstruction.parts[0].text, /Write every title, note and new item name in English/);
  const prompt = sent.contents[0].parts[0].text;
  assert.match(prompt, /Write in: English/);
  assert.match(prompt, /c1 "Vehicle": t1 "Insurance", t2 "Technical inspection"/);
  assert.match(prompt, /i2 "Dad's car" \(category c1\)/);
  assert.doesNotMatch(prompt, /Home|2027-01-10|[0-9a-f]{8}-[0-9a-f]{4}/);
  assert.deepEqual(sent.generationConfig.responseJsonSchema.required, ['tasks', 'new_items', 'deadlines']);
});

test('without the dashboard, voice still finds tasks', async () => {
  const { handler, calls } = setup({ snapshot: () => Response.json({ message: 'denied' }, { status: 403 }) });
  const body = await (await handler(upload(wav(5)))).json();
  assert.equal(body.tasks.length, 1);
  assert.deepEqual(body.new_items, []);
  assert.deepEqual(body.deadlines, []);
  assert.deepEqual(Object.keys(calls.geminiBodies[0].generationConfig.responseJsonSchema.properties), ['tasks']);
});

test('deadline answers that do not fit the user\'s items are rejected', () => {
  const context = englishContext();
  const today = '2026-12-14';
  const ok = { tasks: [], new_items: [], deadlines: [{ item: 'i2', section: 't1', end_date: '2027-03-03', confidence: 1 }] };
  assert.equal(validateExtraction(ok, context, today).deadlines[0].deadline_id, ids.daciaInsurance);
  const bad = (deadline) => validateExtraction({ ...ok, deadlines: [{ ...ok.deadlines[0], ...deadline }] }, context, today);
  assert.equal(bad({ item: 'i9' }), null, 'unknown item');
  assert.equal(bad({ section: 't9' }), null, 'unknown section');
  assert.equal(bad({ item: 'n1' }), null, 'new item that was not declared');
  assert.equal(bad({ end_date: '2026-12-13' }), null, 'past date');
  assert.equal(bad({ end_date: '2027-02-30' }), null, 'impossible date');
  assert.equal(bad({ end_date: '3 March' }), null, 'not ISO');
  assert.equal(bad({ confidence: 3 }), null);
  assert.equal(validateExtraction({ ...ok, extra: [] }, context, today), null);
  assert.equal(validateExtraction(ok, { categories: [], items: [] }, today), null, 'no items to set');
  // The same section said twice: the last date wins.
  const twice = validateExtraction({ ...ok, deadlines: [ok.deadlines[0], { ...ok.deadlines[0], end_date: '2027-04-01' }] }, context, today);
  assert.deepEqual(twice.deadlines.map((d) => d.end_date), ['2027-04-01']);
});

test('a "new" item that already exists is used instead of creating a duplicate', () => {
  const result = validateExtraction({
    tasks: [],
    new_items: [{ ref: 'n1', category: 'c1', name: 'clio' }],
    deadlines: [{ item: 'n1', section: 't2', end_date: '2027-05-01', confidence: 0.8 }],
  }, englishContext(), '2026-12-14');
  assert.deepEqual(result.new_items, []);
  assert.equal(result.deadlines[0].instance_id, ids.clio);
  assert.equal(result.deadlines[0].deadline_id, ids.clioInspection);
  assert.equal(validateExtraction({
    tasks: [], deadlines: [],
    new_items: [{ ref: 'n1', category: 'c1', name: 'Kangoo' }, { ref: 'n2', category: 'c1', name: 'kangoo' }],
  }, englishContext(), '2026-12-14'), null, 'two new items with one name');
});
