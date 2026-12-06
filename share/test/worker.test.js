import test from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/index.js';

function fakeR2() {
  const m = new Map();
  let n = 0;
  const tags = new Map();
  const wrap = (v, k) => ({
    body: v,
    etag: tags.get(k),
    async arrayBuffer() { return v.slice().buffer; },
    async text() { return new TextDecoder().decode(v); },
    async json() { return JSON.parse(new TextDecoder().decode(v)); },
  });
  return {
    m,
    async get(k) { return m.has(k) ? wrap(m.get(k), k) : null; },
    async put(k, v, o) {
      if (o && o.onlyIf && o.onlyIf.etagMatches !== tags.get(k)) return null;
      tags.set(k, 'e' + ++n);
      m.set(k, typeof v === 'string' ? new TextEncoder().encode(v) : new Uint8Array(v));
      return { key: k };
    },
    async delete(k) { for (const x of [].concat(k)) m.delete(x); },
    async list({ prefix = '' } = {}) { return { objects: [...m.keys()].filter((x) => x.startsWith(prefix)).map((key) => ({ key })) }; },
  };
}
function fakeKV() {
  const m = new Map();
  return { m, async get(k) { return m.has(k) ? m.get(k).v : null; }, async put(k, v, o) { m.set(k, { v, o }); }, async delete(k) { m.delete(k); } };
}
const newEnv = () => ({ SHARES: fakeR2(), LIMITS: fakeKV() });

const jpeg = (n = 64) => { const b = new Uint8Array(n); b[0] = 0xff; b[1] = 0xd8; b[2] = 0xff; return b; };
const meta = { species: 'plum', x: 812.5, y: 401, radius: 54, width: 1280, height: 960, senderName: 'Freddie', senderSeconds: 6.2, lang: 'de' };
const O = 'https://hunt.highbough.org';

function form({ image = jpeg(), teaser = jpeg(), m = meta, metaRaw } = {}) {
  const f = new FormData();
  if (image) f.set('image', new Blob([image], { type: 'image/jpeg' }), 'image.jpg');
  if (teaser) f.set('teaser', new Blob([teaser], { type: 'image/jpeg' }), 'teaser.jpg');
  if (m || metaRaw) f.set('meta', new Blob([metaRaw ?? JSON.stringify(m)], { type: 'application/json' }), 'meta.json');
  return f;
}
const call = (env, path, init = {}) => worker.fetch(new Request(O + path, init), env);
const create = (env, f, ip = '1.2.3.4') => call(env, '/api/challenges', { method: 'POST', body: f, headers: { 'CF-Connecting-IP': ip } });
const auth = (t) => ({ Authorization: `Bearer ${t}` });
const jsonPost = (env, path, body) => call(env, path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });

test('create -> get -> page -> result -> owner results -> report hides -> delete', async () => {
  const env = newEnv();
  const r = await create(env, form());
  assert.equal(r.status, 201);
  const c = await r.json();
  assert.match(c.id, /^[A-Za-z0-9]{8}$/);
  assert.equal(c.url, `${O}/c/${c.id}`);
  assert.ok(c.ownerToken.length >= 32);
  assert.match(c.expiresAt, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);

  // only the hash of the token is stored
  const stored = new TextDecoder().decode(env.SHARES.m.get(`c/${c.id}/meta.json`));
  assert.ok(!stored.includes(c.ownerToken));
  assert.ok(env.SHARES.m.has(`c/${c.id}/image.jpg`) && env.SHARES.m.has(`c/${c.id}/teaser.jpg`));
  assert.ok([...env.LIMITS.m.keys()][0].startsWith('ip:1.2.3.4:'));
  assert.equal([...env.LIMITS.m.values()][0].o.expirationTtl, 172800);

  // public get
  const g = await call(env, `/api/challenges/${c.id}`);
  assert.equal(g.status, 200);
  const gj = await g.json();
  assert.deepEqual(gj, {
    id: c.id, imageUrl: `${O}/c/${c.id}/image.jpg`, species: 'plum', x: 812.5, y: 401, radius: 54,
    width: 1280, height: 960, senderName: 'Freddie', senderSeconds: 6.2, expiresAt: c.expiresAt,
  });

  // image + teaser + page
  const img = await call(env, `/c/${c.id}/image.jpg`);
  assert.equal(img.status, 200);
  assert.equal(img.headers.get('content-type'), 'image/jpeg');
  assert.equal(img.headers.get('cache-control'), 'public, max-age=86400');
  assert.equal((await call(env, `/c/${c.id}/teaser.jpg`)).status, 200);
  const page = await call(env, `/c/${c.id}`, { headers: { 'Accept-Language': 'fr-FR,fr;q=0.9' } });
  assert.equal(page.status, 200);
  const html = await page.text();
  assert.match(html, /<html lang="fr">/);
  assert.ok(html.includes('Prune'));
  const csp = page.headers.get('content-security-policy');
  const nonce = /nonce-([^']+)/.exec(csp)[1];
  assert.ok(html.includes(`<script nonce="${nonce}">`));
  assert.equal(page.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(page.headers.get('referrer-policy'), 'strict-origin-when-cross-origin');
  // no Accept-Language -> challenge language
  assert.match(await (await call(env, `/c/${c.id}`)).text(), /<html lang="de">/);

  // friend result
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/results`, { name: 'Emma', found: true, seconds: 4.8, source: 'web' })).status, 204);
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/results`, { found: false, seconds: 30, source: 'app' })).status, 204);
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/results`, { found: 'x', source: 'app' })).status, 400);

  // owner results
  assert.equal((await call(env, `/api/challenges/${c.id}/results`)).status, 401);
  assert.equal((await call(env, `/api/challenges/${c.id}/results`, { headers: auth('wrong') })).status, 401);
  const rr = await call(env, `/api/challenges/${c.id}/results`, { headers: auth(c.ownerToken) });
  assert.equal(rr.status, 200);
  const rj = await rr.json();
  assert.equal(rj.reported, false);
  assert.equal(rj.expiresAt, c.expiresAt);
  assert.equal(rj.results.length, 2);
  assert.equal(rj.results[0].name, 'Emma');
  assert.equal(rj.results[0].source, 'web');
  assert.match(rj.results[0].at, /Z$/);

  // report hides it
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/report`, { reason: 'bogus' })).status, 400);
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/report`, { reason: 'inappropriate', note: 'bad' })).status, 204);
  assert.ok([...env.SHARES.m.keys()].some((k) => k.startsWith(`reports/${c.id}/`)));
  assert.equal((await call(env, `/api/challenges/${c.id}`)).status, 404);
  assert.equal((await call(env, `/c/${c.id}`)).status, 404);
  assert.equal((await call(env, `/c/${c.id}/image.jpg`)).status, 404);
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/results`, { found: true, seconds: 1, source: 'web' })).status, 404);
  const hidden = await call(env, `/api/challenges/${c.id}/results`, { headers: auth(c.ownerToken) });
  assert.equal(hidden.status, 200);
  assert.equal((await hidden.json()).reported, true);

  // delete
  assert.equal((await call(env, `/api/challenges/${c.id}`, { method: 'DELETE' })).status, 401);
  assert.equal((await call(env, `/api/challenges/${c.id}`, { method: 'DELETE', headers: auth('nope') })).status, 401);
  assert.equal((await call(env, `/api/challenges/${c.id}`, { method: 'DELETE', headers: auth(c.ownerToken) })).status, 204);
  assert.ok(![...env.SHARES.m.keys()].some((k) => k.startsWith(`c/${c.id}/`)));
  assert.equal((await call(env, `/api/challenges/${c.id}/results`, { headers: auth(c.ownerToken) })).status, 404);
  assert.equal((await call(env, `/api/challenges/${c.id}`, { method: 'DELETE', headers: auth(c.ownerToken) })).status, 404);
});

test('expiry: 410 on public reads, owner gets 404', async () => {
  const env = newEnv();
  const c = await (await create(env, form())).json();
  const k = `c/${c.id}/meta.json`;
  const mj = JSON.parse(new TextDecoder().decode(env.SHARES.m.get(k)));
  mj.expiresAt = '2020-01-01T00:00:00Z';
  await env.SHARES.put(k, JSON.stringify(mj));
  assert.equal((await call(env, `/api/challenges/${c.id}`)).status, 410);
  assert.equal((await call(env, `/c/${c.id}/image.jpg`)).status, 410);
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/results`, { found: true, seconds: 1, source: 'web' })).status, 410);
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/report`, { reason: 'other' })).status, 410);
  const page = await call(env, `/c/${c.id}`, { headers: { 'Accept-Language': 'es' } });
  assert.equal(page.status, 410);
  assert.match(await page.text(), /caducado/);
  assert.equal((await call(env, `/api/challenges/${c.id}/results`, { headers: auth(c.ownerToken) })).status, 404);
});

test('create validation', async () => {
  const env = newEnv();
  const status = async (f) => (await create(env, f)).status;
  assert.equal(await status(form({ image: null })), 400);
  assert.equal(await status(form({ teaser: null })), 400);
  assert.equal(await status(form({ m: null })), 400);
  assert.equal(await status(form({ metaRaw: '{nope' })), 400);
  assert.equal(await status(form({ m: { ...meta, species: 'cat' } })), 400);
  assert.equal(await status(form({ image: new Uint8Array([1, 2, 3, 4]) })), 400);
  assert.equal(await status(form({ teaser: new Uint8Array([0x89, 0x50, 0x4e, 0x47]) })), 400);
  assert.equal(await status(form({ image: jpeg(2 * 1024 * 1024 + 1) })), 413);
  assert.equal(await status(form({ teaser: jpeg(600 * 1024 + 1) })), 413);
  assert.equal(await status(form({ metaRaw: JSON.stringify({ ...meta, senderName: 'x' }) + ' '.repeat(2100) })), 413);
  assert.equal(await status(form({ image: jpeg(2 * 1024 * 1024), teaser: jpeg(600 * 1024) })), 201);
  const notMultipart = await create(env, null);
  assert.equal(notMultipart.status, 400);
  assert.deepEqual(await (await create(env, form({ image: null }))).json(), { error: 'bad_request' });
  // nothing stored for failed creates
  assert.equal([...env.SHARES.m.keys()].filter((k) => k.endsWith('meta.json')).length, 1);
});

test('rate limit: 30 creates per IP per day, other IPs unaffected', async () => {
  const env = newEnv();
  for (let i = 0; i < 30; i++) assert.equal((await create(env, form(), '9.9.9.9')).status, 201);
  const r = await create(env, form(), '9.9.9.9');
  assert.equal(r.status, 429);
  assert.deepEqual(await r.json(), { error: 'rate_limited' });
  assert.equal((await create(env, form(), '8.8.8.8')).status, 201);
});

test('results capped at 100 silently', async () => {
  const env = newEnv();
  const c = await (await create(env, form())).json();
  for (let i = 0; i < 103; i++) {
    assert.equal((await jsonPost(env, `/api/challenges/${c.id}/results`, { found: true, seconds: 1, source: 'web' })).status, 204);
  }
  const rj = await (await call(env, `/api/challenges/${c.id}/results`, { headers: auth(c.ownerToken) })).json();
  assert.equal(rj.results.length, 100);
});

test('static routes and errors', async () => {
  const env = newEnv();
  const a = await call(env, '/.well-known/apple-app-site-association');
  assert.equal(a.status, 200);
  assert.equal(a.headers.get('content-type'), 'application/json');
  assert.deepEqual(await a.json(), { applinks: { details: [{ appIDs: ['R53MF3F498.org.highbough.stowaway'], components: [{ '/': '/c/*' }] }] } });
  assert.equal((await call(env, '/')).status, 200);
  const p = await call(env, '/privacy', { headers: { 'Accept-Language': 'ja' } });
  assert.match(await p.text(), /<html lang="ja">/);
  const s = await call(env, '/support', { headers: { 'Accept-Language': 'de' } });
  assert.equal(s.status, 200);
  assert.match(await s.text(), /support@highbough\.org/);
  assert.equal((await call(env, '/c/short')).status, 404);
  assert.equal((await call(env, '/c/abcdefgh')).status, 404);
  assert.equal((await call(env, '/api/challenges/abcdefgh')).status, 404);
  assert.deepEqual(await (await call(env, '/api/challenges/abcdefgh')).json(), { error: 'not_found' });
  assert.equal((await call(env, '/api/challenges')).status, 405);
  assert.equal((await call(env, '/nothing')).status, 404);
});

test('result and report bodies: size and json errors', async () => {
  const env = newEnv();
  const c = await (await create(env, form())).json();
  const bad = await call(env, `/api/challenges/${c.id}/results`, { method: 'POST', body: '{oops' });
  assert.equal(bad.status, 400);
  const big = await call(env, `/api/challenges/${c.id}/report`, { method: 'POST', body: JSON.stringify({ reason: 'other', note: 'x'.repeat(3000) }) });
  assert.equal(big.status, 413);
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/report`, { reason: 'other', note: 'y'.repeat(301) })).status, 400);
});

test('events: counted per challenge and per day, shown to the owner, removed on delete', async () => {
  const env = newEnv();
  const c = await (await create(env, form())).json();
  for (const type of ['open', 'open', 'start', 'found', 'store']) {
    assert.equal((await jsonPost(env, `/api/challenges/${c.id}/event`, { type })).status, 204);
  }
  assert.equal((await jsonPost(env, `/api/challenges/${c.id}/event`, { type: 'nope' })).status, 400);
  assert.equal((await jsonPost(env, '/api/challenges/AAAAAAAA/event', { type: 'open' })).status, 404);
  assert.equal((await call(env, `/api/challenges/${c.id}/event`)).status, 405);

  const own = await (await call(env, `/api/challenges/${c.id}/results`, { headers: auth(c.ownerToken) })).json();
  assert.deepEqual(own.stats, { open: 2, start: 1, found: 1, timeout: 0, store: 1, pass: 0 });

  const dayKey = [...env.SHARES.m.keys()].find((k) => k.startsWith('stats/'));
  const day = JSON.parse(new TextDecoder().decode(env.SHARES.m.get(dayKey)));
  assert.deepEqual(day, { created: 1, open: 2, start: 1, found: 1, store: 1 });

  assert.equal((await call(env, `/api/challenges/${c.id}`, { method: 'DELETE', headers: auth(c.ownerToken) })).status, 204);
  assert.ok(!env.SHARES.m.has(`c/${c.id}/stats.json`));
});

test('bump: retries when another write lands first', async () => {
  const { bump } = await import('../src/index.js');
  const env = newEnv();
  await bump(env, 'stats/x.json', 'open');
  let n = 0;
  const realPut = env.SHARES.put.bind(env.SHARES);
  env.SHARES.put = async (k, v, o) => (o && o.onlyIf && n++ === 0 ? null : realPut(k, v, o));
  assert.equal(await bump(env, 'stats/x.json', 'open'), true);
  assert.equal(n, 2);
  assert.deepEqual(JSON.parse(new TextDecoder().decode(env.SHARES.m.get('stats/x.json'))), { open: 2 });
});

test('page: hide-one-back button, place data without names', async () => {
  const env = newEnv();
  const c = await (await create(env, form())).json();
  await jsonPost(env, `/api/challenges/${c.id}/results`, { name: 'Emma', found: true, seconds: 4.8, source: 'web' });
  await jsonPost(env, `/api/challenges/${c.id}/results`, { found: false, seconds: 30, source: 'web' });
  const html = await (await call(env, `/c/${c.id}`, { headers: { 'Accept-Language': 'en' } })).text();
  assert.match(html, /id="storeBtn"[^>]*>Hide one for Freddie</);
  assert.match(html, /"times":\[4\.8,6\.2\],"played":3/);
  assert.ok(!html.includes('Emma'));
});

test('links: the plain /c/ID form is served, damaged and /photo forms redirect to it', async () => {
  const env = newEnv();
  const c = await (await create(env, form())).json();
  const page = await call(env, `/c/${c.id}`);
  assert.equal(page.status, 200);
  assert.match(await page.text(), /id="start"/);

  const text = encodeURIComponent('I hid Plum in one of my photos. Can you find it in 30 seconds? ');
  const damaged = [
    `/photo/${c.id}`, `/photo/c/${c.id}`, `/photos/${c.id}/`,
    `/c/${c.id}/`, `/c/${c.id}.`, `/c/${c.id})`,
    `/c/${c.id}%20${text}`, `/c/${c.id}%0A${text}`,
    `/${text}https://hunt.highbough.org/c/${c.id}`,
    `/${text}https%3A%2F%2Fhunt.highbough.org%2Fc%2F${c.id}`,
  ];
  for (const p of damaged) {
    const r = await call(env, p, { redirect: 'manual' });
    assert.equal(r.status, 302, p);
    assert.equal(r.headers.get('location'), `/c/${c.id}`, p);
  }
  // the JPEGs and the API are untouched, and non-links still 404
  assert.equal((await call(env, `/c/${c.id}/teaser.jpg`)).status, 200);
  assert.equal((await call(env, `/api/challenges/${c.id}/nope`)).status, 404);
  assert.equal((await call(env, '/photo/short')).status, 404);
  assert.equal((await call(env, '/c/abcdefghi')).status, 404);
  assert.equal((await call(env, `/photo/${c.id}`, { method: 'POST' })).status, 404);
});

test('page: store button matches the device', async () => {
  const env = newEnv();
  const c = await (await create(env, form())).json();
  const get = async (ua, path = `/c/${c.id}`) => (await call(env, path, { headers: { 'Accept-Language': 'en', 'User-Agent': ua } })).text();
  const ios = await get('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1');
  assert.ok(ios.includes('id="storeBtn" href="https://apps.apple.com/app/id6841965560"'));
  assert.match(ios, /id="passBtn"/);
  // Android is not on Google Play yet: no App Store button, an honest note, and passing the hunt on is the main button
  const android = await get('Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36');
  assert.ok(!android.includes('apps.apple.com'));
  assert.ok(!android.includes('id="storeBtn"'));
  assert.match(android, /Android is on its way/);
  assert.match(android, /class="btn big primary" id="passBtn"/);
  assert.ok(!(await get('Android', '/')).includes('apps.apple.com'));
  // the dare with the sender's time is on the first screen and in the link preview
  assert.ok(ios.includes('<p class="dare">Freddie found it in 6.2 s. Can you beat that?</p>'));
  assert.ok(ios.includes('<meta property="og:description" content="Freddie hid Plum in a photo. Freddie found it in 6.2 s. Can you beat that?">'));
});
