// Recognises the audio formats phones and browsers record, and measures their
// duration from the file itself, so the server never trusts a duration sent by
// the app. Anything it cannot recognise or measure is rejected before the
// speech provider is called.

export type AudioFormat = 'wav' | 'mp4' | 'mp3' | 'ogg' | 'webm';
export type AudioInfo = { format: AudioFormat; mimeType: string; seconds: number };

const declaredTypes: Record<string, AudioFormat> = {
  'audio/wav': 'wav',
  'audio/wave': 'wav',
  'audio/x-wav': 'wav',
  'audio/vnd.wave': 'wav',
  'audio/mp4': 'mp4',
  'audio/m4a': 'mp4',
  'audio/x-m4a': 'mp4',
  'audio/aac': 'mp4',
  'video/mp4': 'mp4',
  'audio/mpeg': 'mp3',
  'audio/mp3': 'mp3',
  'audio/ogg': 'ogg',
  'audio/opus': 'ogg',
  'audio/webm': 'webm',
  'video/webm': 'webm',
};

const providerTypes: Record<AudioFormat, string> = {
  wav: 'audio/wav',
  mp4: 'audio/mp4',
  mp3: 'audio/mpeg',
  ogg: 'audio/ogg',
  webm: 'audio/webm',
};

/** The format named by a Content-Type header, or null when not allowed. */
export function declaredFormat(contentType: string | null): AudioFormat | null {
  const base = (contentType ?? '').split(';')[0].trim().toLowerCase();
  return declaredTypes[base] ?? null;
}

function ascii(bytes: Uint8Array, offset: number, length: number): string {
  if (offset < 0 || offset + length > bytes.length) return '';
  return String.fromCharCode(...bytes.subarray(offset, offset + length));
}

export function sniffFormat(bytes: Uint8Array): AudioFormat | null {
  if (ascii(bytes, 0, 4) === 'RIFF' && ascii(bytes, 8, 4) === 'WAVE') return 'wav';
  if (ascii(bytes, 4, 4) === 'ftyp') return 'mp4';
  if (ascii(bytes, 0, 4) === 'OggS') return 'ogg';
  if (bytes.length >= 4 && bytes[0] === 0x1a && bytes[1] === 0x45 && bytes[2] === 0xdf && bytes[3] === 0xa3) {
    return 'webm';
  }
  if (ascii(bytes, 0, 3) === 'ID3') return 'mp3';
  if (bytes.length >= 2 && bytes[0] === 0xff && (bytes[1] & 0xe0) === 0xe0) return 'mp3';
  return null;
}

function view(bytes: Uint8Array): DataView {
  return new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
}

function wavSeconds(bytes: Uint8Array): number | null {
  const data = view(bytes);
  let offset = 12;
  let byteRate = 0;
  while (offset + 8 <= bytes.length) {
    const id = ascii(bytes, offset, 4);
    const size = data.getUint32(offset + 4, true);
    if (id === 'fmt ' && offset + 16 <= bytes.length) {
      byteRate = data.getUint32(offset + 16, true);
    } else if (id === 'data') {
      if (!byteRate) return null;
      // Streaming writers leave the size at 0 or 0xffffffff: use the bytes we have.
      const available = bytes.length - offset - 8;
      const length = size === 0 || size === 0xffffffff || size > available ? available : size;
      return length / byteRate;
    }
    offset += 8 + size + (size % 2);
  }
  return null;
}

type Box = { type: string; start: number; end: number; body: number };

function boxes(bytes: Uint8Array, start: number, end: number): Box[] {
  const data = view(bytes);
  const found: Box[] = [];
  let offset = start;
  while (offset + 8 <= end) {
    let size = data.getUint32(offset);
    const type = ascii(bytes, offset + 4, 4);
    let body = offset + 8;
    if (size === 1) {
      if (offset + 16 > end) break;
      size = Number(data.getBigUint64(offset + 8));
      body = offset + 16;
    } else if (size === 0) {
      size = end - offset;
    }
    if (size < body - offset || offset + size > end) break;
    found.push({ type, start: offset, end: offset + size, body });
    offset += size;
  }
  return found;
}

function child(bytes: Uint8Array, parent: Box | undefined, type: string): Box | undefined {
  return parent ? boxes(bytes, parent.body, parent.end).find((box) => box.type === type) : undefined;
}

function mp4Seconds(bytes: Uint8Array): number | null {
  const data = view(bytes);
  const top = boxes(bytes, 0, bytes.length);
  const moov = top.find((box) => box.type === 'moov');
  const mvhd = child(bytes, moov, 'mvhd');
  let timescale = 0;
  if (mvhd) {
    const version = bytes[mvhd.body];
    timescale = data.getUint32(mvhd.body + (version === 1 ? 20 : 12));
    const duration = version === 1
      ? Number(data.getBigUint64(mvhd.body + 24))
      : data.getUint32(mvhd.body + 16);
    if (timescale && duration && duration !== 0xffffffff) return duration / timescale;
    const mehd = child(bytes, child(bytes, moov, 'mvex'), 'mehd');
    if (mehd && timescale) {
      const fragment = bytes[mehd.body] === 1
        ? Number(data.getBigUint64(mehd.body + 4))
        : data.getUint32(mehd.body + 4);
      if (fragment) return fragment / timescale;
    }
  }

  // Fragmented recordings (some browsers) carry no total: add up the samples.
  const trak = moov ? boxes(bytes, moov.body, moov.end).find((box) => box.type === 'trak') : undefined;
  const mdhd = child(bytes, child(bytes, trak, 'mdia'), 'mdhd');
  if (!mdhd) return null;
  const mediaScale = data.getUint32(mdhd.body + (bytes[mdhd.body] === 1 ? 20 : 12));
  const trex = child(bytes, child(bytes, moov, 'mvex'), 'trex');
  const trexDuration = trex ? data.getUint32(trex.body + 12) : 0;
  if (!mediaScale) return null;
  let total = 0;
  for (const moof of top.filter((box) => box.type === 'moof')) {
    for (const traf of boxes(bytes, moof.body, moof.end).filter((box) => box.type === 'traf')) {
      const tfhd = child(bytes, traf, 'tfhd');
      let defaultDuration = trexDuration;
      if (tfhd) {
        const flags = data.getUint32(tfhd.body) & 0xffffff;
        let field = tfhd.body + 8;
        if (flags & 0x1) field += 8;
        if (flags & 0x2) field += 4;
        if (flags & 0x8) defaultDuration = data.getUint32(field);
      }
      for (const trun of boxes(bytes, traf.body, traf.end).filter((box) => box.type === 'trun')) {
        const flags = data.getUint32(trun.body) & 0xffffff;
        const count = data.getUint32(trun.body + 4);
        let field = trun.body + 8;
        if (flags & 0x1) field += 4;
        if (flags & 0x4) field += 4;
        const perSample = ['0x100', '0x200', '0x400', '0x800']
          .reduce((size, flag) => size + (flags & Number(flag) ? 4 : 0), 0);
        if (!(flags & 0x100)) {
          total += count * defaultDuration;
          continue;
        }
        for (let index = 0; index < count && field + 4 <= trun.end; index++) {
          total += data.getUint32(field);
          field += perSample;
        }
      }
    }
  }
  return total ? total / mediaScale : null;
}

const mp3Bitrates = [
  // MPEG-1 layer III, MPEG-2/2.5 layer III (kbit/s)
  [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0],
  [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0],
];
const mp3Rates = [
  [11025, 12000, 8000], // MPEG 2.5
  [0, 0, 0],
  [22050, 24000, 16000], // MPEG 2
  [44100, 48000, 32000], // MPEG 1
];

function mp3Seconds(bytes: Uint8Array): number | null {
  let offset = 0;
  if (ascii(bytes, 0, 3) === 'ID3' && bytes.length >= 10) {
    const size = ((bytes[6] & 0x7f) << 21) | ((bytes[7] & 0x7f) << 14) | ((bytes[8] & 0x7f) << 7) | (bytes[9] & 0x7f);
    offset = 10 + size + (bytes[5] & 0x10 ? 10 : 0);
  }
  let seconds = 0;
  let frames = 0;
  while (offset + 4 <= bytes.length) {
    if (bytes[offset] !== 0xff || (bytes[offset + 1] & 0xe0) !== 0xe0) {
      if (frames > 0) break; // trailing tag or junk after the audio
      offset++;
      if (offset > 65536) return null;
      continue;
    }
    const version = (bytes[offset + 1] >> 3) & 0x3;
    const layer = (bytes[offset + 1] >> 1) & 0x3;
    const bitrateIndex = bytes[offset + 2] >> 4;
    const rateIndex = (bytes[offset + 2] >> 2) & 0x3;
    const padding = (bytes[offset + 2] >> 1) & 0x1;
    if (version === 1 || layer !== 1 || rateIndex === 3) return frames ? seconds : null;
    const bitrate = mp3Bitrates[version === 3 ? 0 : 1][bitrateIndex] * 1000;
    const rate = mp3Rates[version][rateIndex];
    if (!bitrate || !rate) return frames ? seconds : null;
    const samples = version === 3 ? 1152 : 576;
    const length = Math.floor((samples / 8) * bitrate / rate) + padding;
    seconds += samples / rate;
    frames++;
    offset += length;
  }
  return frames ? seconds : null;
}

function oggSeconds(bytes: Uint8Array): number | null {
  const data = view(bytes);
  let rate = 0;
  let preSkip = 0;
  // The first page holds the codec header.
  const segments = bytes[26];
  const bodyStart = 27 + segments;
  if (ascii(bytes, bodyStart, 8) === 'OpusHead') {
    rate = 48000;
    preSkip = data.getUint16(bodyStart + 10, true);
  } else if (ascii(bytes, bodyStart + 1, 6) === 'vorbis') {
    rate = data.getUint32(bodyStart + 12, true);
  }
  if (!rate) return null;
  // The last page's granule position is the total number of samples.
  for (let offset = bytes.length - 27; offset >= 0; offset--) {
    if (bytes[offset] === 0x4f && ascii(bytes, offset, 4) === 'OggS') {
      const granule = Number(data.getBigInt64(offset + 6, true));
      if (granule < 0) continue;
      return Math.max(granule - preSkip, 0) / rate;
    }
  }
  return null;
}

// EBML (WebM). Browsers often leave the Duration out of recordings, so the
// last block's timestamp is used when it is missing.
function vint(bytes: Uint8Array, offset: number, keepMarker: boolean): { value: number; length: number; unknown: boolean } | null {
  const first = bytes[offset];
  if (first === undefined || first === 0) return null;
  let length = 1;
  while (!(first & (0x80 >> (length - 1)))) length++;
  if (length > 8 || offset + length > bytes.length) return null;
  let value = keepMarker ? first : first & (0xff >> length);
  let allOnes = value === (0xff >> length);
  for (let index = 1; index < length; index++) {
    value = value * 256 + bytes[offset + index];
    if (bytes[offset + index] !== 0xff) allOnes = false;
  }
  return { value, length, unknown: !keepMarker && allOnes };
}

function readUnsigned(bytes: Uint8Array, offset: number, length: number): number {
  let value = 0;
  for (let index = 0; index < length; index++) value = value * 256 + bytes[offset + index];
  return value;
}

function webmSeconds(bytes: Uint8Array): number | null {
  const data = view(bytes);
  let scale = 1_000_000;
  let declared: number | null = null;
  let lastTime = -1;
  let clusterTime = 0;
  const containers = new Set([0x18538067, 0x1549a966, 0x1f43b675, 0xa0]); // Segment, Info, Cluster, BlockGroup
  let offset = 0;
  while (offset < bytes.length) {
    const id = vint(bytes, offset, true);
    if (!id) break;
    const size = vint(bytes, offset + id.length, false);
    if (!size) break;
    const body = offset + id.length + size.length;
    if (containers.has(id.value)) {
      offset = body; // descend
      continue;
    }
    const end = size.unknown ? bytes.length : body + size.value;
    if (end > bytes.length && id.value !== 0xa3 && id.value !== 0xa1) break;
    if (id.value === 0x2ad7b1) scale = readUnsigned(bytes, body, size.value);
    else if (id.value === 0x4489) {
      declared = size.value === 4 ? data.getFloat32(body) : size.value === 8 ? data.getFloat64(body) : null;
    } else if (id.value === 0xe7) clusterTime = readUnsigned(bytes, body, size.value);
    else if (id.value === 0xa3 || id.value === 0xa1) {
      const track = vint(bytes, body, false);
      if (track && body + track.length + 2 <= bytes.length) {
        const relative = data.getInt16(body + track.length);
        lastTime = Math.max(lastTime, clusterTime + relative);
      }
    }
    offset = end;
  }
  if (declared && declared > 0) return (declared * scale) / 1e9;
  // The last block starts at lastTime; it holds at most a few tens of ms more.
  if (lastTime >= 0) return (lastTime * scale) / 1e9 + 0.06;
  return null;
}

/**
 * Checks the declared type against the file's own signature and measures the
 * duration. Returns null for anything unrecognised or unmeasurable.
 */
export function inspectAudio(bytes: Uint8Array, contentType: string | null): AudioInfo | null {
  const declared = declaredFormat(contentType);
  const actual = sniffFormat(bytes);
  if (!declared || !actual || declared !== actual) return null;
  let seconds: number | null;
  try {
    seconds = {
      wav: wavSeconds,
      mp4: mp4Seconds,
      mp3: mp3Seconds,
      ogg: oggSeconds,
      webm: webmSeconds,
    }[actual](bytes);
  } catch {
    seconds = null;
  }
  if (seconds === null || !Number.isFinite(seconds) || seconds <= 0) return null;
  return { format: actual, mimeType: providerTypes[actual], seconds };
}
