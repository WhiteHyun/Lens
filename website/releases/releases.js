import { publishedReleases } from './notes.js';

const STR = {
  en: {
    title: 'Lens Release Notes',
    heading: 'Release Notes',
    lede: 'Every version of Lens for Mac, newest first.',
    jump: 'Versions',
    latest: 'Latest',
    earlier: 'Each version includes its patch releases. <a href="/download/">Download Lens</a> · <a href="/">Back to Lens</a>',
    footer: 'Made on a Mac, for Macs. © 2026',
    locale: 'en-US',
  },
  ko: {
    title: 'Lens 릴리스 노트',
    heading: '릴리스 노트',
    lede: 'Mac용 Lens의 모든 버전입니다. 최신 버전이 위에 있습니다.',
    jump: '버전',
    latest: '최신',
    earlier: '버전마다 그 패치 릴리스를 함께 적었습니다. <a href="/download/?lang=ko">Lens 다운로드</a> · <a href="/?lang=ko">Lens로 돌아가기</a>',
    footer: 'Mac에서, Mac을 위해 만들었습니다. © 2026',
    locale: 'ko-KR',
  },
};

function language() {
  const asked = new URLSearchParams(location.search).get('lang');
  if (asked === 'ko' || asked === 'en') return asked;
  try {
    const saved = JSON.parse(localStorage.getItem('lens-site.lang'));
    if (saved === 'ko' || saved === 'en') return saved;
  } catch { /* storage unavailable */ }
  return (navigator.languages || [navigator.language]).some((l) => /^ko\b/i.test(l || '')) ? 'ko' : 'en';
}

function element(tag, props = {}, children = []) {
  const node = document.createElement(tag);
  Object.assign(node, props);
  node.append(...children);
  return node;
}

function day(iso) {
  const date = new Date(`${iso}T00:00:00Z`);
  return Number.isNaN(date.getTime()) ? null : date;
}

function shippedDays(builds, locale) {
  const days = builds.map((b) => ({ iso: b.date, date: day(b.date) })).filter((d) => d.date);
  if (days.length === 0) return null;
  const format = new Intl.DateTimeFormat(locale, { year: 'numeric', month: 'long', day: 'numeric', timeZone: 'UTC' });
  const first = days[0].date;
  const last = days[days.length - 1];
  let text = format.format(last.date);
  if (first.getTime() !== last.date.getTime()) {
    try {
      text = format.formatRange(first, last.date);
    } catch { /* no formatRange: the last day alone */ }
  }
  return element('time', { dateTime: last.iso, textContent: text });
}

function release(entry, index, lang, text) {
  const id = `v${entry.version}`;
  const builds = entry.releases ?? [];
  const meta = element('p', { className: 'release-meta' }, [
    element('span', { className: 'release-badge', textContent: `v${entry.version}` }),
  ]);
  if (builds.length > 1) {
    meta.append(element('span', {
      className: 'release-builds',
      textContent: `${builds[0].version} – ${builds[builds.length - 1].version}`,
    }));
  } else if (builds.length === 1) {
    meta.append(element('span', { className: 'release-builds', textContent: builds[0].version }));
  }
  if (index === 0) meta.append(element('span', { className: 'release-tag', textContent: text.latest }));

  const article = element('article', { className: 'release', id });
  const when = shippedDays(builds, text.locale);
  if (when) article.append(element('p', { className: 'release-when' }, [when]));
  article.append(
    element('h2', {}, [element('a', { href: `#${id}`, textContent: entry.headline?.[lang] ?? entry.version })]),
    meta,
  );
  if (entry.summary?.[lang]) article.append(element('p', { className: 'release-summary', textContent: entry.summary[lang] }));
  article.append(element('ul', { className: 'release-changes' }, entry.changes.map((change) => {
    const { title, text: body } = change[lang];
    const item = element('li', {}, [element('h3', { textContent: title })]);
    if (body) {
      const paragraph = element('p');
      paragraph.innerHTML = body;
      item.append(paragraph);
    }
    return item;
  })));
  return article;
}

const lang = language();
const text = STR[lang];
const releases = publishedReleases();
document.documentElement.lang = lang;
document.title = text.title;
document.getElementById('heading').textContent = text.heading;
document.getElementById('lede').textContent = text.lede;
document.getElementById('earlier').innerHTML = text.earlier;
document.querySelector('.footer-note').textContent = text.footer;
document.getElementById('releases').replaceChildren(...releases.map((entry, index) => release(entry, index, lang, text)));
const jump = document.getElementById('jump');
if (jump) {
  jump.setAttribute('aria-label', text.jump);
  jump.replaceChildren(
    element('span', { className: 'jump-label', textContent: text.jump }),
    ...releases.map((entry) => element('a', { href: `#v${entry.version}`, textContent: entry.version })),
  );
}

if (location.hash) {
  try {
    const id = decodeURIComponent(location.hash.slice(1));
    const target = document.getElementById(id) ?? document.getElementById(id.replace(/^(v\d+\.\d+)\.\d+$/, '$1'));
    target?.scrollIntoView({ behavior: 'instant' });
  } catch { /* a malformed fragment names no version */ }
}
