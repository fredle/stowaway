// Browser-side player, served inline with a per-response nonce. No backticks or ${} in here.
export const CLIENT = String.raw`(function () {
'use strict';
var D = JSON.parse(document.getElementById('d').textContent);
var C = D.c, S = D.s;
var $ = function (id) { return document.getElementById(id); };
function f(str, v) { return str.replace(/\{(\w+)\}/g, function (m, k) { return v[k] !== undefined ? v[k] : m; }); }
function clamp(v, a, b) { return Math.max(a, Math.min(b, v)); }
var LIMIT = 30, PENALTY = 3, MIN_R = 22, MAX_Z = 8;
var stage = $('stage'), view = $('view'), ring = $('ring'), img = $('img');
var cam = { x: 0, y: 0, z: 1, base: 1 };
var running = false, startAt = 0, penalty = 0, raf = 0, result = null, endTimer = 0, endedAt = 0, shown = false;
function buzz(p) { try { if (navigator.vibrate) navigator.vibrate(p); } catch (x) {} }

function track(type) {
  try {
    var b = new Blob([JSON.stringify({ type: type })], { type: 'application/json' });
    if (!navigator.sendBeacon || !navigator.sendBeacon('/api/challenges/' + C.id + '/event', b)) {
      fetch('/api/challenges/' + C.id + '/event', { method: 'POST', body: b, keepalive: true }).catch(function () {});
    }
  } catch (x) {}
}
track('open');
function show(name) {
  ['intro', 'game', 'end'].forEach(function (n) { $(n).hidden = n !== name; });
  document.body.className = name === 'game' ? 'playing' : '';
  window.scrollTo(0, 0);
}

var startBtn = $('start');
function ready() { startBtn.disabled = false; startBtn.textContent = S.start; }
if (img.complete && img.naturalWidth) ready();
else {
  img.addEventListener('load', ready);
  img.addEventListener('error', function () { startBtn.textContent = S.errorMsg; });
}

function k() { return cam.base * cam.z; }
function fitView() {
  var r = stage.getBoundingClientRect();
  cam.base = Math.min(r.width / C.width, r.height / C.height);
  cam.z = 1;
  cam.x = (r.width - C.width * cam.base) / 2;
  cam.y = (r.height - C.height * cam.base) / 2;
  applyCam();
}
function applyCam() {
  var r = stage.getBoundingClientRect(), s = k();
  var w = C.width * s, h = C.height * s;
  cam.x = w <= r.width ? (r.width - w) / 2 : clamp(cam.x, r.width - w, 0);
  cam.y = h <= r.height ? (r.height - h) / 2 : clamp(cam.y, r.height - h, 0);
  view.style.transform = 'translate(' + cam.x + 'px,' + cam.y + 'px) scale(' + s + ')';
  ring.style.borderWidth = (4 / s) + 'px';
}
function zoomAt(px, py, factor) {
  var z = clamp(cam.z * factor, 1, MAX_Z), k0 = k(), k1 = cam.base * z;
  cam.x = px - ((px - cam.x) / k0) * k1;
  cam.y = py - ((py - cam.y) / k0) * k1;
  cam.z = z;
  applyCam();
}

var pointers = new Map(), gesture = null;
stage.addEventListener('wheel', function (e) {
  e.preventDefault();
  var r = stage.getBoundingClientRect();
  zoomAt(e.clientX - r.left, e.clientY - r.top, e.deltaY < 0 ? 1.2 : 1 / 1.2);
}, { passive: false });
stage.addEventListener('pointerdown', function (e) {
  try { stage.setPointerCapture(e.pointerId); } catch (x) {}
  pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
  if (pointers.size === 1) gesture = { x: e.clientX, y: e.clientY, t: performance.now(), moved: false };
  else if (gesture) gesture.moved = true;
});
stage.addEventListener('pointermove', function (e) {
  var p = pointers.get(e.pointerId);
  if (!p) return;
  var r = stage.getBoundingClientRect();
  if (pointers.size === 2) {
    var v = Array.from(pointers.values());
    var before = Math.hypot(v[0].x - v[1].x, v[0].y - v[1].y);
    p.x = e.clientX; p.y = e.clientY;
    var w = Array.from(pointers.values());
    var after = Math.hypot(w[0].x - w[1].x, w[0].y - w[1].y);
    if (before > 0) zoomAt((w[0].x + w[1].x) / 2 - r.left, (w[0].y + w[1].y) / 2 - r.top, after / before);
    return;
  }
  cam.x += e.clientX - p.x; cam.y += e.clientY - p.y;
  p.x = e.clientX; p.y = e.clientY;
  if (gesture && Math.hypot(e.clientX - gesture.x, e.clientY - gesture.y) > 10) gesture.moved = true;
  applyCam();
});
function pointerEnd(e) {
  if (!pointers.delete(e.pointerId)) return;
  if (pointers.size === 0 && gesture && !gesture.moved && performance.now() - gesture.t < 600 && e.type === 'pointerup') tap(e);
  if (pointers.size === 0) gesture = null;
}
stage.addEventListener('pointerup', pointerEnd);
stage.addEventListener('pointercancel', pointerEnd);
['gesturestart', 'gesturechange', 'dblclick'].forEach(function (n) {
  document.addEventListener(n, function (e) { if (document.body.className === 'playing') e.preventDefault(); });
});
stage.addEventListener('touchmove', function (e) { e.preventDefault(); }, { passive: false });
window.addEventListener('resize', function () { if (running) fitView(); });

function tap(e) {
  // After the round, a tap skips the reveal (not the tap that ended it).
  if (!running) { if (result && performance.now() - endedAt > 600) showEnd(); return; }
  var vr = view.getBoundingClientRect();
  var x = ((e.clientX - vr.left) / vr.width) * C.width, y = ((e.clientY - vr.top) / vr.height) * C.height;
  if (x < 0 || y < 0 || x > C.width || y > C.height) return;
  var reach = Math.max(C.radius, MIN_R / k());
  if (Math.hypot(x - C.x, y - C.y) <= reach) return finish(true);
  penalty += PENALTY;
  var sr = stage.getBoundingClientRect();
  var m = document.createElement('div');
  m.className = 'miss';
  m.textContent = '-' + PENALTY;
  buzz(30);
  m.style.left = (e.clientX - sr.left) + 'px'; m.style.top = (e.clientY - sr.top) + 'px';
  stage.appendChild(m);
  setTimeout(function () { m.remove(); }, 600);
}

function elapsed() { return (performance.now() - startAt) / 1000 + penalty; }
function tick() {
  if (!running) return;
  var left = LIMIT - elapsed();
  $('fill').style.width = clamp(left / LIMIT * 100, 0, 100) + '%';
  $('secs').textContent = Math.max(0, Math.ceil(left));
  $('fill').className = left <= 5 ? 'low' : '';
  if (left <= 0) return finish(false);
  raf = requestAnimationFrame(tick);
}
startBtn.addEventListener('click', function () {
  if (startBtn.disabled) return;
  show('game');
  fitView();
  running = true; penalty = 0; startAt = performance.now();
  track('start');
  raf = requestAnimationFrame(tick);
});
ring.style.left = (C.x - C.radius) + 'px'; ring.style.top = (C.y - C.radius) + 'px';
ring.style.width = (C.radius * 2) + 'px'; ring.style.height = (C.radius * 2) + 'px';

function finish(found) {
  if (!running) return;
  running = false; cancelAnimationFrame(raf);
  var secs = found ? Math.round(Math.min(LIMIT, elapsed()) * 10) / 10 : LIMIT;
  result = { found: found, seconds: secs };
  track(found ? 'found' : 'timeout');
  endedAt = performance.now();
  if (!found) { $('fill').style.width = '0%'; $('secs').textContent = '0'; }
  // The find moment: glide to the creature, lock the ring on, say so.
  var r = stage.getBoundingClientRect();
  cam.z = clamp(Math.min(r.width, r.height) / (C.radius * 8) / cam.base, 1, MAX_Z);
  cam.x = r.width / 2 - C.x * k(); cam.y = r.height / 2 - C.y * k();
  view.className = 'anim';
  applyCam();
  ring.className = 'on';
  var fl = $('flash');
  fl.textContent = found ? S.foundFlash + ' ' + secs.toFixed(1) + ' s' : S.timeUp;
  fl.className = found ? '' : 'bad';
  fl.hidden = false;
  buzz(found ? [40, 60, 120] : 200);
  endTimer = setTimeout(showEnd, found ? 1900 : 2400);
}
function showEnd() {
  if (shown) return;
  shown = true; clearTimeout(endTimer);
  show('end');
  $('endTitle').textContent = result.found ? f(S.foundIn, { s: result.seconds.toFixed(1) }) : S.timeUp;
  var cmp = $('cmp');
  if (C.senderSeconds !== null && C.senderSeconds !== undefined) {
    var line = f(S.senderTime, { name: C.senderName || S.friend, s: Number(C.senderSeconds).toFixed(1) });
    if (result.found) {
      var won = result.seconds <= C.senderSeconds;
      line = (won ? S.win : S.lose) + ' ' + line;
      if (won) cmp.className = 'win';
    }
    cmp.textContent = line;
  } else cmp.hidden = true;
  // Keep the reveal picture small enough that the buttons stay on the first screen.
  $('thumb').style.width = 'min(100%, ' + (34 * C.width / C.height).toFixed(1) + 'vh)';
  var total = (C.played || 0) + 1;
  if (result.found && total > 1) {
    var place = 1 + (C.times || []).filter(function (s) { return s < result.seconds; }).length;
    $('rank').textContent = f(S.rank, { rank: place, total: total });
    $('rank').hidden = false;
  }
  var tr = $('thumbRing');
  tr.style.left = ((C.x - C.radius) / C.width * 100) + '%';
  tr.style.top = ((C.y - C.radius) / C.height * 100) + '%';
  tr.style.width = (C.radius * 2 / C.width * 100) + '%';
  tr.style.height = (C.radius * 2 / C.height * 100) + '%';
}

function post(path, body) {
  return fetch('/api/challenges/' + C.id + path, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body)
  });
}
if ($('storeBtn')) $('storeBtn').addEventListener('click', function () { track('store'); });
// Pass the hunt on. Only the link is shared, so "Copy" in the share sheet gives a link that opens.
var passNote = $('passNote');
$('passBtn').addEventListener('click', function () {
  var url = location.origin + '/c/' + C.id;
  function say(t) { passNote.textContent = t; passNote.hidden = false; }
  track('pass');
  if (navigator.share) { navigator.share({ title: document.title, url: url }).catch(function () {}); return; }
  if (navigator.clipboard && navigator.clipboard.writeText) {
    navigator.clipboard.writeText(url).then(function () { say(S.copied); }, function () { say(url); });
  } else say(url);
});
var sendBtn = $('sendBtn'), sendNote = $('sendNote');
sendBtn.addEventListener('click', function () {
  if (!result || sendBtn.disabled) return;
  sendBtn.disabled = true;
  var body = { found: result.found, seconds: result.seconds, source: 'web' };
  var name = $('nameIn').value.trim();
  if (name) body.name = name;
  post('/results', body).then(function (r) {
    if (r.status === 204) { sendNote.textContent = S.sent; $('nameIn').disabled = true; }
    else { sendNote.textContent = S.errorMsg; sendBtn.disabled = false; }
  }).catch(function () { sendNote.textContent = S.errorMsg; sendBtn.disabled = false; });
});
$('reportLink').addEventListener('click', function (e) { e.preventDefault(); $('reportBox').hidden = !$('reportBox').hidden; });
var repBtn = $('repBtn');
repBtn.addEventListener('click', function () {
  if (repBtn.disabled) return;
  repBtn.disabled = true;
  post('/report', { reason: $('reason').value, note: $('note').value.slice(0, 300) }).then(function (r) {
    if (r.status === 204) $('repNote').textContent = S.reportDone;
    else { $('repNote').textContent = S.errorMsg; repBtn.disabled = false; }
  }).catch(function () { $('repNote').textContent = S.errorMsg; repBtn.disabled = false; });
});
})();
`;
