// Pure helpers: ids, tokens, validation, expiry. No Worker-only APIs.

export const ORIGIN = 'https://hunt.highbough.org';
export const APP_STORE_URL = 'https://apps.apple.com/app/id6841965560';
export const APP_ID = '6841965560';
/** Google Play listing. Empty until the Android app is published; Android visitors then see no store button. */
export const PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=org.highbough.stowaway';
export const SPECIES = ['moss', 'ember', 'plum', 'dusk', 'biscuit'];
export const MAX_IMAGE = 2 * 1024 * 1024;
export const MAX_TEASER = 600 * 1024;
export const MAX_META = 2048;
export const MAX_JSON_BODY = 2048;
export const MAX_RESULTS = 100;
export const EVENT_TYPES = ['open', 'start', 'found', 'timeout', 'store', 'pass'];
export const CREATES_PER_DAY = 30;
export const EXPIRY_DAYS = 30;
export const MAX_DIM = 4096;

const ID_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
export const ID_RE = /^[A-Za-z0-9]{8}$/;

/** 'ios', 'android' or 'other' from a User-Agent header (picks the store button). */
export function platformOf(ua) {
  const s = String(ua || '');
  if (/android/i.test(s)) return 'android';
  if (/iphone|ipad|ipod/i.test(s)) return 'ios';
  return 'other';
}

/**
 * The challenge id in a link that arrived damaged: the share text pasted in
 * front of or behind the link ("...photos. https://hunt.highbough.org/c/ID"),
 * punctuation or a slash stuck to the end, or a /photo/ID style path.
 * Returns the id or null. Exact /c/ID links never reach this.
 */
export function rescueId(path) {
  let p = String(path || '');
  try { p = decodeURIComponent(p); } catch { /* keep the raw path */ }
  const all = [...p.matchAll(/(?:^|\/)c\/([A-Za-z0-9]{8})(?![A-Za-z0-9])/g)];
  if (all.length) return all[all.length - 1][1];
  const m = /^\/(?:photos?|hunt|p)\/([A-Za-z0-9]{8})\/?$/.exec(p);
  return m ? m[1] : null;
}

/** 8 chars [A-Za-z0-9] with rejection sampling (248 = 62 * 4). */
export function generateId() {
  let out = '';
  while (out.length < 8) {
    const bytes = crypto.getRandomValues(new Uint8Array(16));
    for (const b of bytes) {
      if (b >= 248) continue;
      out += ID_CHARS[b % 62];
      if (out.length === 8) break;
    }
  }
  return out;
}

function b64url(bytes) {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/** 24 random bytes -> 32 url-safe chars. */
export function generateToken() {
  return b64url(crypto.getRandomValues(new Uint8Array(24)));
}

export async function sha256Hex(text) {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** Constant-time string comparison (length is not secret here: both are hex digests). */
export function safeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string') return false;
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  const n = Math.max(x.length, y.length);
  for (let i = 0; i < n; i++) diff |= (x[i] || 0) ^ (y[i] || 0);
  return diff === 0;
}

export function bearer(request) {
  const h = request.headers.get('Authorization') || '';
  const m = /^Bearer\s+(\S+)$/i.exec(h);
  return m ? m[1] : null;
}

export function isoNoMs(ms) {
  return new Date(ms).toISOString().replace(/\.\d{3}Z$/, 'Z');
}
export function expiresAtFrom(createdMs) {
  return isoNoMs(createdMs + EXPIRY_DAYS * 86400000);
}
export function isExpired(meta, nowMs = Date.now()) {
  const t = Date.parse(meta && meta.expiresAt);
  return !(t > nowMs);
}
export function utcDay(nowMs = Date.now()) {
  return new Date(nowMs).toISOString().slice(0, 10);
}

export function isJpeg(bytes) {
  return bytes.length >= 4 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
}

const CONTROL = /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/g;

/** Returns the cleaned name ('' if empty) or null when invalid. undefined/null -> ''. */
export function cleanName(v) {
  if (v === undefined || v === null) return '';
  if (typeof v !== 'string') return null;
  const s = v.replace(CONTROL, ' ').trim();
  if ([...s].length > 24) return null;
  return s;
}

const isNum = (v) => typeof v === 'number' && Number.isFinite(v);

export const LANGS = ['en', 'de', 'fr', 'es', 'it', 'pt', 'nl', 'pl', 'tr', 'ru', 'ja', 'ko', 'zh-Hans', 'zh-Hant'];

/** Validate the `meta` JSON of a create call. Returns {ok:true, value} or {ok:false}. */
export function validateMeta(m) {
  const bad = { ok: false };
  if (!m || typeof m !== 'object' || Array.isArray(m)) return bad;
  if (!SPECIES.includes(m.species)) return bad;
  const { x, y, radius, width, height } = m;
  if (!Number.isInteger(width) || !Number.isInteger(height)) return bad;
  if (width < 1 || width > MAX_DIM || height < 1 || height > MAX_DIM) return bad;
  if (!isNum(x) || !isNum(y) || !isNum(radius)) return bad;
  if (x < 0 || x > width || y < 0 || y > height) return bad;
  if (radius <= 0 || radius > MAX_DIM) return bad;
  const senderName = cleanName(m.senderName);
  if (senderName === null) return bad;
  let senderSeconds = null;
  if (m.senderSeconds !== undefined && m.senderSeconds !== null) {
    if (!isNum(m.senderSeconds) || m.senderSeconds < 0 || m.senderSeconds > 60) return bad;
    senderSeconds = Math.round(m.senderSeconds * 100) / 100;
  }
  let lang = 'en';
  if (m.lang !== undefined && m.lang !== null) {
    if (typeof m.lang !== 'string' || m.lang.length > 16) return bad;
    lang = m.lang;
  }
  return { ok: true, value: { species: m.species, x, y, radius, width, height, senderName, senderSeconds, lang } };
}

export function validateResult(b) {
  const bad = { ok: false };
  if (!b || typeof b !== 'object' || Array.isArray(b)) return bad;
  const name = cleanName(b.name);
  if (name === null) return bad;
  if (typeof b.found !== 'boolean') return bad;
  let seconds = null;
  if (b.seconds !== undefined && b.seconds !== null) {
    if (!isNum(b.seconds) || b.seconds < 0 || b.seconds > 60) return bad;
    seconds = Math.round(b.seconds * 100) / 100;
  } else if (b.found) return bad;
  if (b.source !== 'web' && b.source !== 'app') return bad;
  return { ok: true, value: { name, found: b.found, seconds, source: b.source } };
}

export const REPORT_REASONS = ['inappropriate', 'not_mine', 'other'];
export function validateReport(b) {
  const bad = { ok: false };
  if (!b || typeof b !== 'object' || Array.isArray(b)) return bad;
  if (!REPORT_REASONS.includes(b.reason)) return bad;
  let note = '';
  if (b.note !== undefined && b.note !== null) {
    if (typeof b.note !== 'string' || [...b.note].length > 300) return bad;
    note = b.note.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, ' ');
  }
  return { ok: true, value: { reason: b.reason, note } };
}

export function json(status, body, headers = {}) {
  return new Response(body === null ? null : JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', ...headers },
  });
}
export const err = (status, code) => json(status, { error: code });
