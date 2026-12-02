import test from 'node:test';
import assert from 'node:assert/strict';
import {
  generateId, generateToken, sha256Hex, safeEqual, validateMeta, validateResult, validateReport,
  isExpired, expiresAtFrom, isJpeg, cleanName, ID_RE, LANGS, rescueId, platformOf,
} from '../src/util.js';
import { pickLang, normalizeTag, strings, TRANSLATED, EN_KEYS, SPECIES_NAMES } from '../src/i18n.js';
import { esc, challengePage, landingPage, privacyPage, expiredPage, notFoundPage, safeJson, htmlHeaders } from '../src/pages.js';

const goodMeta = { species: 'plum', x: 812.5, y: 401, radius: 54, width: 1280, height: 960, senderName: ' Freddie ', senderSeconds: 6.2, lang: 'en' };

test('ids: 8 chars alnum, varied', () => {
  const seen = new Set();
  for (let i = 0; i < 500; i++) {
    const id = generateId();
    assert.match(id, ID_RE);
    seen.add(id);
  }
  assert.equal(seen.size, 500);
});

test('tokens: url-safe, 32+ chars, hash is sha-256 hex, constant-time compare', async () => {
  const a = generateToken(), b = generateToken();
  assert.match(a, /^[A-Za-z0-9_-]{32,}$/);
  assert.notEqual(a, b);
  const h = await sha256Hex('abc');
  assert.equal(h, 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  assert.ok(safeEqual(h, h));
  assert.ok(!safeEqual(h, h.slice(0, -1) + '0'));
  assert.ok(!safeEqual(h, 'x'));
  assert.ok(!safeEqual(h, undefined));
});

test('validateMeta accepts a good meta and trims the name', () => {
  const v = validateMeta(goodMeta);
  assert.ok(v.ok);
  assert.equal(v.value.senderName, 'Freddie');
  assert.equal(v.value.senderSeconds, 6.2);
  assert.ok(validateMeta({ ...goodMeta, senderSeconds: null, senderName: '' }).ok);
  assert.ok(validateMeta({ species: 'moss', x: 0, y: 0, radius: 1, width: 4096, height: 1 }).ok);
});

test('validateMeta rejects bad values', () => {
  const bad = [
    null, [], 'x', { ...goodMeta, species: 'cat' }, { ...goodMeta, width: 4097 }, { ...goodMeta, height: 0 },
    { ...goodMeta, width: 100.5 }, { ...goodMeta, x: -1 }, { ...goodMeta, x: 1281 }, { ...goodMeta, y: '5' },
    { ...goodMeta, radius: 0 }, { ...goodMeta, radius: NaN }, { ...goodMeta, senderName: 'x'.repeat(25) },
    { ...goodMeta, senderName: 5 }, { ...goodMeta, senderSeconds: -1 }, { ...goodMeta, senderSeconds: 61 },
    { ...goodMeta, senderSeconds: 'a' }, { ...goodMeta, lang: 5 },
  ];
  for (const b of bad) assert.ok(!validateMeta(b).ok, JSON.stringify(b));
});

test('cleanName strips control characters and counts code points', () => {
  assert.equal(cleanName('a\u0000b\n'), 'a b');
  assert.equal(cleanName('😀'.repeat(24)), '😀'.repeat(24));
  assert.equal(cleanName('😀'.repeat(25)), null);
});

test('validateResult / validateReport', () => {
  assert.ok(validateResult({ name: 'Emma', found: true, seconds: 4.8, source: 'web' }).ok);
  assert.ok(validateResult({ found: false, source: 'app' }).ok);
  assert.ok(!validateResult({ found: true, source: 'app' }).ok);
  assert.ok(!validateResult({ found: true, seconds: 61, source: 'web' }).ok);
  assert.ok(!validateResult({ found: 'yes', seconds: 1, source: 'web' }).ok);
  assert.ok(!validateResult({ found: true, seconds: 1, source: 'sms' }).ok);
  assert.ok(!validateResult({ name: 'x'.repeat(25), found: true, seconds: 1, source: 'web' }).ok);
  assert.ok(validateReport({ reason: 'other', note: 'x'.repeat(300) }).ok);
  assert.ok(!validateReport({ reason: 'other', note: 'x'.repeat(301) }).ok);
  assert.ok(!validateReport({ reason: 'spam' }).ok);
  assert.ok(validateReport({ reason: 'not_mine' }).ok);
});

test('jpeg magic bytes', () => {
  assert.ok(isJpeg(new Uint8Array([0xff, 0xd8, 0xff, 0xe0])));
  assert.ok(!isJpeg(new Uint8Array([0x89, 0x50, 0x4e, 0x47])));
  assert.ok(!isJpeg(new Uint8Array([0xff, 0xd8])));
});

test('expiry: 30 days, checked against now', () => {
  const t0 = Date.parse('2026-12-02T12:00:00Z');
  assert.equal(expiresAtFrom(t0), '2027-01-01T12:00:00Z');
  const meta = { expiresAt: '2027-01-01T12:00:00Z' };
  assert.ok(!isExpired(meta, t0));
  assert.ok(!isExpired(meta, Date.parse('2027-01-01T11:59:59Z')));
  assert.ok(isExpired(meta, Date.parse('2027-01-01T12:00:00Z')));
  assert.ok(isExpired({}, t0));
});

test('language choice', () => {
  assert.equal(pickLang('de-DE,de;q=0.9,en;q=0.8', 'fr'), 'de');
  assert.equal(pickLang('xx,en;q=0.5', 'fr'), 'en');
  assert.equal(pickLang('xx', 'fr'), 'fr');
  assert.equal(pickLang('', 'ja'), 'ja');
  assert.equal(pickLang('', 'xx'), 'en');
  assert.equal(pickLang(null, undefined), 'en');
  assert.equal(pickLang('fr;q=0.3, es;q=0.9', 'en'), 'es');
  assert.equal(pickLang('de;q=0', 'it'), 'it');
  assert.equal(pickLang('zh-TW', 'en'), 'zh-Hant');
  assert.equal(pickLang('zh-HK', 'en'), 'zh-Hant');
  assert.equal(pickLang('zh-Hant-TW', 'en'), 'zh-Hant');
  assert.equal(pickLang('zh-Hans-CN', 'en'), 'zh-Hans');
  assert.equal(pickLang('zh-CN', 'en'), 'zh-Hans');
  assert.equal(pickLang('zh', 'en'), 'zh-Hans');
  assert.equal(pickLang('pt-BR', 'en'), 'pt');
  assert.equal(normalizeTag('ZH-hant'), 'zh-Hant');
  assert.equal(normalizeTag('*'), null);
});

test('all 14 languages have every string and all species names', () => {
  assert.equal(LANGS.length, 14);
  for (const l of LANGS) {
    assert.ok(TRANSLATED.includes(l), l);
    const own = TRANSLATED.includes(l);
    assert.ok(own);
    for (const sp of Object.keys(SPECIES_NAMES)) assert.ok(SPECIES_NAMES[sp][l], `${sp} ${l}`);
  }
  // every non-English table must cover every key except appName (same in all languages)
  for (const l of LANGS.filter((x) => x !== 'en')) {
    const s = strings(l), en = strings('en');
    for (const k of EN_KEYS.filter((k) => k !== 'appName')) {
      assert.notEqual(s[k], undefined, `${l}.${k}`);
    }
    assert.notEqual(s.rules, en.rules, `${l} rules translated`);
    assert.notEqual(s.priv2, en.priv2, `${l} priv2 translated`);
  }
});

test('no "free" or "no purchases" wording in any language', () => {
  const banned = /\bfree\b|gratis|gratuit|kostenlos|gratuito|gratuita|ücretsiz|darmow|бесплатн|無料|무료|免费|免費|keine käufe|no purchases|kein kauf/i;
  for (const l of LANGS) for (const [k, v] of Object.entries(strings(l))) assert.ok(!banned.test(v), `${l}.${k}: ${v}`);
});

test('HTML escaping of the sender name everywhere it appears', () => {
  const evil = '<img src=x onerror=alert(1)>"\'&';
  const meta = { ...goodMeta, senderName: evil.slice(0, 24) };
  const html = challengePage('en', meta, 'abcDEF12', 'NONCE');
  assert.ok(!html.includes('<img src=x'));
  assert.ok(html.includes('&lt;img src=x'));
  // the JSON data block must not contain a raw '<'
  const m = /<script type="application\/json" id="d">([\s\S]*?)<\/script>/.exec(html);
  assert.ok(m && !m[1].includes('<'));
  assert.equal(JSON.parse(m[1]).c.senderName, meta.senderName);
  assert.equal(esc('<>&"\''), '&lt;&gt;&amp;&quot;&#39;');
  assert.ok(!safeJson({ a: '</script>' }).includes('</script>'));
});

test('challenge page: banner, og tags, lang, no external hosts', () => {
  const html = challengePage('de', goodMeta, 'abcDEF12', 'N0');
  assert.match(html, /<html lang="de">/);
  assert.ok(html.includes('<meta name="apple-itunes-app" content="app-id=6841965560, app-argument=https://hunt.highbough.org/c/abcDEF12">'));
  assert.ok(html.includes('<meta property="og:image" content="https://hunt.highbough.org/c/abcDEF12/teaser.jpg">'));
  assert.ok(html.includes('Findest du Pflaume?'));
  assert.ok(!/(src|href)="https?:\/\/(?!apps\.apple\.com)/.test(html));
  const h = htmlHeaders('N0');
  assert.match(h['content-security-policy'], /script-src 'nonce-N0'/);
  assert.match(h['content-security-policy'], /img-src 'self'/);
  assert.match(h['content-security-policy'], /connect-src 'self'/);
});

test('other pages render in every language', () => {
  for (const l of LANGS) {
    for (const fn of [landingPage, privacyPage, expiredPage, notFoundPage]) {
      const html = fn(l, 'n');
      assert.ok(html.includes(`<html lang="${l}">`));
      assert.ok(html.includes('https://apps.apple.com/app/id6841965560'));
    }
  }
});

test('rescueId and platformOf', () => {
  assert.equal(rescueId('/photo/AbCd1234'), 'AbCd1234');
  assert.equal(rescueId('/x%20https://hunt.highbough.org/c/AbCd1234,'), 'AbCd1234');
  assert.equal(rescueId('/c/AbCd12345'), null);
  assert.equal(rescueId('/privacy'), null);
  assert.equal(rescueId('/%E0%A4%A'), null);
  assert.equal(platformOf('Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X)'), 'ios');
  assert.equal(platformOf('Mozilla/5.0 (Linux; Android 14)'), 'android');
  assert.equal(platformOf(null), 'other');
});

test('client script parses and every page has the Smart App Banner', async () => {
  const { CLIENT } = await import('../src/client.js');
  assert.doesNotThrow(() => new Function(CLIENT));
  for (const fn of [landingPage, privacyPage, expiredPage, notFoundPage]) {
    assert.ok(fn('en', 'n').includes('<meta name="apple-itunes-app" content="app-id=6841965560">'));
  }
});
