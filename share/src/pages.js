// Server-rendered HTML. Every interpolated value goes through esc().
import { strings, t, speciesName } from './i18n.js';
import { CLIENT } from './client.js';
import { APP_STORE_URL, PLAY_STORE_URL, APP_ID, ORIGIN } from './util.js';

export function esc(v) {
  return String(v ?? '').replace(/[&<>"'`]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;', '`': '&#96;' })[c]);
}
/** JSON safe to put inside a <script> element. */
export function safeJson(o) {
  return JSON.stringify(o)
    .replace(/</g, '\\u003c').replace(/>/g, '\\u003e').replace(/&/g, '\\u0026')
    .replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
}

export function makeNonce() {
  const b = crypto.getRandomValues(new Uint8Array(16));
  let s = '';
  for (const x of b) s += String.fromCharCode(x);
  return btoa(s);
}

export function htmlHeaders(nonce) {
  return {
    'content-type': 'text/html; charset=utf-8',
    'content-security-policy': `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; img-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
    'x-content-type-options': 'nosniff',
    'referrer-policy': 'strict-origin-when-cross-origin',
    'vary': 'Accept-Language',
    'cache-control': 'no-store',
  };
}

export function htmlResponse(status, html, nonce) {
  return new Response(html, { status, headers: htmlHeaders(nonce) });
}

const CSS = `
:root{color-scheme:dark;--bg:#14161a;--panel:#1d2026;--line:#3c4350;--fg:#eef0f3;--mut:#b8bec9;--acc:#e8b23a}
*{box-sizing:border-box}
html,body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.45 system-ui,-apple-system,"Segoe UI",sans-serif;-webkit-text-size-adjust:100%}
body{min-height:100vh;padding:env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left)}
body.playing{position:fixed;inset:0;overflow:hidden;overscroll-behavior:none;touch-action:none}
[hidden]{display:none!important}
main{max-width:34rem;margin:0 auto;padding:28px 20px 40px;display:flex;flex-direction:column;gap:16px;text-align:center;align-items:center}
main.doc{text-align:left;align-items:stretch}
h1{margin:0;font-size:1.9rem;line-height:1.2}
p{margin:0;color:var(--mut)}
a{color:var(--acc)}
.brand{color:var(--acc);font-weight:700;letter-spacing:.04em;font-size:.95rem;display:flex;flex-direction:column;align-items:center;gap:10px}
.logo{width:72px;height:72px;border-radius:16px;box-shadow:0 4px 18px rgba(0,0,0,.45)}
main.doc .brand{flex-direction:row;gap:12px}
main.doc .logo{width:44px;height:44px;border-radius:10px}
button,.btn{font:inherit;color:var(--fg);background:#2a2f38;border:1px solid var(--line);border-radius:12px;padding:12px 18px;cursor:pointer;text-decoration:none;display:inline-block;text-align:center}
button.primary,.btn.primary{background:var(--acc);border-color:var(--acc);color:#1b1608;font-weight:700}
.btn.big{font-size:1.1rem;padding:16px 22px;width:100%}
button:disabled{opacity:.55;cursor:default}
input,select,textarea{font:inherit;color:var(--fg);background:var(--panel);border:1px solid var(--line);border-radius:10px;padding:10px 12px;width:100%}
.row{display:flex;gap:10px;width:100%}
.row input{flex:1}
.note{min-height:1.3em;color:var(--acc)}
.foot{display:flex;gap:18px;justify-content:center;font-size:.85rem}
#game{position:fixed;inset:0;display:flex;flex-direction:column;background:#0c0d10;padding:env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left)}
#bar{display:flex;align-items:center;gap:12px;padding:10px 14px}
#timer{flex:1;height:10px;background:#2a2f38;border-radius:5px;overflow:hidden}
#fill{display:block;height:100%;width:100%;background:var(--acc)}
#secs{min-width:2ch;text-align:right;font-variant-numeric:tabular-nums;font-weight:700}
#stage{position:relative;flex:1;overflow:hidden;touch-action:none;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none}
#view{position:absolute;left:0;top:0;transform-origin:0 0;will-change:transform}
#view img{display:block;width:100%;height:100%;pointer-events:none;-webkit-user-drag:none}
#ring,#thumbRing{position:absolute;border-radius:50%;border:4px solid var(--acc);box-shadow:0 0 0 2px rgba(0,0,0,.5);pointer-events:none}
#ring{display:none}
#ring.on{display:block;animation:lock .6s cubic-bezier(.2,.8,.2,1) .35s backwards}
@keyframes lock{from{transform:scale(2.6);opacity:0}}
#view.anim{transition:transform .6s cubic-bezier(.2,.8,.2,1)}
#fill.low{background:#ff5a4d}
#flash{position:absolute;left:50%;top:12%;transform:translateX(-50%);background:var(--acc);color:#1b1608;font-weight:800;font-size:1.5rem;padding:10px 22px;border-radius:999px;box-shadow:0 6px 24px rgba(0,0,0,.5);pointer-events:none;white-space:nowrap;animation:pop .35s cubic-bezier(.2,1.6,.4,1)}
#flash.bad{background:#ff5a4d;color:#fff}
@keyframes pop{from{transform:translateX(-50%) scale(.4);opacity:0}}
.miss{position:absolute;width:44px;height:44px;margin:-22px 0 0 -22px;border-radius:50%;border:3px solid #ff5a4d;color:#ff5a4d;font-weight:800;font-size:.9rem;display:flex;align-items:center;justify-content:center;pointer-events:none;animation:miss .6s ease-out forwards}
@keyframes miss{to{transform:scale(1.8);opacity:0}}
.thumb{position:relative;width:100%;border-radius:12px;overflow:hidden;background:#0c0d10}
.dare{color:var(--fg);font-weight:700}
#cmp.win{color:var(--acc);font-weight:700;font-size:1.15rem}
.lbl{font-size:.9rem;margin-bottom:-8px}
@media (prefers-reduced-motion:reduce){#view.anim{transition:none}#ring.on,#flash,.miss{animation:none}}
.thumb img{display:block;width:100%;height:auto}
#thumbRing{border-width:3px}
.rank{color:var(--acc);font-weight:700}
#reportBox{display:flex;flex-direction:column;gap:10px;width:100%;text-align:left}
`;

const BANNER = `<meta name="apple-itunes-app" content="app-id=${APP_ID}">`;

function layout({ lang, title, head = BANNER, body, nonce, script = '' }) {
  return `<!doctype html>
<html lang="${esc(lang)}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover">
<meta name="color-scheme" content="dark">
<meta name="theme-color" content="#14161a">
<title>${esc(title)}</title>
<link rel="icon" type="image/png" sizes="48x48" href="/favicon.png">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
${head}
<style nonce="${esc(nonce)}">${CSS}</style>
</head>
<body>
${body}
${script}
</body>
</html>`;
}

/** Where this device gets the app: App Store, Google Play once it is there, or '' (Android before the Play release). */
export function storeUrl(platform) {
  return platform === 'android' ? PLAY_STORE_URL : APP_STORE_URL;
}
function storeBtn(lang, big = true, platform = 'other') {
  const url = storeUrl(platform);
  if (!url) return `<p>${esc(t(lang, 'androidSoon'))}</p>`;
  return `<a class="btn primary${big ? ' big' : ''}" href="${esc(url)}">${esc(t(lang, 'cta'))}</a>`;
}
function footer(lang) {
  return `<div class="foot"><a href="/privacy">${esc(t(lang, 'privacy'))}</a><a href="/support">${esc(t(lang, 'supTitle'))}</a><a href="mailto:support@highbough.org">support@highbough.org</a></div>`;
}

export function landingPage(lang, nonce, platform) {
  const body = `<main>
<div class="brand"><img class="logo" src="/logo.png" width="72" height="72" alt=""><span>${esc(t(lang, 'appName'))}</span></div>
<h1>${esc(t(lang, 'landingTagline'))}</h1>
<p>${esc(t(lang, 'landingText'))}</p>
${storeBtn(lang, true, platform)}
${footer(lang)}
</main>`;
  return layout({ lang, title: t(lang, 'appName'), nonce, body });
}

export function messagePage(lang, nonce, titleKey, textKey, platform) {
  const body = `<main>
<div class="brand"><img class="logo" src="/logo.png" width="72" height="72" alt=""><span>${esc(t(lang, 'appName'))}</span></div>
<h1>${esc(t(lang, titleKey))}</h1>
<p>${esc(t(lang, textKey))}</p>
${storeBtn(lang, true, platform)}
${footer(lang)}
</main>`;
  return layout({ lang, title: `${t(lang, titleKey)} - ${t(lang, 'appName')}`, nonce, body });
}
export const expiredPage = (lang, nonce, platform) => messagePage(lang, nonce, 'expiredTitle', 'expiredText', platform);
export const notFoundPage = (lang, nonce, platform) => messagePage(lang, nonce, 'notFoundTitle', 'notFoundText', platform);

export function privacyPage(lang, nonce, platform) {
  const paras = [1, 2, 3, 4, 7, 5, 6].map((i) => `<p>${esc(t(lang, 'priv' + i))}</p>`).join('\n');
  const body = `<main class="doc">
<div class="brand"><img class="logo" src="/logo.png" width="72" height="72" alt=""><span>${esc(t(lang, 'appName'))}</span></div>
<h1>${esc(t(lang, 'privTitle'))}</h1>
${paras}
${storeBtn(lang, false, platform)}
</main>`;
  return layout({ lang, title: `${t(lang, 'privTitle')} - ${t(lang, 'appName')}`, nonce, body });
}

export function supportPage(lang, nonce, platform) {
  const body = `<main class="doc">
<div class="brand"><img class="logo" src="/logo.png" width="72" height="72" alt=""><span>${esc(t(lang, 'appName'))}</span></div>
<h1>${esc(t(lang, 'supTitle'))}</h1>
<p>${esc(t(lang, 'supText'))}</p>
<p><a href="mailto:support@highbough.org">support@highbough.org</a></p>
${storeBtn(lang, false, platform)}
</main>`;
  return layout({ lang, title: `${t(lang, 'supTitle')} - ${t(lang, 'appName')}`, nonce, body });
}

export function challengePage(lang, meta, id, nonce, platform = 'other') {
  const sp = speciesName(lang, meta.species);
  const title = t(lang, 'challengeTitle', { species: sp });
  const intro = meta.senderName
    ? t(lang, 'fromSender', { name: meta.senderName, species: sp })
    : t(lang, 'fromFriend', { species: sp });
  const hasTime = Number.isFinite(meta.senderSeconds);
  // "Sam found it in 6.1 s. Can you beat that?": the dare on the first screen and in the link preview.
  const dare = hasTime
    ? `${t(lang, 'senderTime', { name: meta.senderName || t(lang, 'friend'), s: meta.senderSeconds.toFixed(1) })} ${t(lang, 'beatThat')}`
    : '';
  const desc = dare ? `${intro} ${dare}` : `${intro} ${t(lang, 'rules')}`;
  const store = storeUrl(platform);
  const pageUrl = `${ORIGIN}/c/${id}`;
  const teaser = `${pageUrl}/teaser.jpg`;
  const head = `<meta name="apple-itunes-app" content="app-id=${APP_ID}, app-argument=${esc(pageUrl)}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="${esc(t(lang, 'appName'))}">
<meta property="og:title" content="${esc(title)}">
<meta name="description" content="${esc(desc)}">
<meta property="og:description" content="${esc(desc)}">
<meta property="og:url" content="${esc(pageUrl)}">
<meta property="og:image" content="${esc(teaser)}">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="${esc(title)}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="${esc(title)}">
<meta name="twitter:description" content="${esc(desc)}">
<meta name="twitter:image" content="${esc(teaser)}">`;
  const imgUrl = `/c/${id}/image.jpg`;
  // Found times so far (no names), for the "place 2 of 5" line.
  const times = (meta.results || []).filter((r) => r && r.found && Number.isFinite(r.seconds)).map((r) => r.seconds);
  if (Number.isFinite(meta.senderSeconds)) times.push(meta.senderSeconds);
  const played = (meta.results || []).length + (Number.isFinite(meta.senderSeconds) ? 1 : 0);
  const back = meta.senderName ? t(lang, 'ctaBack', { name: meta.senderName }) : t(lang, 'cta');
  const S = strings(lang);
  const data = {
    c: {
      id, x: meta.x, y: meta.y, radius: meta.radius, width: meta.width, height: meta.height,
      senderName: meta.senderName || '', senderSeconds: meta.senderSeconds ?? null,
      times, played,
    },
    s: {
      start: S.start, errorMsg: S.errorMsg, foundIn: S.foundIn, timeUp: S.timeUp, senderTime: S.senderTime,
      friend: S.friend, sent: S.sent, reportDone: S.reportDone, rank: S.rank,
      win: S.win, lose: S.lose, foundFlash: S.foundFlash, copied: S.copied,
    },
  };
  const body = `
<section id="intro"><main>
<div class="brand"><img class="logo" src="/logo.png" width="72" height="72" alt=""><span>${esc(t(lang, 'appName'))}</span></div>
<h1>${esc(title)}</h1>
<p>${esc(intro)}</p>${dare ? `
<p class="dare">${esc(dare)}</p>` : ''}
<p>${esc(t(lang, 'rules'))}</p>
<button class="primary btn big" id="start" disabled>${esc(t(lang, 'loading'))}</button>
${footer(lang)}
</main></section>
<section id="game" hidden>
<div id="bar"><div id="timer"><i id="fill"></i></div><span id="secs">30</span></div>
<div id="stage"><div id="view"><img id="img" src="${esc(imgUrl)}" width="${meta.width}" height="${meta.height}" alt="" draggable="false"><div id="ring"></div></div><div id="flash" hidden></div></div>
</section>
<section id="end" hidden><main>
<div class="brand"><img class="logo" src="/logo.png" width="72" height="72" alt=""><span>${esc(t(lang, 'appName'))}</span></div>
<h1 id="endTitle"></h1>
<p id="cmp"></p>
<p id="rank" class="rank" hidden></p>
<div class="thumb" id="thumb"><img src="${esc(imgUrl)}" alt=""><div id="thumbRing"></div></div>
${store
    ? `<p>${esc(t(lang, 'backText'))}</p>
<a class="btn primary big" id="storeBtn" href="${esc(store)}">${esc(back)}</a>`
    : `<p>${esc(t(lang, 'androidSoon'))}</p>`}
<button class="btn big${store ? '' : ' primary'}" id="passBtn">${esc(t(lang, 'passOn'))}</button>
<div class="note" id="passNote" hidden></div>
<p class="lbl">${esc(t(lang, 'tellSender'))}</p>
<div class="row"><input id="nameIn" maxlength="24" autocomplete="given-name" placeholder="${esc(t(lang, 'nameLabel'))}" aria-label="${esc(t(lang, 'nameLabel'))}"><button id="sendBtn">${esc(t(lang, 'send'))}</button></div>
<div class="note" id="sendNote"></div>
<div class="foot"><a href="#" id="reportLink">${esc(t(lang, 'report'))}</a><a href="/privacy">${esc(t(lang, 'privacy'))}</a></div>
<div id="reportBox" hidden>
<select id="reason" aria-label="${esc(t(lang, 'report'))}"><option value="inappropriate">${esc(t(lang, 'reasonInappropriate'))}</option><option value="not_mine">${esc(t(lang, 'reasonNotMine'))}</option><option value="other">${esc(t(lang, 'reasonOther'))}</option></select>
<textarea id="note" rows="3" maxlength="300" placeholder="${esc(t(lang, 'noteLabel'))}"></textarea>
<button id="repBtn">${esc(t(lang, 'sendReport'))}</button>
<div class="note" id="repNote"></div>
</div>
</main></section>`;
  const script = `<script type="application/json" id="d">${safeJson(data)}</script>
<script nonce="${esc(nonce)}">view_size();${CLIENT}
function view_size(){var v=document.getElementById('view');var c=JSON.parse(document.getElementById('d').textContent).c;v.style.width=c.width+'px';v.style.height=c.height+'px';}</script>`;
  return layout({ lang, title, head, body, nonce, script });
}
