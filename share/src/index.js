// Stowaway share server: Cloudflare Worker (R2 + KV), plain ES modules.
import {
  ORIGIN, ID_RE, MAX_IMAGE, MAX_TEASER, MAX_META, MAX_JSON_BODY, MAX_RESULTS, CREATES_PER_DAY,
  EVENT_TYPES, platformOf, rescueId, generateId, generateToken, sha256Hex, safeEqual, bearer, expiresAtFrom, isoNoMs, isExpired, utcDay, isJpeg,
  validateMeta, validateResult, validateReport, json, err,
} from './util.js';
import { pickLang } from './i18n.js';
import { LOGO_144, LOGO_180, LOGO_48 } from './logo.js';
import {
  makeNonce, htmlResponse, landingPage, privacyPage, supportPage, challengePage, expiredPage, notFoundPage,
} from './pages.js';

const AASA = { applinks: { details: [{ appIDs: ['R53MF3F498.org.highbough.stowaway'], components: [{ '/': '/c/*' }] }] } };
const MAX_CREATE_BODY = MAX_IMAGE + MAX_TEASER + MAX_META + 16 * 1024;

const LOGOS = { '/logo.png': LOGO_144, '/apple-touch-icon.png': LOGO_180, '/favicon.png': LOGO_48, '/favicon.ico': LOGO_48 };
function servePng(b64) {
  const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
  return new Response(bytes, { headers: { 'content-type': 'image/png', 'cache-control': 'public, max-age=604800' } });
}

const key = (id, name) => `c/${id}/${name}`;

/** Load a challenge. Returns {meta} or {status: 'missing' | 'expired'}. */
export async function loadChallenge(env, id) {
  if (!ID_RE.test(id)) return { status: 'missing' };
  const obj = await env.SHARES.get(key(id, 'meta.json'));
  if (!obj) return { status: 'missing' };
  let meta;
  try { meta = JSON.parse(await obj.text()); } catch { return { status: 'missing' }; }
  if (isExpired(meta)) return { status: 'expired' };
  return { meta };
}

/** Same, but reported challenges count as missing (everyone but the owner). */
async function loadPublic(env, id) {
  const r = await loadChallenge(env, id);
  if (r.meta && r.meta.reported) return { status: 'missing' };
  return r;
}

const gone = (r) => (r.status === 'expired' ? err(410, 'expired') : err(404, 'not_found'));

async function readJsonBody(request) {
  const cl = Number(request.headers.get('content-length') || 0);
  if (cl > MAX_JSON_BODY) return { tooLarge: true };
  let text;
  try { text = await request.text(); } catch { return { bad: true }; }
  if (new TextEncoder().encode(text).length > MAX_JSON_BODY) return { tooLarge: true };
  try { return { value: JSON.parse(text) }; } catch { return { bad: true }; }
}

async function blobBytes(v) {
  return new Uint8Array(await v.arrayBuffer());
}
const isBlob = (v) => v && typeof v === 'object' && typeof v.arrayBuffer === 'function' && typeof v.size === 'number';

// ---------- counters ----------

const JSON_META = { httpMetadata: { contentType: 'application/json' } };

/**
 * Add one to a field of a small JSON object in R2. The write is conditional on
 * the etag we read, so two visitors at once do not lose a count; after a few
 * collisions it gives up (counts are for trends, not billing).
 */
export async function bump(env, objKey, field) {
  try {
    for (let i = 0; i < 4; i++) {
      const obj = await env.SHARES.get(objKey);
      let data = {};
      if (obj) { try { data = JSON.parse(await obj.text()) || {}; } catch { data = {}; } }
      data[field] = (Number(data[field]) || 0) + 1;
      const opts = obj && obj.etag ? { ...JSON_META, onlyIf: { etagMatches: obj.etag } } : JSON_META;
      const done = await env.SHARES.put(objKey, JSON.stringify(data), opts);
      if (done !== null) return true;
    }
  } catch (e) {
    console.error('bump', objKey, field, e && e.message ? e.message : e);
  }
  return false;
}

/** Count an event for the day (all challenges) and, when given, for one challenge. */
async function count(env, type, id) {
  const jobs = [bump(env, `stats/${utcDay()}.json`, type)];
  if (id) jobs.push(bump(env, key(id, 'stats.json'), type));
  await Promise.all(jobs);
}

async function readStats(env, id) {
  const out = Object.fromEntries(EVENT_TYPES.map((k) => [k, 0]));
  const obj = await env.SHARES.get(key(id, 'stats.json'));
  if (!obj) return out;
  try {
    const d = JSON.parse(await obj.text());
    for (const k of EVENT_TYPES) out[k] = Number(d[k]) || 0;
  } catch { /* keep zeros */ }
  return out;
}

async function postEvent(request, env, id) {
  const r = await loadPublic(env, id);
  if (!r.meta) return gone(r);
  const b = await readJsonBody(request);
  if (b.tooLarge) return err(413, 'too_large');
  if (b.bad || !b.value || !EVENT_TYPES.includes(b.value.type)) return err(400, 'bad_request');
  await count(env, b.value.type, id);
  return new Response(null, { status: 204 });
}

// ---------- API ----------

async function createChallenge(request, env) {
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const limitKey = `ip:${ip}:${utcDay()}`;
  const used = parseInt((await env.LIMITS.get(limitKey)) || '0', 10) || 0;
  if (used >= CREATES_PER_DAY) return err(429, 'rate_limited');

  const cl = Number(request.headers.get('content-length') || 0);
  if (cl > MAX_CREATE_BODY) return err(413, 'too_large');
  const ct = request.headers.get('content-type') || '';
  if (!/^multipart\/form-data/i.test(ct)) return err(400, 'bad_request');
  let form;
  try { form = await request.formData(); } catch { return err(400, 'bad_request'); }

  const image = form.get('image'), teaser = form.get('teaser'), metaPart = form.get('meta');
  if (!isBlob(image) || !isBlob(teaser) || metaPart === null || metaPart === undefined) return err(400, 'bad_request');
  if (image.size > MAX_IMAGE || teaser.size > MAX_TEASER) return err(413, 'too_large');
  let metaText;
  if (isBlob(metaPart)) {
    if (metaPart.size > MAX_META) return err(413, 'too_large');
    metaText = await metaPart.text();
  } else metaText = String(metaPart);
  if (new TextEncoder().encode(metaText).length > MAX_META) return err(413, 'too_large');
  if (image.size === 0 || teaser.size === 0) return err(400, 'bad_request');
  if ((image.type && image.type !== 'image/jpeg') || (teaser.type && teaser.type !== 'image/jpeg')) return err(400, 'bad_request');
  const imageBytes = await blobBytes(image), teaserBytes = await blobBytes(teaser);
  if (!isJpeg(imageBytes) || !isJpeg(teaserBytes)) return err(400, 'bad_request');
  let raw;
  try { raw = JSON.parse(metaText); } catch { return err(400, 'bad_request'); }
  const v = validateMeta(raw);
  if (!v.ok) return err(400, 'bad_request');

  let id = null;
  for (let i = 0; i < 5; i++) {
    const cand = generateId();
    if (!(await env.SHARES.get(key(cand, 'meta.json')))) { id = cand; break; }
  }
  if (!id) return err(500, 'internal');

  const ownerToken = generateToken();
  const now = Date.now();
  const meta = {
    id, ...v.value,
    createdAt: isoNoMs(now),
    expiresAt: expiresAtFrom(now),
    ownerHash: await sha256Hex(ownerToken),
    reported: false,
    results: [],
  };
  const jpg = { httpMetadata: { contentType: 'image/jpeg' } };
  await env.SHARES.put(key(id, 'image.jpg'), imageBytes, jpg);
  await env.SHARES.put(key(id, 'teaser.jpg'), teaserBytes, jpg);
  await env.SHARES.put(key(id, 'meta.json'), JSON.stringify(meta), { httpMetadata: { contentType: 'application/json' } });
  await env.LIMITS.put(limitKey, String(used + 1), { expirationTtl: 2 * 86400 });
  await count(env, 'created');
  return json(201, { id, url: `${ORIGIN}/c/${id}`, ownerToken, expiresAt: meta.expiresAt });
}

async function getChallenge(env, id) {
  const r = await loadPublic(env, id);
  if (!r.meta) return gone(r);
  const m = r.meta;
  return json(200, {
    id, imageUrl: `${ORIGIN}/c/${id}/image.jpg`, species: m.species, x: m.x, y: m.y, radius: m.radius,
    width: m.width, height: m.height, senderName: m.senderName || '', senderSeconds: m.senderSeconds ?? null,
    expiresAt: m.expiresAt,
  });
}

async function postResult(request, env, id) {
  const r = await loadPublic(env, id);
  if (!r.meta) return gone(r);
  const b = await readJsonBody(request);
  if (b.tooLarge) return err(413, 'too_large');
  if (b.bad) return err(400, 'bad_request');
  const v = validateResult(b.value);
  if (!v.ok) return err(400, 'bad_request');
  const meta = r.meta;
  if (meta.results.length < MAX_RESULTS) {
    meta.results.push({ ...v.value, at: isoNoMs(Date.now()) });
    await env.SHARES.put(key(id, 'meta.json'), JSON.stringify(meta), { httpMetadata: { contentType: 'application/json' } });
  }
  return new Response(null, { status: 204 });
}

/** Owner auth against a loaded challenge. */
async function ownerOk(request, meta) {
  const tok = bearer(request);
  if (!tok) return false;
  return safeEqual(await sha256Hex(tok), meta.ownerHash);
}

async function ownerResults(request, env, id) {
  const r = await loadChallenge(env, id);
  if (!r.meta) return err(404, 'not_found');
  if (!(await ownerOk(request, r.meta))) return err(401, 'unauthorized');
  return json(200, {
    results: r.meta.results.map((x) => ({ name: x.name || '', found: x.found, seconds: x.seconds, source: x.source, at: x.at })),
    reported: !!r.meta.reported,
    stats: await readStats(env, id),
    expiresAt: r.meta.expiresAt,
  });
}

async function deleteChallenge(request, env, id) {
  const r = await loadChallenge(env, id);
  if (!r.meta) return err(404, 'not_found');
  if (!(await ownerOk(request, r.meta))) return err(401, 'unauthorized');
  await env.SHARES.delete([key(id, 'image.jpg'), key(id, 'teaser.jpg'), key(id, 'meta.json'), key(id, 'stats.json')]);
  return new Response(null, { status: 204 });
}

async function reportChallenge(request, env, id) {
  const r = await loadPublic(env, id);
  if (!r.meta) return gone(r);
  const b = await readJsonBody(request);
  if (b.tooLarge) return err(413, 'too_large');
  if (b.bad) return err(400, 'bad_request');
  const v = validateReport(b.value);
  if (!v.ok) return err(400, 'bad_request');
  const now = Date.now();
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  await env.SHARES.put(`reports/${id}/${now}.json`, JSON.stringify({ id, ...v.value, at: isoNoMs(now) }));
  r.meta.reported = true;
  await env.SHARES.put(key(id, 'meta.json'), JSON.stringify(r.meta), { httpMetadata: { contentType: 'application/json' } });
  return new Response(null, { status: 204 });
}

async function serveJpeg(env, id, name) {
  const r = await loadPublic(env, id);
  if (!r.meta) return gone(r);
  const obj = await env.SHARES.get(key(id, name));
  if (!obj) return err(404, 'not_found');
  return new Response(await obj.arrayBuffer(), {
    status: 200,
    headers: { 'content-type': 'image/jpeg', 'cache-control': 'public, max-age=86400', 'x-content-type-options': 'nosniff' },
  });
}

// ---------- pages ----------

async function challengePageResponse(request, env, id) {
  const nonce = makeNonce();
  const platform = platformOf(request.headers.get('User-Agent'));
  const accept = request.headers.get('Accept-Language');
  const r = await loadPublic(env, id);
  if (!r.meta) {
    const lang = pickLang(accept, 'en');
    return r.status === 'expired'
      ? htmlResponse(410, expiredPage(lang, nonce, platform), nonce)
      : htmlResponse(404, notFoundPage(lang, nonce, platform), nonce);
  }
  const lang = pickLang(accept, r.meta.lang);
  return htmlResponse(200, challengePage(lang, r.meta, id, nonce, platform), nonce);
}

function simplePage(request, build, status = 200) {
  const nonce = makeNonce();
  const lang = pickLang(request.headers.get('Accept-Language'), 'en');
  return htmlResponse(status, build(lang, nonce, platformOf(request.headers.get('User-Agent'))), nonce);
}

// ---------- router ----------

const methodNotAllowed = (allow) => json(405, { error: 'method_not_allowed' }, { allow });

export async function handle(request, env) {
  const url = new URL(request.url);
  const path = url.pathname;
  const method = request.method === 'HEAD' ? 'GET' : request.method;
  let m;

  if (path === '/api/challenges') {
    return method === 'POST' ? createChallenge(request, env) : methodNotAllowed('POST');
  }
  if ((m = /^\/api\/challenges\/([^/]+)$/.exec(path))) {
    if (method === 'GET') return getChallenge(env, m[1]);
    if (method === 'DELETE') return deleteChallenge(request, env, m[1]);
    return methodNotAllowed('GET, DELETE');
  }
  if ((m = /^\/api\/challenges\/([^/]+)\/results$/.exec(path))) {
    if (method === 'POST') return postResult(request, env, m[1]);
    if (method === 'GET') return ownerResults(request, env, m[1]);
    return methodNotAllowed('GET, POST');
  }
  if ((m = /^\/api\/challenges\/([^/]+)\/event$/.exec(path))) {
    return method === 'POST' ? postEvent(request, env, m[1]) : methodNotAllowed('POST');
  }
  if ((m = /^\/api\/challenges\/([^/]+)\/report$/.exec(path))) {
    return method === 'POST' ? reportChallenge(request, env, m[1]) : methodNotAllowed('POST');
  }
  if (LOGOS[path]) return method === 'GET' ? servePng(LOGOS[path]) : methodNotAllowed('GET');
  if (path === '/.well-known/apple-app-site-association') {
    if (method !== 'GET') return methodNotAllowed('GET');
    return new Response(JSON.stringify(AASA), {
      headers: { 'content-type': 'application/json', 'cache-control': 'public, max-age=3600' },
    });
  }
  if ((m = /^\/c\/([^/]+)\/(image|teaser)\.jpg$/.exec(path))) {
    return method === 'GET' ? serveJpeg(env, m[1], `${m[2]}.jpg`) : methodNotAllowed('GET');
  }
  if ((m = /^\/c\/([A-Za-z0-9]{8})$/.exec(path))) {
    return method === 'GET' ? challengePageResponse(request, env, m[1]) : methodNotAllowed('GET');
  }
  // Damaged links (share text glued to the link, trailing punctuation, /photo/ID): send them to the real page.
  if (method === 'GET' && !path.startsWith('/api/') && (m = rescueId(path))) {
    return new Response(null, { status: 302, headers: { location: '/c/' + m, 'cache-control': 'no-store' } });
  }
  if (path === '/') return method === 'GET' ? simplePage(request, landingPage) : methodNotAllowed('GET');
  if (path === '/support') return method === 'GET' ? simplePage(request, supportPage) : methodNotAllowed('GET');
  if (path === '/privacy') return method === 'GET' ? simplePage(request, privacyPage) : methodNotAllowed('GET');

  if (path.startsWith('/api/')) return err(404, 'not_found');
  return simplePage(request, notFoundPage, 404);
}

export default {
  async fetch(request, env) {
    try {
      return await handle(request, env);
    } catch (e) {
      console.error('unhandled', e && e.stack ? e.stack : e);
      return err(500, 'internal');
    }
  },
};
