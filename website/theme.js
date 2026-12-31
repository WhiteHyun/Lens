const TAU = Math.PI * 2;
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const mod = (a, n) => ((a % n) + n) % n;

export function hslToRgb(h, s, l) {
  const k = (n) => mod(n + h / 30, 12);
  const a = s * Math.min(l, 1 - l);
  const f = (n) => l - a * Math.max(-1, Math.min(k(n) - 3, 9 - k(n), 1));
  return [f(0), f(8), f(4)];
}
function rgbToHsl([r, g, b]) {
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  if (max === min) return [0, 0, l];
  const d = max - min;
  const s = d / (1 - Math.abs(2 * l - 1));
  let h;
  if (max === r) h = mod((g - b) / d, 6);
  else if (max === g) h = (b - r) / d + 2;
  else h = (r - g) / d + 4;
  return [h * 60, s, l];
}
const toLinear = (c) => (Math.abs(c) <= 0.04045 ? c / 12.92 : Math.sign(c) * Math.pow((Math.abs(c) + 0.055) / 1.055, 2.4));
const toGamma = (c) => (Math.abs(c) <= 0.0031308 ? c * 12.92 : Math.sign(c) * (1.055 * Math.pow(Math.abs(c), 1 / 2.4) - 0.055));
function p3ToLinearSrgb(rgb) {
  const [r, g, b] = rgb.map(toLinear);
  const x = 0.4865709 * r + 0.2656677 * g + 0.1982173 * b;
  const y = 0.2289746 * r + 0.6917385 * g + 0.0792869 * b;
  const z = 0.0451134 * g + 1.0439444 * b;
  return [
    3.2409699 * x - 1.5373832 * y - 0.4986108 * z,
    -0.9692436 * x + 1.8759675 * y + 0.0415551 * z,
    0.0556301 * x - 0.203977 * y + 1.0569715 * z,
  ];
}
function linearSrgbToOklch([r, g, b]) {
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  const L = 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s;
  const A = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s;
  const B = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s;
  return { L, C: Math.hypot(A, B), h: mod((Math.atan2(B, A) * 180) / Math.PI, 360) };
}
const luminance = (lin) => 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2];
const contrast = (a, b) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);

export const p3css = ([h, s, l], a = 1) => {
  const [r, g, b] = hslToRgb(h, s, l).map((v) => clamp(v, 0, 1).toFixed(4));
  return `color(display-p3 ${r} ${g} ${b}${a < 1 ? ` / ${a.toFixed(3)}` : ''})`;
};

export const defaultTheme = () => ({ hue: 0, l: 0.75, s: 1, ps: null, count: 0, wheel: 0, intensity: 0.8, noise: 0, texture: 0 });

const OFFSETS = {
  0: { 1: [0], 2: [0, 180], 3: [0, 150, 210] },
  1: { 1: [0], 2: [0, 40], 3: [0, 40, -40] },
};
export function colorsOf(t) {
  if (!t.count) return [];
  const s = t.ps ?? t.s;
  return OFFSETS[t.wheel][t.count].map((o) => [mod(t.hue * 360 + o, 360), s, t.l]);
}

export const TEXTURE_WEIGHT = [0.8, 0.15, 0.6, 0.4];
export function paintCanvas(el, t, dark) {
  const cols = colorsOf(t);
  const backdrop = dark ? '#2b2b2f' : '#e6e6ea';
  const w = el.clientWidth || 16;
  const h = el.clientHeight || 10;
  const ratio = w / h;
  const v = ratio > 1 ? [w, (h * h) / w] : [(w * w) / h, h];
  const angle = 90 + (Math.atan2(v[1], v[0]) * 180) / Math.PI;
  let layers = [];
  if (cols.length) {
    const a = 0.2 + 0.55 * t.intensity;
    const c0 = cols[0];
    const c1 = cols[1] || cols[0];
    const under = dark ? `rgb(0 0 0 / ${(Math.min(a, 0.5) * 0.35).toFixed(3)})` : `rgb(255 255 255 / ${Math.min(a, 0.5).toFixed(3)})`;
    if (cols[2]) layers.push(`linear-gradient(to bottom, ${p3css(cols[2], 0)}, ${p3css(cols[2], a)})`);
    layers.push(`linear-gradient(${angle.toFixed(1)}deg in oklab, ${p3css(c0, a)} 0%, ${p3css(c1, a)} 75%, ${p3css(c1, a)} 100%)`);
    layers.push(`linear-gradient(${under}, ${under})`);
  }
  layers.push(`linear-gradient(${backdrop}, ${backdrop})`);
  el.style.background = layers.join(', ');
  el.style.setProperty('--tex-img', `url("${TEXTURES[t.texture]}")`);
  el.style.setProperty('--tex-o', (t.noise * TEXTURE_WEIGHT[t.texture]).toFixed(3));
  const skin = chromeSkin(t, dark);
  el.dataset.skin = skin;
}

export function chromeSkin(t, dark) {
  if (dark) return 'dark';
  const cols = colorsOf(t);
  if (!cols.length) return 'light';
  const mean = [0, 1, 2].map((i) => cols.reduce((acc, c) => acc + clamp(toGamma(p3ToLinearSrgb(hslToRgb(...c))[i]), 0, 1), 0) / cols.length);
  const lum = (rgb) => luminance(rgb.map(toLinear));
  const bg = lum(mean);
  const white = lum(mean.map((c) => 0.8 + 0.2 * c));
  const black = lum(mean.map((c) => 0.5 * c));
  return contrast(white, bg) >= contrast(black, bg) ? 'dark' : 'light';
}

export function accentOf(t) {
  const cols = colorsOf(t);
  if (!cols.length) return { L: 0.55, C: 0.01, h: 270 };
  const lin = p3ToLinearSrgb(hslToRgb(...cols[0])).map((c) => toLinear(clamp(toGamma(c), 0, 1)));
  const { L, C, h } = linearSrgbToOklch(lin);
  if (C < 0.015) return { L: 0.5, C: 0.01, h };
  if (luminance(lin) < 0.179) return { L: 0.477, C: Math.min(C * 1.27, 0.29), h: h - 2 };
  const warmRed = h < 40 || h > 340;
  const chroma = L > 0.82 ? Math.min(0.16, Math.max(C * 1.22, warmRed ? 0.088 : 0.14)) : Math.min(C, 0.16);
  return { L: Math.min(L, 0.8), C: chroma, h: h >= 65 && h <= 115 ? h - 4 : h };
}
export function secondOf(t) {
  const cols = colorsOf(t);
  if (cols.length < 2) {
    const a = accentOf(t);
    return { C: a.C * 0.85, h: a.h + 28 };
  }
  const o = linearSrgbToOklch(p3ToLinearSrgb(hslToRgb(...cols[1])));
  return { C: Math.min(o.C, 0.2), h: o.h };
}
export const swatchCss = (t) => {
  const cols = colorsOf(t);
  if (!cols.length) return ['#d9d9de', '#c9c9cf'];
  return [p3css(cols[0]), p3css(cols[1] || cols[0])];
};

const svgUrl = (svg) => `data:image/svg+xml;utf8,${encodeURIComponent(svg)}`;
const tile = (inner) => svgUrl(`<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100">${inner}</svg>`);
export const TEXTURES = [
  tile(`<filter id="g"><feTurbulence type="fractalNoise" baseFrequency=".9" numOctaves="2" stitchTiles="stitch"/><feColorMatrix values="1 0 0 0 0  0 1 0 0 0  0 0 1 0 0  0 0 0 0 .26"/></filter><rect width="100" height="100" filter="url(#g)"/>`),
  tile(`<filter id="s"><feTurbulence type="fractalNoise" baseFrequency="1.5" numOctaves="1" stitchTiles="stitch"/><feColorMatrix type="saturate" values="0"/><feComponentTransfer><feFuncR type="linear" slope="2.4" intercept="-.5"/><feFuncG type="linear" slope="2.4" intercept="-.5"/><feFuncB type="linear" slope="2.4" intercept="-.5"/><feFuncA type="table" tableValues="1 1"/></feComponentTransfer></filter><rect width="100" height="100" filter="url(#s)"/>`),
  tile(`<filter id="d"><feTurbulence type="fractalNoise" baseFrequency=".7" numOctaves="2" stitchTiles="stitch"/><feColorMatrix type="saturate" values="0"/><feComponentTransfer><feFuncA type="table" tableValues="1 1"/></feComponentTransfer></filter><rect width="100" height="100" fill="#d8d8d8"/><rect width="100" height="100" filter="url(#d)" opacity=".35"/><g stroke="#8a8a8a" stroke-width="1.6" opacity=".55">${Array.from({ length: 21 }, (_, i) => `<line x1="${i * 10 - 100}" y1="0" x2="${i * 10}" y2="100"/>`).join('')}</g><g stroke="#fff" stroke-width=".8" opacity=".5">${Array.from({ length: 21 }, (_, i) => `<line x1="${i * 10 - 95}" y1="100" x2="${i * 10 + 5}" y2="0"/>`).join('')}</g>`),
  tile(`<filter id="w"><feTurbulence type="fractalNoise" baseFrequency=".5" numOctaves="3" stitchTiles="stitch"/><feColorMatrix type="saturate" values="0"/><feComponentTransfer><feFuncA type="table" tableValues="1 1"/></feComponentTransfer></filter><rect width="100" height="100" fill="#cfcfcf"/><rect width="100" height="100" filter="url(#w)" opacity=".45"/><g stroke="#7d7d7d" stroke-width="2" opacity=".45">${Array.from({ length: 13 }, (_, i) => `<line x1="0" y1="${i * 8 + 2}" x2="100" y2="${i * 8 + 2}"/><line x1="${i * 8 + 6}" y1="0" x2="${i * 8 + 6}" y2="100"/>`).join('')}</g>`),
];

const BRAND = [[28.1, 0.3, 0.921], [337.1, 0.585, 0.762], [305.3, 0.179, 0.538], [356.7, 0.665, 0.644], [17.6, 0.816, 0.661], [47.4, 0.839, 0.689], [141.7, 0.684, 0.674], [200.5, 0.514, 0.667], [238.6, 0.136, 0.464]];
const PASTEL = [[0.994, 0.984, 0.981], [0.985, 0.917, 0.951], [0.924, 0.825, 0.918], [0.968, 0.804, 0.822], [0.98, 0.882, 0.834], [0.996, 0.977, 0.906], [0.894, 0.988, 0.926], [0.88, 0.95, 0.984], [0.774, 0.776, 0.888]].map(rgbToHsl);
const DRAB = [[0.294, 0.231, 0.345], [0.384, 0.22, 0.337], [0.522, 0.267, 0.267], [0.655, 0.439, 0.282], [0.82, 0.706, 0.416], [0.804, 0.8, 0.659], [0.518, 0.659, 0.522], [0.204, 0.376, 0.294], [0.176, 0.267, 0.408]].map(rgbToHsl);
const GREY = [1, 0.9, 0.8, 0.7, 0.5, 0.4, 0.2, 0.1, 0].map((l) => [0, 0, l]);
export const PRESET_PAGES = [BRAND, BRAND, PASTEL, DRAB, GREY];

export function presetTheme(prev, page, i) {
  const [h, s, l] = PRESET_PAGES[page][i];
  return { ...prev, hue: h / 360, l, s: Math.max(s, 0.01), ps: s, count: page === 1 ? 3 : 1, wheel: page === 1 ? 1 : 0 };
}
export const displayRange = (t) => (t.count ? [Math.max(t.l - 0.25, 0.01), Math.min(t.l + 0.25, 0.97)] : [0.75, 0.97]);

const star = (cx, cy, size, cls) => {
  const r = size / 2;
  const k = r * 0.24;
  return `<path class="${cls}" style="transform-origin:${cx}px ${cy}px" d="M${cx} ${cy - r}Q${cx + k} ${cy - k} ${cx + r} ${cy}Q${cx + k} ${cy + k} ${cx} ${cy + r}Q${cx - k} ${cy + k} ${cx - r} ${cy}Q${cx - k} ${cy - k} ${cx} ${cy - r}Z"/>`;
};
const ICONS = {
  auto: `<svg viewBox="0 0 500 500">${star(185.5, 342.5, 151, 'st st0')}${star(344.5, 188.5, 151, 'st st1')}${star(212, 82, 96, 'st st2')}</svg>`,
  light: `<svg viewBox="0 0 500 500"><g class="sun"><circle cx="249.5" cy="249.5" r="101.5"/>${Array.from({ length: 8 }, (_, i) => `<rect x="${249.5 - 22.71}" y="${249.5 - 174.063 - 40.437}" width="45.42" height="80.874" rx="22.71" transform="rotate(${i * 45} 249.5 249.5)"/>`).join('')}</g></svg>`,
  dark: `<svg viewBox="0 0 500 500"><defs><mask id="moonCut"><rect width="500" height="500" fill="#fff"/><ellipse cx="308" cy="210" rx="140" ry="140" fill="#000"/></mask></defs><ellipse cx="219" cy="292" rx="173" ry="174" mask="url(#moonCut)"/>${star(377.5, 188.5, 151, 'st st0')}${star(285, 82, 96, 'st st1')}</svg>`,
};

export function createEditor(host, api) {
  host.innerHTML = `
  <div class="ae" role="group" aria-label="Edit Theme Color">
    <div class="ae-pad" tabindex="0" aria-label="Colour pad. Left and right arrows change hue, up and down change lightness.">
      <canvas class="ae-dots" width="340" height="340" aria-hidden="true"></canvas>
      <div class="ae-knobs"></div>
      <div class="ae-appearance" role="radiogroup" aria-label="Appearance">
        <button type="button" role="radio" data-mode="auto" title="Automatic appearance" aria-label="Automatic appearance">${ICONS.auto}</button>
        <button type="button" role="radio" data-mode="light" title="Light appearance" aria-label="Light appearance">${ICONS.light}</button>
        <button type="button" role="radio" data-mode="dark" title="Dark appearance" aria-label="Dark appearance">${ICONS.dark}</button>
      </div>
      <div class="ae-hint">Tap to pick a color for this space</div>
      <div class="ae-addrm">
        <button type="button" class="ae-rm" title="Remove" aria-label="Remove"><svg viewBox="0 0 24 24"><path d="M5 12h14"/></svg></button>
        <button type="button" class="ae-add" title="Add" aria-label="Add"><svg viewBox="0 0 24 24"><path d="M12 5v14M5 12h14"/></svg></button>
      </div>
    </div>
    <div class="ae-presets">
      <button type="button" class="ae-chev ae-prev" aria-label="Move to previous preset page."><svg viewBox="0 0 16 32"><path d="M10.5 10 4.5 16l6 6"/></svg></button>
      <div class="ae-viewport"><div class="ae-strip"></div></div>
      <button type="button" class="ae-chev ae-next" aria-label="Move to next preset page."><svg viewBox="0 0 16 32"><path d="m5.5 10 6 6-6 6"/></svg></button>
    </div>
    <div class="ae-wave" role="slider" tabindex="0" aria-label="Intensity" aria-valuemin="0" aria-valuemax="100">
      <svg viewBox="0 0 224 44" aria-hidden="true"><defs><clipPath id="aeWaveClip"><rect class="ae-wave-clip" x="0" y="-20" width="0" height="84"/></clipPath></defs>
        <rect x="0" y="14" width="224" height="16" rx="8" class="ae-track"/>
        <path class="ae-wave-bg"/><path class="ae-wave-fg" clip-path="url(#aeWaveClip)"/></svg>
      <div class="ae-thumb"></div>
    </div>
    <div class="ae-dial" role="slider" tabindex="0" aria-label="Noise" aria-valuemin="0" aria-valuemax="100">
      <div class="ae-ring"></div>
      <div class="ae-preview"></div>
      <div class="ae-indicator"></div>
      <button type="button" class="ae-cycle" title="Cycle noise texture" aria-label="Cycle noise texture"></button>
    </div>
  </div>`;

  const $ = (s) => host.querySelector(s);
  const panel = $('.ae');
  const pad = $('.ae-pad');
  const knobsEl = $('.ae-knobs');
  const strip = $('.ae-strip');
  const wave = $('.ae-wave');
  const thumb = $('.ae-thumb');
  const dial = $('.ae-dial');
  const indicator = $('.ae-indicator');
  let page = 0;
  let range = displayRange(api.get());
  let dialTurns = api.get().noise;
  let lastNoise = api.get().noise;
  const undo = [];
  const redo = [];

  const snapshot = () => JSON.stringify(api.get());
  const commit = (before) => { if (before !== snapshot()) { undo.push(before); redo.length = 0; } };
  const set = (patch, opts) => api.set({ ...api.get(), ...patch }, opts);

  function drawDots() {
    const c = $('.ae-dots');
    const dpr = clamp(window.devicePixelRatio || 1, 2, 3);
    c.width = c.height = 340 * dpr;
    const g = c.getContext('2d');
    g.scale(dpr, dpr);
    g.fillStyle = api.dark() ? 'rgba(255,255,255,0.4)' : 'rgba(0,0,0,0.4)';
    for (let row = 0; row <= 80; row++) for (let col = 0; col <= 80; col++) {
      g.beginPath();
      g.arc(col * 4.2553 + 1.7984, row * 4.2447 + 1.2737, 0.415, 0, TAU);
      g.fill();
    }
  }

  strip.innerHTML = PRESET_PAGES.map((list, p) => `<div class="ae-page" data-page="${p}">${list.map(([h, s, l], i) => {
    const bg = p === 1
      ? `linear-gradient(135deg, ${p3css([h, s, l])}, ${p3css([mod(h + 40, 360), s, l])}, ${p3css([mod(h - 40, 360), s, l])})`
      : p3css([h, s, l]);
    return `<button type="button" class="ae-swatch${p === 1 ? ' grad' : ''}" data-page="${p}" data-i="${i}" style="--sw:${bg}" aria-label="Preset ${p + 1}, color ${i + 1}"></button>`;
  }).join('')}</div>`).join('');
  strip.addEventListener('click', (e) => {
    const b = e.target.closest('.ae-swatch');
    if (!b || +b.dataset.page !== page) return;
    const before = snapshot();
    const next = presetTheme(api.get(), page, +b.dataset.i);
    range = displayRange(next);
    api.set(next);
    commit(before);
  });
  $('.ae-prev').addEventListener('click', () => { page = Math.max(0, page - 1); render(); });
  $('.ae-next').addEventListener('click', () => { page = Math.min(4, page + 1); render(); });

  $('.ae-appearance').addEventListener('click', (e) => {
    const b = e.target.closest('button');
    if (b) api.setMode(b.dataset.mode);
  });
  $('.ae-appearance').addEventListener('keydown', (e) => {
    const d = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key];
    if (!d) return;
    e.preventDefault();
    const btns = [...host.querySelectorAll('.ae-appearance button')];
    const next = btns[mod(btns.findIndex((b) => b.dataset.mode === api.mode()) + d, btns.length)];
    api.setMode(next.dataset.mode);
    next.focus();
  });

  $('.ae-add').addEventListener('click', () => {
    const t = api.get();
    if (!t.count || t.count >= 3) return;
    const before = snapshot();
    set({ count: t.count + 1 });
    commit(before);
  });
  $('.ae-rm').addEventListener('click', () => {
    const t = api.get();
    if (!t.count) return;
    const before = snapshot();
    const count = t.count - 1;
    if (count === 0) {
      api.set({ ...t, count: 0, wheel: 0, noise: 0, texture: 0, intensity: 0.8, s: 1, ps: null });
      range = displayRange({ count: 0 });
    } else set({ count, wheel: count < 2 ? 0 : t.wheel });
    commit(before);
  });

  const knobPoints = (t) => {
    const r = range[1] === range[0] ? 0 : clamp((t.l - range[0]) / (range[1] - range[0]), 0, 1) * 0.99;
    return colorsOf(t).map(([h]) => [170 + Math.cos((h * Math.PI) / 180) * r * 170, 170 + Math.sin((h * Math.PI) / 180) * r * 170]);
  };
  const padScale = () => pad.getBoundingClientRect().width / 340;
  const localPoint = (e) => {
    const r = pad.getBoundingClientRect();
    const k = r.width / 340;
    return [(e.clientX - r.left) / k, (e.clientY - r.top) / k];
  };
  function applyPoint([x, y]) {
    const px = (x - 170) / 170;
    const py = (y - 170) / 170;
    const t = api.get();
    const hue = mod((Math.atan2(py, px) * 180) / Math.PI + 360, 360) / 360;
    const r = clamp(Math.hypot(px, py) / 0.99, 0, 1);
    api.set({ ...t, hue, l: range[0] + r * (range[1] - range[0]), ps: null, count: t.count || 1 }, { live: true });
  }
  let drag = null;
  pad.addEventListener('pointerdown', (e) => {
    if (e.button !== 0 || e.target.closest('button')) return;
    const p = localPoint(e);
    const pts = knobPoints(api.get());
    let offset = [0, 0];
    const hit = pts.findIndex((k, i) => Math.hypot(p[0] - k[0], p[1] - k[1]) <= (i === 0 ? 22.5 : 13.5));
    if (hit >= 0) offset = [pts[hit][0] - p[0], pts[hit][1] - p[1]];
    drag = { id: e.pointerId, offset, before: snapshot() };
    pad.setPointerCapture(e.pointerId);
    pad.classList.add('dragging');
    applyPoint([p[0] + offset[0], p[1] + offset[1]]);
    e.preventDefault();
  });
  pad.addEventListener('pointermove', (e) => {
    if (drag && e.pointerId === drag.id) {
      const p = localPoint(e);
      applyPoint([p[0] + drag.offset[0], p[1] + drag.offset[1]]);
      return;
    }
    const p = localPoint(e);
    const over = knobPoints(api.get()).some((k, i) => Math.hypot(p[0] - k[0], p[1] - k[1]) <= (i === 0 ? 22.5 : 13.5));
    pad.classList.toggle('knob-hover', over);
  });
  const endPad = (e, cancel = false) => {
    if (!drag) return;
    if (cancel) api.set(JSON.parse(drag.before));
    else if (e) { const p = localPoint(e); applyPoint([p[0] + drag.offset[0], p[1] + drag.offset[1]]); }
    if (!cancel) commit(drag.before);
    drag = null;
    pad.classList.remove('dragging');
    api.set(api.get());
  };
  pad.addEventListener('pointerup', (e) => endPad(e));
  pad.addEventListener('keydown', (e) => {
    const step = { ArrowLeft: [-1 / 72, 0], ArrowRight: [1 / 72, 0], ArrowUp: [0, 0.02], ArrowDown: [0, -0.02] }[e.key];
    if (!step || e.target !== pad) return;
    e.preventDefault();
    const t = api.get();
    const before = snapshot();
    api.set({ ...t, hue: mod(t.hue + step[0], 1), l: clamp(t.l + step[1], range[0], range[1]), ps: t.count ? t.ps : null, count: t.count || 1 });
    commit(before);
  });
  pad.addEventListener('pointercancel', () => endPad(null, true));
  pad.addEventListener('pointerleave', () => pad.classList.remove('knob-hover'));

  const wavePath = (v) => {
    let d = '';
    for (let x = 8; x <= 216; x += 0.5) d += `${x === 8 ? 'M' : 'L'}${x} ${(22 - 15 * v * Math.sin(((x - 8) * TAU) / 38)).toFixed(2)}`;
    return d;
  };
  let waveDrag = null;
  const waveValue = (e) => {
    const r = wave.getBoundingClientRect();
    return clamp(((e.clientX - r.left) / (r.width / 224) - 8) / 208, 0, 1);
  };
  thumb.addEventListener('pointerdown', (e) => {
    if (!api.get().count) return;
    waveDrag = { before: snapshot() };
    thumb.setPointerCapture(e.pointerId);
    wave.classList.add('active');
    e.preventDefault();
  });
  thumb.addEventListener('pointermove', (e) => {
    if (!waveDrag) return;
    const v = waveValue(e);
    if (Math.abs(v - api.get().intensity) >= 0.001) set({ intensity: v }, { live: true });
  });
  const endWave = () => { if (!waveDrag) return; commit(waveDrag.before); waveDrag = null; wave.classList.remove('active'); set({}); };
  thumb.addEventListener('pointerup', endWave);
  thumb.addEventListener('pointercancel', endWave);
  wave.addEventListener('keydown', (e) => {
    const d = { ArrowRight: 0.1, ArrowUp: 0.1, ArrowLeft: -0.1, ArrowDown: -0.1 }[e.key];
    if (d === undefined || !api.get().count) return;
    e.preventDefault();
    const before = snapshot();
    set({ intensity: clamp(api.get().intensity + d, 0, 1) });
    commit(before);
  });

  $('.ae-ring').innerHTML = Array.from({ length: 20 }, (_, i) => {
    const a = (i / 20) * TAU - Math.PI / 2;
    return `<i style="left:${(40 + Math.cos(a) * 32).toFixed(2)}px;top:${(40 + Math.sin(a) * 32).toFixed(2)}px"></i>`;
  }).join('');
  const snapNoise = (v) => clamp(Math.round(v * 20) / 20, 0, 1);
  const dialValue = (e) => {
    const r = dial.getBoundingClientRect();
    const dx = e.clientX - (r.left + r.width / 2);
    const dy = e.clientY - (r.top + r.height / 2);
    if (!dx && !dy) return 0.25;
    return mod(Math.atan2(dx, -dy), TAU) / TAU;
  };
  let dialDrag = null;
  dial.addEventListener('pointerdown', (e) => {
    if (e.target.closest('.ae-cycle') || !api.get().count) return;
    dialDrag = { x: e.clientX, y: e.clientY, moved: false, before: snapshot() };
    dial.setPointerCapture(e.pointerId);
    dial.classList.add('active');
    e.preventDefault();
  });
  dial.addEventListener('pointermove', (e) => {
    if (!dialDrag) return;
    if (!dialDrag.moved && Math.hypot(e.clientX - dialDrag.x, e.clientY - dialDrag.y) / padScale() < 10) return;
    dialDrag.moved = true;
    set({ noise: snapNoise(dialValue(e)) }, { live: true });
  });
  dial.addEventListener('pointercancel', () => {
    if (!dialDrag) return;
    api.set(JSON.parse(dialDrag.before));
    dialDrag = null;
    dial.classList.remove('active');
  });
  dial.addEventListener('pointerup', (e) => {
    if (!dialDrag) return;
    if (!dialDrag.moved) set({ noise: snapNoise(dialValue(e)) });
    else set({});
    commit(dialDrag.before);
    dialDrag = null;
    dial.classList.remove('active');
  });
  $('.ae-cycle').addEventListener('click', () => {
    const t = api.get();
    if (!t.count) return;
    const before = snapshot();
    if (!t.noise) set({ noise: 0.8 });
    else if (t.texture === 3) set({ texture: 0, noise: 0 });
    else set({ texture: t.texture + 1 });
    commit(before);
  });
  dial.addEventListener('keydown', (e) => {
    const d = { ArrowRight: 0.1, ArrowUp: 0.1, ArrowLeft: -0.1, ArrowDown: -0.1 }[e.key];
    if (d === undefined || !api.get().count) return;
    e.preventDefault();
    const before = snapshot();
    set({ noise: snapNoise(api.get().noise + d) });
    commit(before);
  });

  let inside = false;
  panel.addEventListener('pointerenter', () => { inside = true; });
  panel.addEventListener('pointerleave', () => { inside = false; });
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && drag) { endPad(null, true); return; }
    if (!(e.metaKey || e.ctrlKey) || e.key.toLowerCase() !== 'z') return;
    if (!inside && !panel.contains(document.activeElement)) return;
    const from = e.shiftKey ? redo : undo;
    const to = e.shiftKey ? undo : redo;
    if (!from.length) return;
    e.preventDefault();
    to.push(snapshot());
    const t = JSON.parse(from.pop());
    range = displayRange(t);
    api.set(t);
  });

  function render() {
    const t = api.get();
    const dark = api.dark();
    panel.dataset.dark = String(dark);
    panel.classList.toggle('empty', !t.count);
    const cols = colorsOf(t);
    if (cols.length) {
      const h = t.hue * 360;
      const tint = Math.min(1, (t.ps ?? t.s) / 0.8161980047509831);
      panel.style.background = dark
        ? `linear-gradient(${p3css([h, 0.65 * tint, 0.25])}, ${p3css([h - 8, 0.65 * tint, 0.32])})`
        : `linear-gradient(${p3css([h + 3.25, tint, 0.906])}, ${p3css([h - 7.55, tint, 0.916])})`;
    } else panel.style.background = dark ? 'rgb(38 38 38)' : 'rgb(245 245 245)';

    const pts = knobPoints(t);
    while (knobsEl.children.length < 3) knobsEl.insertAdjacentHTML('beforeend', '<span class="ae-knob"><i></i></span>');
    const park = pts[0] || [170, 170];
    [...knobsEl.children].forEach((k, i) => {
      const on = i < pts.length;
      const [x, y] = on ? pts[i] : park;
      k.classList.toggle('on', on);
      k.classList.toggle('primary', i === 0);
      // CSS: applies `scale` outside `transform`, so it would scale a transform offset too.
      k.style.translate = `${x.toFixed(2)}px ${y.toFixed(2)}px`;
      if (on) k.firstChild.style.background = p3css(cols[i]);
    });
    if (lastDark !== dark) { drawDots(); lastDark = dark; }

    $$('.ae-appearance button').forEach((b) => {
      const on = b.dataset.mode === api.mode();
      b.setAttribute('aria-checked', String(on));
      b.tabIndex = on ? 0 : -1;
    });
    $('.ae-add').disabled = !(t.count > 0 && t.count < 3);
    $('.ae-rm').disabled = !t.count;

    strip.style.transform = `translateX(${-page * 265.5}px)`;
    $$('.ae-page').forEach((p) => p.toggleAttribute('inert', +p.dataset.page !== page));
    $('.ae-prev').disabled = page === 0;
    $('.ae-next').disabled = page === 4;

    const v = t.intensity;
    const tw = 12 + 15 * v;
    const cx = 8 + 208 * v;
    if (v !== lastWave) {
      const d = wavePath(v);
      $('.ae-wave-bg').setAttribute('d', d);
      $('.ae-wave-fg').setAttribute('d', d);
      lastWave = v;
    }
    $('.ae-wave-clip').setAttribute('width', Math.max(0, cx - tw / 2));
    thumb.style.width = `${tw}px`;
    thumb.style.height = `${44 + 15 * v}px`;
    thumb.style.left = `${cx - tw / 2}px`;
    thumb.style.top = `${22 - (44 + 15 * v) / 2}px`;
    wave.setAttribute('aria-valuenow', Math.round(v * 100));

    const n = t.noise;
    [...$('.ae-ring').children].forEach((dot, i) => dot.classList.toggle('lit', n > 0 && i / 20 < n));
    $('.ae-preview').style.backgroundImage = `url("${TEXTURES[t.texture]}")`;
    $('.ae-preview').classList.toggle('on', n > 0);
    let delta = n - lastNoise;
    if (delta > 0.5) delta -= 1;
    if (delta < -0.5) delta += 1;
    dialTurns += delta;
    lastNoise = n;
    indicator.style.transform = `rotate(${(dialTurns * 360).toFixed(2)}deg) translateY(-32px)`;
    dial.setAttribute('aria-valuenow', Math.round(n * 100));
  }
  let lastDark = null;
  let lastWave = -1;
  const $$ = (s) => [...host.querySelectorAll(s)];

  return {
    render,
    reopen() { range = displayRange(api.get()); undo.length = 0; redo.length = 0; render(); },
  };
}
