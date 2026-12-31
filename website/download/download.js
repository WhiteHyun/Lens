const APPCAST = 'https://whitehyun.github.io/lens-updates/appcast.xml';

const STR = {
  en: {
    title: 'Downloading <em>Lens.</em>',
    lede: (v) => (v ? `Lens ${v} should start downloading in a moment.` : 'Your download should start in a moment.'),
    button: (v) => (v ? `Download Lens ${v}` : 'Download for Mac'),
    failed: "The download didn't start on its own. Use the button below.",
    note: 'Requires macOS 26 or later. <a href="/">Back to Lens</a>',
  },
  ko: {
    title: '<em>Lens</em>를 내려받는 중입니다.',
    lede: (v) => (v ? `Lens ${v} 다운로드가 곧 시작됩니다.` : '다운로드가 곧 시작됩니다.'),
    button: (v) => (v ? `Lens ${v} 다운로드` : 'Mac용 다운로드'),
    failed: '다운로드가 자동으로 시작되지 않았습니다. 아래 버튼을 눌러 주세요.',
    note: 'macOS 26 이상이 필요합니다. <a href="/?lang=ko">Lens로 돌아가기</a>',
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

const lang = language();
const text = STR[lang];
const link = document.getElementById('link');

function show(version) {
  document.documentElement.lang = lang;
  document.getElementById('title').innerHTML = text.title;
  document.getElementById('lede').textContent = text.lede(version);
  document.getElementById('note').innerHTML = text.note;
  link.textContent = text.button(version);
}

async function latestRelease() {
  const response = await fetch(APPCAST, { cache: 'no-store' });
  if (!response.ok) throw new Error(`appcast ${response.status}`);
  const feed = new DOMParser().parseFromString(await response.text(), 'application/xml');
  const sparkle = 'http://www.andymatuschak.org/xml-namespaces/sparkle';
  let newest = null;
  for (const item of feed.querySelectorAll('item')) {
    const build = Number(item.getElementsByTagNameNS(sparkle, 'version')[0]?.textContent);
    const url = item.querySelector('enclosure')?.getAttribute('url');
    if (!url || !/^https:\/\/whitehyun\.github\.io\/lens-updates\/[^/]+\.dmg$/.test(url)) continue;
    if (!newest || build > newest.build) {
      newest = { build, url, version: item.getElementsByTagNameNS(sparkle, 'shortVersionString')[0]?.textContent };
    }
  }
  if (!newest) throw new Error('no release in the appcast');
  return newest;
}

show();
try {
  const release = await latestRelease();
  link.href = release.url;
  show(release.version);
  location.href = release.url;
} catch {
  document.getElementById('lede').textContent = text.failed;
}
