import { STR, applyDom, detectLang } from './i18n.js';
import { accentOf, secondOf, swatchCss, paintCanvas, createEditor, TEXTURE_WEIGHT } from './theme.js';

const DOWNLOAD_URL = '/download/';
const BREW = 'brew install --cask whitehyun/lens/lens-proxy';
const MCP_CLAUDE = 'claude mcp add -s user lens -- /Applications/Lens.app/Contents/MacOS/lens-mcp';

const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const rand = (a, b) => a + Math.random() * (b - a);
const randi = (a, b) => Math.floor(rand(a, b + 1));
const pick = (arr) => arr[Math.floor(Math.random() * arr.length)];
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const escText = (s) => String(s).replace(/[&<>]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' })[c]);
const easeInOut = (t) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);
const store = {
  get(k, d) { try { const v = localStorage.getItem('lens-site.' + k); return v == null ? d : JSON.parse(v); } catch { return d; } },
  set(k, v) { try { localStorage.setItem('lens-site.' + k, JSON.stringify(v)); } catch { /* storage unavailable */ } },
};
const root = document.documentElement;

let lang = detectLang(store);
const S = () => STR[lang];
const langListeners = [];
function setLang(next, fromUser = false) {
  lang = next;
  store.set('lang', next);
  applyDom(next);
  const btn = $('#langBtn');
  btn.textContent = S().langButton;
  btn.setAttribute('aria-label', S().langLabel);
  if (fromUser) {
    const url = new URL(location.href);
    url.searchParams.set('lang', next);
    history.replaceState(null, '', url);
  }
  langListeners.forEach((fn) => fn());
}
$('#langBtn').addEventListener('click', () => setLang(lang === 'ko' ? 'en' : 'ko', true));

$$('[data-download]').forEach((a) => { a.href = DOWNLOAD_URL; });

const toastEl = $('#toast');
let toastTimer;
function toast(msg) {
  toastEl.textContent = msg;
  toastEl.classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => toastEl.classList.remove('show'), 1800);
}
async function copy(text) {
  try { await navigator.clipboard.writeText(text); toast(S().copied); } catch { toast(S().copyFailed); }
}
document.addEventListener('click', (e) => {
  const c = e.target.closest('[data-copy]');
  if (c) copy(c.dataset.copy);
});

const sv = (d, extra = '') => `<svg viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" ${extra}>${d}</svg>`;
const ICON = {
  traffic: sv('<path d="M4 7h16M4 12h16M4 17h10"/>'),
  pause: sv('<rect x="6.5" y="5" width="3.5" height="14" rx="1.2" fill="currentColor" stroke="none"/><rect x="14" y="5" width="3.5" height="14" rx="1.2" fill="currentColor" stroke="none"/>'),
  file: sv('<path d="M7 3h7l5 5v11a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2Z"/><path d="M14 3v5h5"/>'),
  rewrite: sv('<path d="M4 8h12l-3-3M20 16H8l3 3"/>'),
  session: sv('<circle cx="12" cy="12" r="8"/><path d="M12 8v4l3 2"/>'),
  folder: sv('<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z"/>'),
  search: sv('<circle cx="11" cy="11" r="6.5"/><path d="m16 16 4 4"/>'),
  sun: sv('<circle cx="12" cy="12" r="4"/><path d="M12 2.5v2M12 19.5v2M4.6 4.6l1.4 1.4M18 18l1.4 1.4M2.5 12h2M19.5 12h2M4.6 19.4 6 18M18 6l1.4-1.4"/>'),
  moon: sv('<path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5Z"/>'),
  auto: sv('<circle cx="12" cy="12" r="8"/><path d="M12 4v16" /><path d="M12 4a8 8 0 0 1 0 16Z" fill="currentColor"/>'),
  dice: sv('<rect x="4" y="4" width="16" height="16" rx="4"/><circle cx="9" cy="9" r="1" fill="currentColor"/><circle cx="15" cy="15" r="1" fill="currentColor"/><circle cx="15" cy="9" r="1" fill="currentColor"/><circle cx="9" cy="15" r="1" fill="currentColor"/>'),
  lock: sv('<rect x="5" y="10.5" width="14" height="10" rx="2.5"/><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5"/>'),
  unlock: sv('<rect x="5" y="10.5" width="14" height="10" rx="2.5"/><path d="M8 10.5V8a4 4 0 0 1 7.6-1.7"/>'),
  arrow: sv('<path d="M5 12h14M13 6l6 6-6 6"/>'),
  download: sv('<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>'),
  copy: sv('<rect x="8" y="8" width="12" height="12" rx="3"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/>'),
  play: sv('<path d="M7 5v14l11-7Z" fill="currentColor"/>'),
  terminal: sv('<path d="m5 8 4 4-4 4M12 17h7"/>'),
  globe: sv('<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.6 2.6 2.6 14.4 0 17M12 3.5c-2.6 2.6-2.6 14.4 0 17"/>'),
};
const lockSmall = '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="5" y="10.5" width="14" height="10" rx="2.5" fill="currentColor"/><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5" fill="none" stroke="currentColor" stroke-width="2.2"/></svg>';

const SPACES = [
  {
    id: 'personal', name: 'Personal',
    theme: { hue: 238 / 360, l: 0.7, s: 0.85, ps: null, count: 2, wheel: 1, intensity: 0.8, noise: 0.35, texture: 0 },
    ua: 'Orbit/4.2 (Macintosh; macOS 26.1)',
    hosts: [{ h: 'api.orbit.dev', hue: 278 }, { h: 'cdn.orbit.dev', hue: 200 }, { h: 'auth.orbit.dev', hue: 330 }, { h: 'telemetry.orbit.dev', hue: 70 }],
    eps: [
      ['GET', 0, '/v1/me', 200, () => ({ id: 'usr_8f2k', name: 'Mina Park', plan: 'pro', teams: 2, verified: true })],
      ['GET', 0, '/v1/projects?limit=20', 200, () => ({ data: [{ id: 'prj_19', name: 'Website', updated_at: '2026-11-14T09:12:44Z' }, { id: 'prj_7', name: 'Billing', updated_at: '2026-11-13T22:01:09Z' }], has_more: false })],
      ['POST', 0, '/v1/projects', 201, () => ({ id: 'prj_20', name: 'Untitled', created: true })],
      ['GET', 1, '/assets/app.4f9c1e.js', 200, 'javascript'],
      ['GET', 1, '/img/avatar/8f2k.webp', 304, 'image'],
      ['POST', 2, '/oauth/token', 200, () => ({ access_token: 'eyJhbGciOiJFUzI1NiJ9…', token_type: 'Bearer', expires_in: 3600 })],
      ['POST', 3, '/v1/events', 204, null],
      ['GET', 0, '/v1/notifications?unread=1', 401, () => ({ error: 'token_expired', hint: 'refresh the access token' })],
    ],
  },
  {
    id: 'checkout', name: 'Checkout',
    theme: { hue: 356.7 / 360, l: 0.644, s: 0.665, ps: 0.665, count: 3, wheel: 1, intensity: 0.75, noise: 0.3, texture: 0 },
    ua: 'TidalStore/7.1 CFNetwork/3826 Darwin/26.1',
    hosts: [{ h: 'pay.tidal.dev', hue: 28 }, { h: 'api.tidal.dev', hue: 350 }, { h: 'cdn.tidal.dev', hue: 60 }, { h: 'fx.tidal.dev', hue: 150 }],
    eps: [
      ['GET', 1, '/v1/cart', 200, () => ({ id: 'cart_88', items: [{ sku: 'TEE-BLK-M', qty: 1, price: 2900 }, { sku: 'CAP-OLV', qty: 1, price: 2000 }], total: 4900, currency: 'usd' })],
      ['POST', 1, '/v1/cart/items', 201, () => ({ sku: 'SOCK-3P', qty: 1, added: true })],
      ['POST', 0, '/v1/checkout', 200, () => ({ id: 'ch_3Pq9xL', amount: 4900, currency: 'usd', status: 'succeeded' })],
      ['POST', 0, '/v1/checkout', 402, () => ({ error: { code: 'card_declined', message: 'Your card was declined.' } })],
      ['GET', 3, '/rates?base=usd', 200, () => ({ base: 'usd', rates: { eur: 0.92, krw: 1384.5, jpy: 151.2 } })],
      ['POST', 0, '/v1/payment_intents', 500, () => ({ error: 'upstream_timeout', retry_after: 2 })],
      ['GET', 2, '/fonts/geist.woff2', 200, 'font'],
      ['GET', 1, '/v1/shipping/options?country=KR', 200, () => ({ options: [{ id: 'std', days: 3, price: 0 }, { id: 'exp', days: 1, price: 1200 }] })],
    ],
  },
  {
    id: 'ios', name: 'iOS App',
    theme: { hue: 141.7 / 360, l: 0.674, s: 0.684, ps: 0.684, count: 2, wheel: 1, intensity: 0.7, noise: 0.25, texture: 1 },
    ua: 'Fern/2.8 (iPhone; iOS 26.1; Simulator)',
    hosts: [{ h: 'api.fern.app', hue: 160 }, { h: 'img.fern.app', hue: 205 }, { h: 'realtime.fern.app', hue: 300 }, { h: 'push.fern.app', hue: 45 }],
    eps: [
      ['GET', 0, '/v2/feed?cursor=c_19', 200, () => ({ items: [{ id: 'p_311', author: 'jun', likes: 42 }, { id: 'p_310', author: 'ari', likes: 7 }], next_cursor: 'c_20' })],
      ['GET', 2, '/socket?v=3', 101, 'ws'],
      ['GET', 1, '/p/3k1/thumb.jpg', 200, 'image'],
      ['POST', 3, '/v1/devices', 201, () => ({ device_id: 'dev_ios_5c1', platform: 'ios', badge: 3 })],
      ['GET', 0, '/v2/profile/42', 404, () => ({ error: 'not_found', id: 42 })],
      ['PATCH', 0, '/v2/settings', 200, () => ({ theme: 'system', haptics: true, updated: true })],
      ['GET', 0, '/v2/stories', 200, () => ({ stories: [{ id: 's_9', seen: false }], ttl: 86400 })],
    ],
  },
  {
    id: 'staging', name: 'Staging',
    theme: { hue: 47.4 / 360, l: 0.689, s: 0.839, ps: 0.839, count: 1, wheel: 0, intensity: 0.8, noise: 0.45, texture: 2 },
    ua: 'kite-web/2026.11 (Safari 26)',
    hosts: [{ h: 'staging.kite.dev', hue: 85 }, { h: 'graphql.staging.kite.dev', hue: 130 }, { h: 'flags.kite.dev', hue: 35 }, { h: 'logs.kite.dev', hue: 250 }],
    eps: [
      ['POST', 1, '/graphql', 200, () => ({ data: { viewer: { id: 'u_1', name: 'QA Bot', orgs: { totalCount: 3 } } } })],
      ['GET', 2, '/v1/flags', 200, () => ({ new_checkout: true, dark_sidebar: false, rollout: 0.25 })],
      ['POST', 3, '/ingest', 202, () => ({ accepted: 128 })],
      ['GET', 0, '/health', 200, () => ({ status: 'ok', version: '2026.11.14-rc2' })],
      ['DELETE', 0, '/v1/sessions/current', 204, null],
      ['POST', 1, '/graphql', 500, () => ({ errors: [{ message: 'Cannot query field "price" on type "Plan"', path: ['plan', 'price'] }] })],
      ['PUT', 0, '/v1/users/u_1/avatar', 200, () => ({ url: 'https://cdn.kite.dev/a/u_1.png' })],
    ],
  },
];
const THEME_KEYS = ['hue', 'l', 's', 'ps', 'count', 'wheel', 'intensity', 'noise', 'texture'];
const savedThemes = store.get('themes.v2', null);
if (Array.isArray(savedThemes)) {
  savedThemes.forEach((t, i) => {
    const valid = t && THEME_KEYS.every((k) => k in t)
      && ['hue', 'l', 's', 'intensity', 'noise'].every((k) => Number.isFinite(t[k]))
      && (t.ps === null || Number.isFinite(t.ps))
      && [0, 1, 2, 3].includes(t.count) && [0, 1].includes(t.wheel) && [0, 1, 2, 3].includes(t.texture);
    if (SPACES[i] && valid) SPACES[i].theme = t;
  });
}
const saveThemes = () => store.set('themes.v2', SPACES.map((sp) => sp.theme));

let spaceIdx = clamp(store.get('space', 0) | 0, 0, SPACES.length - 1);
const space = () => SPACES[spaceIdx];

const cur = { h1: 278, h2: 228 };
const unwrap = (from, to) => from + ((((to - from) % 360) + 540) % 360) - 180;
const swatch = (sp) => swatchCss(sp.theme);
let editor = null;
const darkMQ = matchMedia('(prefers-color-scheme: dark)');
let mode = store.get('mode', 'auto');
const isDark = () => mode === 'dark' || (mode === 'auto' && darkMQ.matches);

function paintWindows() {
  const dark = isDark();
  paintCanvas(win, space().theme, dark);
  paintCanvas($('#miniWindow'), space().theme, dark);
}

function applyTheme(sp, instant = false) {
  const t = sp.theme;
  const a = accentOf(t);
  const b = secondOf(t);
  cur.h1 = unwrap(cur.h1, a.h);
  cur.h2 = unwrap(cur.h2, b.h);
  root.classList.toggle('instant', instant);
  root.style.setProperty('--h1', cur.h1.toFixed(2));
  root.style.setProperty('--h2', cur.h2.toFixed(2));
  root.style.setProperty('--c1', clamp(a.C, 0.01, 0.22).toFixed(3));
  root.style.setProperty('--c2', clamp(b.C, 0.01, 0.2).toFixed(3));
  root.style.setProperty('--grain-o', (0.15 + t.noise * TEXTURE_WEIGHT[t.texture]).toFixed(3));
  paintWindows();
  updateSpaceSwatches();
}

function setMode(m) {
  mode = m;
  root.dataset.theme = m;
  store.set('mode', m);
  paintWindows();
  editor?.render();
}
darkMQ.addEventListener('change', () => { if (mode === 'auto') setMode('auto'); });

const win = $('#window');
const viewport = $('#viewport');
const plainLayer = $('#plainLayer');
const plainInner = $('#plainInner');
const plainRows = $('#plainRows');
const cipherRows = $('#cipherRows');
const lensEl = $('#lens');
const MAX_ROWS = 18;
const txs = new Map();
let txId = 2000;
let totalCount = 0;
let heroVisible = true;

const STATUS_TEXT = { 101: 'Switching Protocols', 200: 'OK', 201: 'Created', 202: 'Accepted', 204: 'No Content', 304: 'Not Modified', 401: 'Unauthorized', 402: 'Payment Required', 404: 'Not Found', 422: 'Unprocessable Content', 500: 'Internal Server Error' };
const B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const cipherText = (n) => { let s = ''; for (let i = 0; i < n; i++) s += B64[(Math.random() * 64) | 0]; return s; };
const fmtSize = (b) => (b < 1024 ? `${b} B` : b < 1048576 ? `${(b / 1024).toFixed(1)} KB` : `${(b / 1048576).toFixed(1)} MB`);

function weightedEp(sp) {
  const w = sp.eps.map((e) => (e[3] >= 400 ? 0.35 : 1));
  let r = Math.random() * w.reduce((a, b) => a + b, 0);
  for (let i = 0; i < w.length; i++) { r -= w[i]; if (r <= 0) return sp.eps[i]; }
  return sp.eps[0];
}

function makeTx(sp) {
  const [m, hi, p, s, body] = weightedEp(sp);
  const data = typeof body === 'function' ? body() : body;
  const size = data === null ? 0 : typeof data === 'object' ? JSON.stringify(data).length + randi(180, 900)
    : { javascript: randi(120, 240) * 1024, image: randi(8, 60) * 1024, font: randi(30, 46) * 1024, ws: 0 }[data];
  const tx = {
    id: ++txId, m, host: sp.hosts[hi], p, s, data, sp,
    ms: s === 101 ? null : randi(18, s >= 500 ? 1400 : 420), size,
  };
  txs.set(tx.id, tx);
  if (txs.size > 80) txs.delete(txs.keys().next().value);
  return tx;
}

function plainRow(tx) {
  const el = document.createElement('div');
  el.className = 'row';
  el.dataset.id = tx.id;
  el.setAttribute('role', 'listitem');
  el.tabIndex = 0;
  const method = tx.s === 101 ? 'WS' : tx.m;
  el.innerHTML = `<span class="m-badge m-${method.toLowerCase()}">${method}</span>`
    + `<span class="st s${String(tx.s)[0]}">${tx.s}</span>`
    + `<span class="host"><span class="fav" style="background:oklch(0.64 0.15 ${tx.host.hue})">${tx.host.h[0].toUpperCase()}</span>${tx.host.h}</span>`
    + `<span class="path">${esc(tx.p)}</span>`
    + `<span class="num c-time">${tx.ms == null ? '—' : tx.ms + ' ms'}</span>`
    + `<span class="num c-size">${tx.size ? fmtSize(tx.size) : '—'}</span>`;
  return el;
}

function cipherRow(tx) {
  const el = document.createElement('div');
  el.className = 'row';
  const n = tx.p.length;
  el.innerHTML = '<span class="conn">CONNECT</span>'
    + `<span class="lock">${lockSmall}TLS</span>`
    + `<span class="host">${tx.host.h}:443</span>`
    + `<span class="ct" data-n="${n}">${cipherText(n)}</span>`
    + '<span class="ct c-time" data-n="5">' + cipherText(5) + '</span>'
    + '<span class="ct c-size" data-n="6">' + cipherText(6) + '</span>';
  return el;
}

function pushTx(tx, animate = true) {
  const pr = plainRow(tx);
  const cr = cipherRow(tx);
  for (const [box, row] of [[plainRows, pr], [cipherRows, cr]]) {
    box.prepend(row);
    while (box.children.length > MAX_ROWS) box.lastElementChild.remove();
    if (animate && !reduceMotion) {
      box.classList.remove('settle');
      box.classList.add('shift');
      void box.offsetHeight;
      box.classList.remove('shift');
      box.classList.add('settle');
    }
  }
  if (animate) pr.classList.add('fresh');
  totalCount++;
  updateCounts();
}

function updateCounts() {
  $('#tbCount').textContent = `${totalCount.toLocaleString('en-US')} requests`;
  const c = $('#sbTrack .sb-pane:last-child [data-count]');
  if (c) c.textContent = totalCount;
}

function seedTraffic() {
  plainRows.innerHTML = '';
  cipherRows.innerHTML = '';
  totalCount = randi(90, 260);
  for (let i = 0; i < 14; i++) pushTx(makeTx(space()), false);
}

let trafficTimer;
function scheduleTraffic() {
  clearTimeout(trafficTimer);
  trafficTimer = setTimeout(() => {
    if (heroVisible && !document.hidden) pushTx(makeTx(space()));
    scheduleTraffic();
  }, rand(900, 2100));
}

setInterval(() => {
  if (!heroVisible || lens.mode === 'plain' || reduceMotion) return;
  const cells = cipherRows.querySelectorAll('.ct');
  for (let i = 0; i < 14 && cells.length; i++) {
    const c = cells[(Math.random() * cells.length) | 0];
    c.textContent = cipherText(+c.dataset.n);
  }
}, 90);

const LENS_R = 90;
const LENS_MAG = 1.16;
const lens = { x: 320, y: 170, tx: 320, ty: 170, r: LENS_R, mag: LENS_MAG, inside: false, mode: 'cipher', anim: null };

viewport.addEventListener('pointermove', (e) => {
  const r = viewport.getBoundingClientRect();
  lens.tx = e.clientX - r.left;
  lens.ty = e.clientY - r.top;
  lens.inside = true;
});
viewport.addEventListener('pointerleave', () => { lens.inside = false; });

function applyLens() {
  const { x, y, r, mag } = lens;
  plainLayer.style.clipPath = `circle(${r.toFixed(1)}px at ${x.toFixed(1)}px ${y.toFixed(1)}px)`;
  plainInner.style.transformOrigin = `${x.toFixed(1)}px ${y.toFixed(1)}px`;
  plainInner.style.transform = `scale(${mag.toFixed(4)})`;
  lensEl.style.width = lensEl.style.height = `${(r * 2).toFixed(1)}px`;
  lensEl.style.transform = `translate(${(x - r).toFixed(1)}px, ${(y - r).toFixed(1)}px)`;
}

function lensFrame(t) {
  requestAnimationFrame(lensFrame);
  if (!heroVisible) return;
  if (lens.mode === 'plain' && !lens.anim) return;
  if (!lens.inside && !lens.anim && reduceMotion) {
    lens.tx = viewport.clientWidth * 0.5;
    lens.ty = viewport.clientHeight * 0.4;
  } else if (!lens.inside && !lens.anim) {
    const w = viewport.clientWidth;
    const h = viewport.clientHeight;
    const s = t / 1000;
    lens.tx = w * (0.5 + 0.3 * Math.sin(s * 0.5));
    lens.ty = h * (0.42 + 0.26 * Math.sin(s * 0.83 + 1.2));
  }
  const k = lens.anim ? 0 : lens.inside ? 0.24 : 0.05;
  lens.x += (lens.tx - lens.x) * k;
  lens.y += (lens.ty - lens.y) * k;
  if (lens.anim) {
    const a = lens.anim;
    const p = clamp((t - a.start) / a.dur, 0, 1);
    const e = easeInOut(p);
    lens.r = a.from + (a.to - a.from) * e;
    lens.mag = a.magFrom + (a.magTo - a.magFrom) * e;
    lensEl.style.opacity = a.fade(e).toFixed(3);
    if (p >= 1) { lens.anim = null; lensEl.classList.remove('anim'); lensEl.style.opacity = ''; a.done(); if (lens.mode === 'plain') return; }
  }
  applyLens();
}
requestAnimationFrame(lensFrame);

function decrypt(at) {
  if (lens.mode !== 'cipher' || lens.anim) return;
  if (at) { lens.x = lens.tx = at.x; lens.y = lens.ty = at.y; }
  const w = viewport.clientWidth;
  const h = viewport.clientHeight;
  const far = Math.hypot(Math.max(lens.x, w - lens.x), Math.max(lens.y, h - lens.y)) + 24;
  lens.mode = 'opening';
  lensEl.classList.add('anim');
  $('#decryptBtn').setAttribute('aria-pressed', 'true');
  lens.anim = {
    start: performance.now(), dur: reduceMotion ? 1 : 950, from: lens.r, to: far, magFrom: lens.mag, magTo: 1,
    fade: (e) => 1 - e * e,
    done: () => {
      lens.mode = 'plain';
      win.dataset.state = 'plain';
      plainLayer.style.clipPath = '';
      plainInner.style.transform = '';
      plainLayer.inert = false;
      document.body.classList.add('decrypted');
    },
  };
}

function encrypt() {
  if (lens.mode !== 'plain' || lens.anim) return;
  closePeek();
  const w = viewport.clientWidth;
  const h = viewport.clientHeight;
  lens.mode = 'closing';
  win.dataset.state = 'cipher';
  document.body.classList.remove('decrypted');
  lens.x = lens.tx = w / 2;
  lens.y = lens.ty = h / 2;
  lens.r = Math.hypot(w, h) / 2 + 24;
  lens.mag = 1;
  lensEl.classList.add('anim');
  lensEl.style.opacity = '0';
  plainLayer.inert = true;
  applyLens();
  $('#decryptBtn').setAttribute('aria-pressed', 'false');
  lens.anim = {
    start: performance.now(), dur: reduceMotion ? 1 : 900, from: lens.r, to: LENS_R, magFrom: 1, magTo: LENS_MAG,
    fade: (e) => e,
    done: () => { lens.mode = 'cipher'; },
  };
}

viewport.addEventListener('click', (e) => {
  if (lens.mode === 'cipher') {
    const r = viewport.getBoundingClientRect();
    decrypt({ x: e.clientX - r.left, y: e.clientY - r.top });
    return;
  }
  if (lens.mode !== 'plain') return;
  const row = e.target.closest('.plain .row');
  if (row) openPeek(+row.dataset.id, row);
});
viewport.addEventListener('keydown', (e) => {
  if (lens.mode !== 'plain' || (e.key !== 'Enter' && e.key !== ' ')) return;
  const row = e.target.closest('.plain .row');
  if (!row) return;
  e.preventDefault();
  openPeek(+row.dataset.id, row);
});
$('#decryptBtn').addEventListener('click', () => (lens.mode === 'plain' ? encrypt() : decrypt()));

const peek = $('#peek');
let peekTx = null;
let peekTab = 'response';

function highlightJSON(obj) {
  return escText(JSON.stringify(obj, null, 2)).replace(
    /("(?:\\.|[^"\\])*")(\s*:)?|\b(true|false|null)\b|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?/g,
    (m, str, colon, lit) => {
      if (str) return colon ? `<span class="j-k">${str}</span>${colon}` : `<span class="j-s">${str}</span>`;
      if (lit) return `<span class="j-b">${m}</span>`;
      return `<span class="j-n">${m}</span>`;
    },
  );
}

function bodyFor(tx) {
  const d = tx.data;
  if (d === null) return `<span class="hv">${tx.s} ${STATUS_TEXT[tx.s]} — no body</span>`;
  if (typeof d === 'object') return highlightJSON(d);
  if (d === 'javascript') return `<span class="hv">// application/javascript · ${fmtSize(tx.size)}</span>\n(()=>{"use strict";var e={},t=function(n){return e[n]||(e[n]={exports:{}})};\n  t(19).exports=function(){return fetch("/v1/me",{credentials:"include"})};\n  …`;
  if (d === 'image') return `<span class="hv">image/${tx.p.endsWith('webp') ? 'webp' : 'jpeg'} · ${tx.size ? fmtSize(tx.size) : 'cached'}</span>\n\n<span class="masked">[binary data]</span>`;
  if (d === 'font') return `<span class="hv">font/woff2 · ${fmtSize(tx.size)}</span>\n\n<span class="masked">[binary data]</span>`;
  if (d === 'ws') return `<span class="hv">101 Switching Protocols · WebSocket</span>\n\n<span class="j-s">↑</span> {"type":"hello","v":3}\n<span class="j-k">↓</span> {"type":"ready","session":"rt_77a"}\n<span class="j-s">↑</span> {"type":"subscribe","room":"feed"}`;
  return '';
}

function headersFor(tx) {
  const ct = typeof tx.data === 'object' && tx.data ? 'application/json; charset=utf-8' : tx.data === 'javascript' ? 'application/javascript' : tx.data === 'image' ? 'image/webp' : 'application/octet-stream';
  const req = [
    [':method', tx.m], [':authority', tx.host.h], [':path', tx.p],
    ['user-agent', tx.sp.ua], ['accept', typeof tx.data === 'object' ? 'application/json' : '*/*'],
    ['authorization', '<span class="masked">Bearer ••••••••••••</span>'],
  ];
  const res = [[':status', tx.s], ['content-type', ct], ['content-length', tx.size], ['date', new Date().toUTCString()], ['server', 'envoy']];
  const fmt = (rows) => rows.map(([k, v]) => `<span class="hk">${k}</span>: <span class="hv">${String(v).startsWith('<span') ? v : esc(v)}</span>`).join('\n');
  return `<span class="hv">// Request</span>\n${fmt(req)}\n\n<span class="hv">// Response</span>\n${fmt(res)}`;
}

function renderPeek() {
  const tx = peekTx;
  if (!tx) return;
  const method = tx.s === 101 ? 'WS' : tx.m;
  const badge = $('#peekMethod');
  badge.textContent = method;
  badge.className = `m-badge m-${method.toLowerCase()}`;
  $('#peekUrl').textContent = `https://${tx.host.h}${tx.p}`;
  $('#peekMeta').innerHTML = `<span>Status <b class="s${String(tx.s)[0]}">${tx.s} ${STATUS_TEXT[tx.s]}</b></span>`
    + `<span>Time <b>${tx.ms == null ? 'open' : tx.ms + ' ms'}</b></span>`
    + `<span>Size <b>${tx.size ? fmtSize(tx.size) : '—'}</b></span><span>Protocol <b>${tx.s === 101 ? 'HTTP/1.1' : 'HTTP/2'}</b></span>`;
  $('#peekBody').innerHTML = peekTab === 'response' ? bodyFor(tx) : headersFor(tx);
  $$('#peekTabs button').forEach((b) => b.setAttribute('aria-selected', String(b.dataset.tab === peekTab)));
}
function openPeek(id, row) {
  peekTx = txs.get(id);
  if (!peekTx) return;
  $$('.plain .row.selected').forEach((r) => r.classList.remove('selected'));
  row?.classList.add('selected');
  renderPeek();
  peek.classList.add('open');
  peek.setAttribute('aria-hidden', 'false');
}
function closePeek() {
  peek.classList.remove('open');
  peek.setAttribute('aria-hidden', 'true');
  $$('.plain .row.selected').forEach((r) => r.classList.remove('selected'));
}
$('#peekClose').addEventListener('click', (e) => { e.stopPropagation(); closePeek(); });
peek.addEventListener('click', (e) => e.stopPropagation());
$$('#peekTabs button').forEach((b) => b.addEventListener('click', () => { peekTab = b.dataset.tab; renderPeek(); }));

function sidebarHTML(sp) {
  const item = (icon, label, extra = '', active = false) => `<div class="sb-item${active ? ' active' : ''}">${icon}<span>${label}</span>${extra}</div>`;
  return `<div class="sb-space"><span class="space-glyph"></span>${sp.name}</div>`
    + item(ICON.traffic, 'All Traffic', `<span class="count" data-count>${totalCount}</span>`, true)
    + item(ICON.pause, 'Breakpoints', '<span class="badge">1</span>')
    + item(ICON.file, 'Map Local')
    + item(ICON.rewrite, 'Rewrite')
    + item(ICON.session, 'Sessions')
    + item(ICON.folder, 'Collections')
    + '<div class="sb-label">Hosts</div>'
    + sp.hosts.map((h) => `<div class="sb-item"><span class="fav" style="background:oklch(0.64 0.15 ${h.hue})">${h.h[0].toUpperCase()}</span><span>${h.h}</span></div>`).join('');
}

function renderSidebar(dir) {
  const track = $('#sbTrack');
  const panes = [...track.children];
  panes.slice(0, -1).forEach((p) => p.remove());
  const old = track.lastElementChild;
  const pane = document.createElement('div');
  pane.className = 'sb-pane';
  pane.innerHTML = sidebarHTML(space());
  track.appendChild(pane);
  if (!old) return;
  if (reduceMotion || !dir) { old.remove(); return; }
  const ease = 'cubic-bezier(.2,.8,.2,1)';
  old.animate([{ transform: 'translateX(0)', opacity: 1 }, { transform: `translateX(${-dir * 45}%)`, opacity: 0 }], { duration: 420, easing: ease, fill: 'forwards' }).onfinish = () => old.remove();
  pane.animate([{ transform: `translateX(${dir * 45}%)`, opacity: 0 }, { transform: 'none', opacity: 1 }], { duration: 560, easing: ease });
}

function renderSpaceDots() {
  const dots = SPACES.map((s, i) => `<button class="sb-dot" type="button" role="tab" aria-selected="${i === spaceIdx}" aria-label="${s.name}" data-i="${i}"><i></i></button>`).join('');
  $('#sbSpaces').innerHTML = dots;
  $('#mobileSpaces').innerHTML = dots;
  $('#tcSpaces').innerHTML = SPACES.map((s, i) => {
    const [a, b] = swatch(s);
    return `<button class="tc-space" type="button" role="tab" aria-selected="${i === spaceIdx}" data-i="${i}" style="--sa:${a};--sb:${b}"><i></i>${s.name}</button>`;
  }).join('');
}
function updateSpaceSwatches() {
  $$('#tcSpaces .tc-space').forEach((el, i) => {
    const [a, b] = swatch(SPACES[i]);
    el.style.setProperty('--sa', a);
    el.style.setProperty('--sb', b);
  });
}
document.addEventListener('click', (e) => {
  const d = e.target.closest('.sb-dot, .tc-space');
  if (d) switchSpace(+d.dataset.i);
});

function switchSpace(i, dir) {
  i = (i + SPACES.length) % SPACES.length;
  if (i === spaceIdx) return;
  const d = dir ?? (Math.sign(i - spaceIdx) || 1);
  spaceIdx = i;
  store.set('space', i);
  closePeek();
  seedTraffic();
  renderSidebar(d);
  $('#tbSpace').textContent = space().name;
  if (!reduceMotion) {
    const ease = 'cubic-bezier(.2,.8,.2,1)';
    [plainRows, cipherRows].forEach((b) => b.animate([{ opacity: 0, transform: `translateX(${d * 28}px)` }, { opacity: 1, transform: 'none' }], { duration: 480, easing: ease }));
    const hud = $('#spaceHud');
    $('#spaceHudName').textContent = space().name;
    hud.classList.remove('show');
    void hud.offsetWidth;
    hud.classList.add('show');
  }
  $$('.sb-dot, #tcSpaces .tc-space').forEach((el) => el.setAttribute('aria-selected', String(+el.dataset.i === i)));
  renderMini();
  applyTheme(space());
  editor.reopen();
}

let swipeAcc = 0;
let swipeLock = false;
let swipeIdle;
win.addEventListener('wheel', (e) => {
  if (Math.abs(e.deltaX) <= Math.abs(e.deltaY) * 1.2) return;
  if (e.target.closest('.peek')) return;
  e.preventDefault();
  clearTimeout(swipeIdle);
  swipeIdle = setTimeout(() => { swipeAcc = 0; swipeLock = false; const p = $('#sbTrack').lastElementChild; if (p) p.style.transform = ''; }, 180);
  if (swipeLock) return;
  swipeAcc += e.deltaX;
  const pane = $('#sbTrack').lastElementChild;
  if (pane) pane.style.transform = `translateX(${clamp(-swipeAcc * 0.35, -40, 40)}px)`;
  if (Math.abs(swipeAcc) > 90) {
    const dir = Math.sign(swipeAcc);
    if (pane) pane.style.transform = '';
    swipeLock = true;
    swipeAcc = 0;
    switchSpace(spaceIdx + dir, dir);
  }
}, { passive: false });

let touchStart = null;
win.addEventListener('touchstart', (e) => {
  const t = e.touches[0];
  touchStart = e.target.closest('.peek') ? null : { x: t.clientX, y: t.clientY };
}, { passive: true });
win.addEventListener('touchend', (e) => {
  if (!touchStart) return;
  const t = e.changedTouches[0];
  const dx = t.clientX - touchStart.x;
  const dy = t.clientY - touchStart.y;
  touchStart = null;
  if (Math.abs(dx) > 60 && Math.abs(dy) < 50) switchSpace(spaceIdx - Math.sign(dx), -Math.sign(dx));
}, { passive: true });

new IntersectionObserver(([entry]) => { heroVisible = entry.isIntersecting; }, { threshold: 0.02 }).observe(win);

function renderMini() {
  const sp = space();
  const item = (icon, label, active = false) => `<div class="sb-item${active ? ' active' : ''}">${icon}<span>${label}</span></div>`;
  $('#miniSide').innerHTML = `<div class="sb-space"><span class="space-glyph"></span>${sp.name}</div>`
    + item(ICON.traffic, 'All Traffic', true) + item(ICON.pause, 'Breakpoints') + item(ICON.file, 'Map Local')
    + item(ICON.rewrite, 'Rewrite') + item(ICON.session, 'Sessions')
    + '<div class="sb-label">Hosts</div>'
    + sp.hosts.slice(0, 3).map((h) => `<div class="sb-item"><span class="fav" style="background:oklch(0.64 0.15 ${h.hue})">${h.h[0].toUpperCase()}</span><span>${h.h}</span></div>`).join('');
}

let liveFrame = 0;
editor = createEditor($('#themeEditor'), {
  get: () => space().theme,
  set: (t, opts = {}) => {
    space().theme = t;
    if (opts.live) {
      liveFrame ||= requestAnimationFrame(() => {
        liveFrame = 0;
        applyTheme(space(), true);
        editor.render();
      });
      return;
    }
    cancelAnimationFrame(liveFrame);
    liveFrame = 0;
    applyTheme(space());
    editor.render();
    saveThemes();
  },
  dark: isDark,
  mode: () => mode,
  setMode,
});

const tcStage = $('#tcStage');
new ResizeObserver(() => {
  const k = Math.min(1, tcStage.clientWidth / 548);
  tcStage.style.setProperty('--tcs', k.toFixed(4));
  tcStage.style.setProperty('--tcx', `${Math.max(0, (tcStage.clientWidth - 548 * k) / 2).toFixed(1)}px`);
  tcStage.style.height = `${(560 * k).toFixed(1)}px`;
}).observe(tcStage);
new ResizeObserver(paintWindows).observe(win);

function shuffle() {
  const t = space().theme;
  const count = randi(1, 3);
  space().theme = { ...t, hue: Math.random(), l: rand(0.55, 0.8), s: rand(0.55, 0.95), ps: null, count, wheel: count > 1 && Math.random() < 0.5 ? 1 : 0 };
  applyTheme(space());
  saveThemes();
  editor.reopen();
}

const bpEditor = $('#bpEditor');
const phone = $('#phoneScreen');
const packet = $('#packet');
const bp = { state: 'idle', status: 200, messageEdited: false };
const BP_DEFAULTS = {
  200: { status: 'succeeded', message: 'Thanks, your order is on its way.' },
  402: { status: 'declined', message: 'Your card was declined.' },
  500: { status: 'error', message: 'Payment service is unavailable.' },
};
const ceVal = (k) => $(`#bpJson [data-k="${k}"]`).textContent.trim();

function setBpState(state, pill) {
  bp.state = state;
  bpEditor.dataset.state = state;
  $('#bpPillText').textContent = pill;
  const paused = state === 'paused';
  $('#bpResume').disabled = !paused;
  $('#bpAbort').disabled = !paused;
}

function phoneCart() {
  phone.innerHTML = `<div class="app">
    <h4>Your bag</h4><p class="sub">2 items · Tidal Store</p>
    <div class="cart-item"><span class="thumb" style="--t1:oklch(0.38 0.03 260);--t2:oklch(0.2 0.02 260)"></span><div><b>Heavy tee</b><span>Black · M</span></div><span class="price">$29.00</span></div>
    <div class="cart-item"><span class="thumb" style="--t1:oklch(0.72 0.1 130);--t2:oklch(0.5 0.08 140)"></span><div><b>Field cap</b><span>Olive</span></div><span class="price">$20.00</span></div>
    <div class="total"><span>Total</span><span>$49.00</span></div>
    <button class="pay" type="button" id="payBtn">Pay $49.00</button>
  </div>`;
  $('#payBtn').addEventListener('click', startCheckout);
}

function travel(from, to) {
  const a = packet.animate(
    [{ left: from, opacity: 0, transform: 'scale(0.6)' }, { opacity: 1, transform: 'scale(1)', offset: 0.18 }, { opacity: 1, transform: 'scale(1)', offset: 0.82 }, { left: to, opacity: 0, transform: 'scale(0.6)' }],
    { duration: reduceMotion ? 1 : 820, easing: 'cubic-bezier(.45,0,.2,1)' },
  );
  return a.finished;
}

async function startCheckout() {
  if (bp.state !== 'idle') return;
  $('#payBtn')?.classList.add('tapped');
  setBpState('outbound', 'Request sent');
  await sleep(220);
  phone.innerHTML = '<div class="app app-center"><div class="spinner"></div><p>Processing payment…</p></div>';
  await travel('100%', '0%');
  setBpState('paused', 'Paused · response breakpoint');
}

async function resume(aborted = false) {
  if (bp.state !== 'paused') return;
  document.activeElement?.blur?.();
  const vals = { amount: parseInt(ceVal('amount').replace(/[^\d-]/g, ''), 10) || 0, currency: ceVal('currency') || 'usd', message: ceVal('message') };
  setBpState('sent', aborted ? 'Aborted' : `Resumed · ${bp.status}`);
  await travel('0%', '100%');
  showResult(aborted ? 'abort' : bp.status, vals);
}

function money(amount, currency) {
  try {
    const f = new Intl.NumberFormat('en-US', { style: 'currency', currency: currency.toUpperCase() });
    return f.format(amount / 10 ** f.resolvedOptions().maximumFractionDigits);
  } catch { return `${(amount / 100).toFixed(2)} ${currency}`; }
}

function showResult(kind, v) {
  const check = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg>';
  const card = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><rect x="3" y="6" width="18" height="12" rx="2.5"/><path d="M3 10h18M7 15h3"/></svg>';
  const bang = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M12 7v6M12 17h.01"/></svg>';
  const screens = {
    200: ['r-ok', check, `Paid ${esc(money(v.amount, v.currency))}`, v.message, 'ch_3Pq9xL · HTTP 200'],
    402: ['r-warn', card, 'Payment declined', v.message, 'HTTP 402'],
    500: ['r-err', bang, 'Something went wrong', v.message, 'HTTP 500'],
    abort: ['r-err', bang, 'Connection lost', 'The request was aborted in Lens.', 'NSURLErrorNetworkConnectionLost'],
  };
  const [cls, icon, title, msg, tiny] = screens[kind];
  phone.innerHTML = `<div class="app app-center"><div class="result-icon ${cls}">${icon}</div><h4>${title}</h4><p>${esc(msg)}</p><span class="tiny">${esc(tiny)}</span><button class="again" type="button">Try again</button></div>`;
  $('.again', phone).addEventListener('click', () => { setBpState('idle', 'Waiting for a request'); phoneCart(); });
}

$$('#bpStatus button').forEach((b) => b.addEventListener('click', () => {
  bp.status = +b.dataset.status;
  $$('#bpStatus button').forEach((x) => x.setAttribute('aria-checked', String(x === b)));
  const d = BP_DEFAULTS[bp.status];
  $('#bpJson [data-k="status"]').textContent = d.status;
  if (!bp.messageEdited) $('#bpJson [data-k="message"]').textContent = d.message;
}));
$('#bpJson [data-k="message"]').addEventListener('input', () => { bp.messageEdited = true; });
$$('#bpJson .ce').forEach((el) => {
  // Firefox: before 136 it throws on plaintext-only and keeps `true`.
  try { el.contentEditable = 'plaintext-only'; } catch { el.contentEditable = 'true'; }
  el.addEventListener('paste', (e) => {
    e.preventDefault();
    const text = e.clipboardData.getData('text/plain').replace(/\s*\n\s*/g, ' ');
    document.execCommand('insertText', false, text);
  });
  el.addEventListener('keydown', (e) => {
    if (e.key !== 'Enter') return;
    e.preventDefault();
    if (e.metaKey || e.ctrlKey) resume(); else el.blur();
  });
});
$('#bpResume').addEventListener('click', () => resume());
$('#bpAbort').addEventListener('click', () => resume(true));
phoneCart();

const onScreen = new WeakMap();
const cardWatcher = new IntersectionObserver((entries) => entries.forEach((en) => onScreen.set(en.target, en.isIntersecting)));
const seen = (el) => !document.hidden && onScreen.get(el) === true;

$$('.card').forEach((c) => c.addEventListener('pointermove', (e) => {
  const r = c.getBoundingClientRect();
  c.style.setProperty('--mx', `${e.clientX - r.left}px`);
  c.style.setProperty('--my', `${e.clientY - r.top}px`);
}));

const mlScreen = $('#mlScreen');
const mlDrop = $('#mlDrop');
const POST_HUES = [20, 160, 280, 60, 220, 330, 100, 250, 0];
function renderFeed(file) {
  const posts = (n) => Array.from({ length: n }, (_, i) => `<div class="post" style="--pa:oklch(0.72 0.13 ${POST_HUES[i % 9]});--pb:oklch(0.6 0.14 ${POST_HUES[(i + 3) % 9]});animation-delay:${i * 45}ms"><i></i><span></span></div>`).join('');
  const body = {
    'feed.json': posts(3),
    'feed-empty.json': '<div class="mini-empty"><b>☁︎</b>Nothing here yet.<br>Follow someone to fill your feed.</div>',
    'feed-long.json': posts(9),
    'feed-500.json': '<div class="mini-empty"><b>⚠︎</b>Couldn’t load the feed.<br><span class="mono">HTTP 500</span></div>',
  }[file];
  mlScreen.innerHTML = `<h5>Feed</h5>${body}`;
}
function setFile(file) {
  mlDrop.textContent = file;
  mlDrop.classList.remove('swap');
  void mlDrop.offsetWidth;
  mlDrop.classList.add('swap');
  $$('.file-chip').forEach((c) => c.classList.toggle('current', c.dataset.file === file));
  renderFeed(file);
}
$$('.file-chip').forEach((c) => {
  c.addEventListener('click', () => setFile(c.dataset.file));
  c.addEventListener('dragstart', (e) => { e.dataTransfer.setData('text/plain', c.dataset.file); e.dataTransfer.effectAllowed = 'copy'; });
});
const FEED_FILES = $$('.file-chip').map((c) => c.dataset.file);
const mlRule = $('#mlRule');
mlRule.addEventListener('dragover', (e) => { e.preventDefault(); mlDrop.classList.add('over'); });
mlRule.addEventListener('dragleave', () => mlDrop.classList.remove('over'));
mlRule.addEventListener('drop', (e) => {
  e.preventDefault();
  mlDrop.classList.remove('over');
  const f = e.dataTransfer.getData('text/plain');
  if (FEED_FILES.includes(f)) setFile(f);
});
setFile('feed.json');

const rwLines = $$('#rewrite .rw-line');
let rwStep = 0;
cardWatcher.observe($('#rewrite'));
setInterval(() => {
  if (!seen($('#rewrite'))) return;
  if (rwStep < rwLines.length) rwLines[rwStep].classList.add('on');
  else if (rwStep === rwLines.length + 2) { rwLines.forEach((l) => l.classList.remove('on')); rwStep = -1; }
  rwStep++;
}, 1100);

const waterfall = $('#waterfall');
const WF = [[0, 18], [4, 30], [10, 12], [14, 44, 1], [22, 20], [30, 36], [41, 15], [52, 28], [63, 22], [70, 26]];
waterfall.insertAdjacentHTML('afterbegin', WF.map(([l, w, e], i) => `<div class="wf-row"><span class="wf-bar${e ? ' e' : ''}" style="left:${l}%;width:${w}%;transition-delay:${i * 60}ms"></span></div>`).join(''));
waterfall.addEventListener('pointermove', (e) => {
  const r = waterfall.getBoundingClientRect();
  const x = clamp(e.clientX - r.left, 12, r.width - 12);
  $('#scrub').style.left = `${x}px`;
  $('#scrubT').textContent = `${Math.round(((x - 12) / (r.width - 24)) * 1840)} ms`;
});

(() => {
  const N = 25;
  let seed = 7;
  const rnd = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
  const finder = (x, y) => {
    for (const [ox, oy] of [[0, 0], [N - 7, 0], [0, N - 7]]) {
      const dx = x - ox; const dy = y - oy;
      if (dx >= 0 && dx < 7 && dy >= 0 && dy < 7) return { on: dx === 0 || dy === 0 || dx === 6 || dy === 6 || (dx >= 2 && dx <= 4 && dy >= 2 && dy <= 4) };
      if (dx >= -1 && dx <= 7 && dy >= -1 && dy <= 7) return { on: false };
    }
    return null;
  };
  let rects = '';
  for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
    const f = finder(x, y);
    const on = f ? f.on : (x === 6 || y === 6) ? (x + y) % 2 === 0 : rnd() < 0.5;
    if (on) rects += `<rect x="${x}" y="${y}" width="1" height="1"/>`;
  }
  $('#qr').innerHTML = rects;
})();

const framesEl = $('#frames');
const FRAMES = [
  ['up', '{"type":"subscribe","room":"feed"}'], ['down', '{"type":"post.created","id":"p_312"}'],
  ['down', '{"type":"like","post":"p_311","count":43}'], ['up', '{"type":"ping"}'], ['down', '{"type":"pong"}'],
  ['down', '{"type":"typing","user":"ari"}'], ['up', '{"type":"read","upto":"p_312"}'],
];
let frameI = 0;
function pushFrame() {
  const [dir, text] = FRAMES[frameI++ % FRAMES.length];
  const t = new Date();
  const el = document.createElement('div');
  el.className = `frame ${dir}`;
  el.innerHTML = `<span class="dir">${dir === 'up' ? '↑' : '↓'}</span><span>${esc(text)}</span><span class="t">${t.toTimeString().slice(0, 8)}</span>`;
  framesEl.prepend(el);
  while (framesEl.children.length > 7) framesEl.lastElementChild.remove();
}
for (let i = 0; i < 4; i++) pushFrame();
cardWatcher.observe(framesEl);
setInterval(() => { if (seen(framesEl)) pushFrame(); }, 1300);

(async () => {
  const cs = $('#crashsafe');
  const app = $('#csApp');
  const proxy = $('#csProxy');
  cardWatcher.observe(cs);
  for (;;) {
    while (!seen(cs)) await sleep(400);
    cs.dataset.state = 'on'; app.textContent = S().csRunning; proxy.textContent = S().csOn;
    await sleep(2800);
    cs.dataset.state = 'crashed'; app.textContent = S().csCrashed;
    await sleep(700);
    cs.dataset.state = 'restored'; proxy.textContent = S().csRestored;
    await sleep(3000);
  }
})();

const term = $('#term');
const SCRIPT = [
  { t: 'user', text: () => S().termUser },
  { t: 'call', tool: 'summarize_traffic', args: '{"host":"pay.tidal.dev"}' },
  { t: 'res', html: '48 transactions · <span class="err">2 errors</span> · p95 812 ms' },
  { t: 'call', tool: 'list_transactions', args: '{"host":"pay.tidal.dev","status":"4xx"}' },
  { t: 'res', html: '#2041  POST /v1/checkout  <span class="err">422</span>\n#2044  POST /v1/checkout  <span class="err">422</span>' },
  { t: 'call', tool: 'get_transaction', args: '{"id":2041}' },
  { t: 'res', html: 'request   {"amount":4900,"currency":"USD"}\nresponse  {"error":"currency must be lowercase"}' },
  { t: 'answer', html: () => S().termAnswer },
];
let termRun = 0;
async function runTerminal() {
  const run = ++termRun;
  const alive = () => run === termRun;
  term.innerHTML = '';
  const line = (cls, html = '') => { const el = document.createElement('div'); el.className = `t-line ${cls}`; el.innerHTML = html; term.appendChild(el); return el; };
  for (const step of SCRIPT) {
    if (!alive()) return;
    if (step.t === 'user') {
      const el = line('t-user');
      const caret = '<span class="caret"></span>';
      const text = step.text();
      for (let i = 1; i <= text.length; i++) {
        if (!alive()) return;
        el.innerHTML = esc(text.slice(0, i)) + caret;
        await sleep(reduceMotion ? 0 : rand(18, 42));
      }
      el.innerHTML = esc(text);
      await sleep(500);
    } else if (step.t === 'call') {
      line('t-call', `<span class="dot">●</span><span class="tool">lens · ${step.tool}</span><span class="args">${esc(step.args)}</span>`);
      await sleep(reduceMotion ? 0 : 650);
    } else if (step.t === 'res') {
      line('t-res', step.html);
      await sleep(reduceMotion ? 0 : 700);
    } else {
      const el = line('t-answer');
      const words = step.html().split(/(\s+)/);
      for (let i = 1; i <= words.length; i++) {
        if (!alive()) return;
        el.innerHTML = words.slice(0, i).join('');
        await sleep(reduceMotion ? 0 : 28);
      }
    }
  }
}
let termStarted = false;
new IntersectionObserver(([e]) => { if (e.isIntersecting && !termStarted) { termStarted = true; runTerminal(); } }, { threshold: 0.4 }).observe(term);
$('#replay').addEventListener('click', runTerminal);

$$('#installTabs button').forEach((b) => b.addEventListener('click', () => {
  $$('#installTabs button').forEach((x) => x.setAttribute('aria-selected', String(x === b)));
  const btn = $('#installCmd');
  btn.dataset.copy = b.dataset.cmd;
  $('.copy-text', btn).textContent = b.dataset.cmd;
}));

const go = (sel) => $(sel)?.scrollIntoView({ behavior: reduceMotion ? 'auto' : 'smooth', block: 'start' });
function commands() {
  const L = S();
  const E = STR.en;
  const cmd = (id, key, kind, icon, run) => ({ id, title: L[key], alias: E[key], kind: L[kind], icon, run });
  return [
    ...SPACES.map((sp, i) => ({ id: `space-${sp.id}`, title: L.switchTo(sp.name), alias: E.switchTo(sp.name), kind: L.kSpace, keys: ['⌃', String(i + 1)], swatch: swatch(sp), run: () => switchSpace(i) })),
    cmd('decrypt', 'cDecrypt', 'kDemo', ICON.unlock, () => { go('#top'); setTimeout(() => decrypt(), 400); }),
    cmd('encrypt', 'cEncrypt', 'kDemo', ICON.lock, () => { go('#top'); setTimeout(encrypt, 400); }),
    cmd('pay', 'cPay', 'kDemo', ICON.pause, () => { go('#breakpoints'); setTimeout(startCheckout, 700); }),
    cmd('agent', 'cAgent', 'kDemo', ICON.terminal, () => { go('#agents'); runTerminal(); }),
    cmd('shuffle', 'cShuffle', 'kTheme', ICON.dice, shuffle),
    cmd('light', 'cLight', 'kTheme', ICON.sun, () => setMode('light')),
    cmd('dark', 'cDark', 'kTheme', ICON.moon, () => setMode('dark')),
    cmd('auto', 'cAuto', 'kTheme', ICON.auto, () => setMode('auto')),
    cmd('lang', 'cLangOther', 'kLanguage', ICON.globe, () => setLang(lang === 'ko' ? 'en' : 'ko', true)),
    cmd('go-spaces', 'cGoSpaces', 'kSection', ICON.arrow, () => go('#spaces')),
    cmd('go-bp', 'cGoBp', 'kSection', ICON.arrow, () => go('#breakpoints')),
    cmd('go-toolkit', 'cGoToolkit', 'kSection', ICON.arrow, () => go('#toolkit')),
    cmd('go-agents', 'cGoAgents', 'kSection', ICON.arrow, () => go('#agents')),
    cmd('brew', 'cBrew', 'kAction', ICON.copy, () => copy(BREW)),
    cmd('mcp', 'cMcp', 'kAction', ICON.copy, () => copy(MCP_CLAUDE)),
    cmd('download', 'cDownload', 'kAction', ICON.download, () => { location.href = DOWNLOAD_URL; }),
  ];
}

function fuzzy(q, s) {
  const t = s.toLowerCase();
  let qi = 0; let score = 0; let run = 0; const idx = [];
  for (let i = 0; i < t.length && qi < q.length; i++) {
    if (t[i] === q[qi]) {
      let b = 1;
      if (i === 0 || /[\s:\-/]/.test(t[i - 1])) b += 3;
      if (run) b += 2;
      score += b; run = 1; idx.push(i); qi++;
    } else run = 0;
  }
  return qi === q.length ? { score: score - t.length * 0.02, idx } : null;
}
const markMatches = (s, idx) => [...s].map((ch, i) => (idx.includes(i) ? `<mark>${esc(ch)}</mark>` : esc(ch))).join('');

let cmdSeq = 0;
function createCommandBar(host, { onClose } = {}) {
  const uid = ++cmdSeq;
  host.innerHTML = `<div class="cmdbar">
    <div class="cmd-input">${ICON.search}<input type="text" role="combobox" aria-expanded="true" aria-controls="cmdList${uid}" aria-autocomplete="list" autocomplete="off" spellcheck="false"></div>
    <div class="cmd-list" id="cmdList${uid}" role="listbox" aria-label="Commands"></div>
    <div class="cmd-foot"></div>
  </div>`;
  const input = $('input', host);
  const list = $('.cmd-list', host);
  let items = [];
  let sel = 0;

  function render() {
    const L = S();
    input.placeholder = L.cmdPlaceholder;
    $('.cmd-foot', host).innerHTML = `<span><kbd>↑↓</kbd>${L.cmdMove}</span><span><kbd>↩</kbd>${L.cmdRun}</span><span><kbd>esc</kbd>${onClose ? L.cmdClose : L.cmdClear}</span>`;
    const q = input.value.trim().toLowerCase();
    const all = commands();
    let groups;
    if (!q) {
      const recentIds = store.get('recents', []);
      const recent = recentIds.map((id) => all.find((c) => c.id === id)).filter(Boolean).slice(0, 4);
      const rest = all.filter((c) => !recent.includes(c)).slice(0, 8);
      groups = [[L.cmdRecent, recent.map((c) => ({ c, idx: [] }))], [L.cmdSuggestions, rest.map((c) => ({ c, idx: [] }))]];
    } else {
      const ranked = all.map((c) => {
        const own = fuzzy(q, c.title);
        const alias = c.alias !== c.title ? fuzzy(q, c.alias) : null;
        const m = own && (!alias || own.score >= alias.score) ? own : alias ? { score: alias.score, idx: [] } : null;
        return { c, m };
      }).filter((x) => x.m).sort((a, b) => b.m.score - a.m.score).map((x) => ({ c: x.c, idx: x.m.idx }));
      groups = [[null, ranked]];
    }
    items = groups.flatMap(([, g]) => g);
    sel = clamp(sel, 0, Math.max(0, items.length - 1));
    if (!items.length) { list.innerHTML = `<div class="cmd-empty">${L.cmdEmpty}</div>`; input.removeAttribute('aria-activedescendant'); return; }
    let n = 0;
    list.innerHTML = groups.filter(([, g]) => g.length).map(([label, g]) => (label ? `<div class="cmd-group">${label}</div>` : '') + g.map(({ c, idx }) => {
      const i = n++;
      const ic = c.swatch ? `<span class="ic sw" style="--sa:${c.swatch[0]};--sb:${c.swatch[1]}"></span>` : `<span class="ic">${c.icon}</span>`;
      const keys = c.keys ? `<span class="keys">${c.keys.map((k) => `<kbd>${k}</kbd>`).join('')}</span>` : '';
      return `<button type="button" class="cmd-row" role="option" id="cmd${uid}-${i}" data-i="${i}" aria-selected="${i === sel}" tabindex="-1">${ic}<span class="title">${markMatches(c.title, idx)}</span><span class="kind">${c.kind}</span>${keys}</button>`;
    }).join('')).join('');
    input.setAttribute('aria-activedescendant', `cmd${uid}-${sel}`);
  }
  function select(i) {
    if (!items.length) return;
    sel =(i + items.length) % items.length;
    $$('.cmd-row', list).forEach((r) => r.setAttribute('aria-selected', String(+r.dataset.i === sel)));
    input.setAttribute('aria-activedescendant', `cmd${uid}-${sel}`);
    $(`.cmd-row[data-i="${sel}"]`, list)?.scrollIntoView({ block: 'nearest' });
  }
  function runAt(i) {
    const item = items[i];
    if (!item) return;
    const recents = [item.c.id, ...store.get('recents', []).filter((id) => id !== item.c.id)].slice(0, 8);
    store.set('recents', recents);
    if (onClose) onClose();
    else { input.value = ''; sel = 0; render(); }
    item.c.run();
  }
  input.addEventListener('input', () => { sel = 0; render(); });
  input.addEventListener('keydown', (e) => {
    if (e.key === 'ArrowDown' || (e.ctrlKey && e.key === 'n')) { e.preventDefault(); select(sel + 1); }
    else if (e.key === 'ArrowUp' || (e.ctrlKey && e.key === 'p')) { e.preventDefault(); select(sel - 1); }
    else if (e.key === 'Enter') { e.preventDefault(); runAt(sel); }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); if (onClose) onClose(); else { input.value = ''; render(); input.blur(); } }
    else if (e.key === 'Tab' && onClose) e.preventDefault();
  });
  list.addEventListener('pointermove', (e) => { const r = e.target.closest('.cmd-row'); if (r && +r.dataset.i !== sel) select(+r.dataset.i); });
  list.addEventListener('click', (e) => { const r = e.target.closest('.cmd-row'); if (r) runAt(+r.dataset.i); });
  render();
  return { input, render, reset() { input.value = ''; sel = 0; render(); } };
}

const inlineBar = createCommandBar($('#cmdInline'));
const overlay = $('#cmdOverlay');
let lastFocus = null;
const modalBar = createCommandBar($('#cmdModal'), { onClose: closeCommand });
function openCommand() {
  lastFocus = document.activeElement;
  modalBar.reset();
  overlay.hidden = false;
  modalBar.input.focus();
}
function closeCommand() {
  overlay.hidden = true;
  lastFocus?.focus?.({ preventScroll: true });
}
overlay.addEventListener('pointerdown', (e) => { if (e.target === overlay) closeCommand(); });
$$('[data-open-command]').forEach((b) => b.addEventListener('click', openCommand));

document.addEventListener('keydown', (e) => {
  const k = e.key.toLowerCase();
  if ((e.metaKey || e.ctrlKey) && (k === 'l' || k === 'k')) {
    e.preventDefault();
    if (overlay.hidden) openCommand(); else closeCommand();
    return;
  }
  if (e.key === 'Escape') {
    if (!overlay.hidden) { closeCommand(); return; }
    if (peek.classList.contains('open')) closePeek();
    return;
  }
  if (e.ctrlKey && !e.metaKey && /^[1-4]$/.test(e.key)) { e.preventDefault(); switchSpace(+e.key - 1); return; }
  if ((e.metaKey || e.ctrlKey) && e.key === 'Enter' && bp.state === 'paused') { e.preventDefault(); resume(); }
});

const cta = $('#download');
const tile = $('.icon-tile');
cta.addEventListener('pointermove', (e) => {
  if (reduceMotion) return;
  const r = tile.getBoundingClientRect();
  const dx = (e.clientX - (r.left + r.width / 2)) / (window.innerWidth / 2);
  const dy = (e.clientY - (r.top + r.height / 2)) / (window.innerHeight / 2);
  tile.style.setProperty('--ry', `${clamp(dx * 22, -22, 22)}deg`);
  tile.style.setProperty('--rx', `${clamp(-dy * 22, -22, 22)}deg`);
  tile.style.setProperty('--sx', `${50 + dx * 60}%`);
  tile.style.setProperty('--sy', `${40 + dy * 60}%`);
});
cta.addEventListener('pointerleave', () => { tile.style.setProperty('--rx', '0deg'); tile.style.setProperty('--ry', '0deg'); });

const nav = $('#nav');
const onScroll = () => nav.classList.toggle('scrolled', scrollY > 12);
addEventListener('scroll', onScroll, { passive: true });
onScroll();
const navLinks = $$('.nav-links a');
const markNav = (id) => navLinks.forEach((a) => (a.getAttribute('href') === id ? a.setAttribute('aria-current', 'true') : a.removeAttribute('aria-current')));
['.hero', '#spaces', '#breakpoints', '#toolkit', '#agents', '#command', '#download'].forEach((sel) => {
  new IntersectionObserver(([en]) => { if (en.isIntersecting) markNav(sel); }, { rootMargin: '-45% 0px -50% 0px' }).observe($(sel));
});

const revealer = new IntersectionObserver((entries) => entries.forEach((en) => {
  if (en.isIntersecting) { en.target.classList.add('in'); revealer.unobserve(en.target); }
}), { threshold: 0.15, rootMargin: '0px 0px -40px 0px' });
$$('[data-reveal]').forEach((el) => revealer.observe(el));

langListeners.push(() => {
  inlineBar.render();
  modalBar.render();
  if (termStarted) runTerminal();
  const cs = $('#crashsafe');
  $('#csApp').textContent = cs.dataset.state === 'on' ? S().csRunning : S().csCrashed;
  $('#csProxy').textContent = cs.dataset.state === 'restored' ? S().csRestored : S().csOn;
});
setLang(lang);
setMode(mode);
plainLayer.inert = true;
renderSpaceDots();
renderSidebar(0);
renderMini();
$('#tbSpace').textContent = space().name;
applyTheme(space(), true);
editor.reopen();
requestAnimationFrame(() => requestAnimationFrame(() => root.classList.remove('instant')));
seedTraffic();
updateCounts();
scheduleTraffic();
