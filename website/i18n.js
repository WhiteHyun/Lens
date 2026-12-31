export const LANGS = ['en', 'ko'];

export const KO_DOM = [
  ['.nav-links a[href="#toolkit"]', '도구'],
  ['.nav-links a[href="#agents"]', '에이전트'],
  ['.nav-end .btn-primary', '다운로드'],

  ['.eyebrow .t', 'macOS 무료 · 네이티브 SwiftUI + SwiftNIO'],
  ['.hero-title .l1', '모든 요청을'],
  ['.hero-title .l2', '<em>속까지</em> 들여다보세요.'],
  ['.hero-sub', 'Lens는 Mac을 위한 차분한 네이티브 HTTP(S) 디버깅 프록시입니다. 앱, 시뮬레이터, 기기에서 오가는 트래픽을 살펴보고, 멈추고, 고쳐 보세요. 즐겨 쓰는 브라우저처럼 익숙한 작업 공간에서요.'],
  ['.dl-text', 'Mac용 다운로드'],
  ['.lens-tag', 'TLS 1.3 → 평문'],
  ['.hint-cipher', '창 위로 <span class="hint-key">움직이면</span> TLS 너머가 보입니다. <span class="hint-key">클릭</span>하면 전부 복호화됩니다.'],
  ['.hint-plain', '두 손가락으로 옆으로 <span class="hint-key">쓸거나</span> <kbd>⌃1</kbd>–<kbd>⌃4</kbd>를 눌러 Space를 바꿔 보세요. 행을 클릭하면 상세가 열립니다.'],

  ['#spaces h2', '프로젝트마다 <em>저마다의</em> 색.'],
  ['#spaces .lede', 'Space마다 규칙, 세션, 저장한 요청이 따로 있습니다. Space를 넘기면 트래픽도, 도구도, 방의 색도 함께 바뀝니다.'],
  ['#spaces .ticks li:nth-child(1)', 'Map Local·Rewrite·Breakpoint 규칙을 Space마다 따로'],
  ['#spaces .ticks li:nth-child(2)', 'iCloud로 내 Mac끼리 비공개 동기화'],
  ['#spaces .ticks li:nth-child(3)', '규칙까지 그대로, 팀과 Space 공유'],
  ['#spaces .try-text', '색을 끌어 보세요. 페이지 전체가 따라 바뀝니다.'],

  ['#breakpoints h2', '네트워크를 멈추고, <em>마음을 바꾸세요.</em>'],
  ['#breakpoints .lede', '오가는 요청이나 응답을 중간에 멈추고, 상태 코드·헤더·바디를 고친 뒤 보내세요. 직접 해 보세요: 폰에서 <strong>Pay</strong>를 누르고, 응답을 바꾼 다음 Resume을 누르면 됩니다.'],
  ['.bp-hint', '값을 클릭해 편집'],

  ['#toolkit h2', '필요한 건 전부. <em>군더더기</em>는 없이.'],
  ['.card:nth-child(1) .card-copy p', '어떤 요청이든 내 Mac의 파일로 응답하세요. 파일을 규칙 위로 끌어 놓거나 클릭해 보세요.'],
  ['.card:nth-child(2) .card-copy p', '헤더, 쿼리, 바디를 즉석에서 바꿉니다. 규칙은 Space마다 켜고 끌 수 있습니다.'],
  ['.card:nth-child(3) .card-copy p', '한 번의 실행을 녹화해 저장하고, 언제든 모든 요청을 타이밍과 함께 다시 보세요.'],
  ['.card:nth-child(4) h3', '모든 기기'],
  ['.card:nth-child(4) .card-copy p', 'iPhone, Android, 시뮬레이터까지. 한 번 스캔해 Lens 인증서를 신뢰하세요.'],
  ['.dev-steps span:nth-child(1)', '<i>1</i>같은 Wi‑Fi'],
  ['.dev-steps span:nth-child(2)', '<i>2</i>프록시 192.168.0.12:9090'],
  ['.dev-steps span:nth-child(3)', '<i>3</i>인증서 신뢰'],
  ['.card:nth-child(5) .card-copy p', '양방향으로 오가는 프레임을 실시간으로 지켜보세요.'],
  ['.card:nth-child(6) h3', '크래시에도 안전한 프록시'],
  ['.card:nth-child(6) .card-copy p', 'Lens가 갑자기 종료되면 권한 있는 헬퍼가 시스템 프록시를 다시 꺼 줍니다. 네트워크가 멈춰 버릴 일은 없습니다.'],
  ['.card:nth-child(7) h3', '동기화와 공유'],
  ['.card:nth-child(7) .card-copy p', 'Space는 iCloud를 통해 내 Mac 사이를 따라다닙니다. 팀원을 공유 Space에 초대하면 모두 같은 규칙으로 디버깅합니다.'],
  ['.orbit-core small', '공유 Space'],

  ['#agents h2', '에이전트도 네트워크를 <em>볼 수</em> 있어요.'],
  ['#agents .lede', 'Lens에는 MCP 서버와 <code>lens</code> 명령이 들어 있습니다. Claude Code, Codex, Cursor가 캡처한 트래픽을 읽고 실패한 요청을 찾아내며, 허락하면 규칙으로 응답을 목업합니다.'],
  ['#replay', '다시 재생'],

  ['#command h2', '<kbd class="big-kbd">⌘</kbd><kbd class="big-kbd">L</kbd> 한 번이면 <em>바로 거기.</em>'],
  ['#command .lede', '규칙, 세션, Space, 설정 모두 키 몇 번이면 닿습니다. 이 명령 막대는 이 페이지를 직접 움직이니, 지금 입력해 보세요.'],

  ['#download h2', 'Lens는 <em>무료입니다.</em>'],
  ['#download .lede', '라이선스 키도, 체험 기간도 없습니다. macOS 26 네이티브 앱이며, 업데이트는 앱 안에서 받습니다.'],
  ['#download .btn-primary', 'Mac용 다운로드'],

  ['.footer nav a:nth-child(2)', 'Claude Code 플러그인'],
  ['.footer nav a:nth-child(3)', '릴리스'],
  ['.footer nav a:nth-child(4)', '개인정보 보호'],
  ['.footer-note', 'Mac에서, Mac을 위해 만들었습니다. © 2026'],
];

export const KO_ATTR = [
  ['.brand', 'aria-label', 'Lens 홈'],
  ['.nav-links', 'aria-label', '섹션'],
  ['[data-open-command]', 'aria-label', '명령 막대 열기'],
  ['#cmdModal', 'aria-label', '명령 막대'],
  ['.phone', 'aria-label', '데모 앱'],
];

export const META = {
  en: {
    title: 'Lens — See through every request',
    description: 'Lens is a calm, native HTTP(S) debugging proxy for the Mac. Inspect, pause and rewrite traffic from any app, simulator or device.',
  },
  ko: {
    title: 'Lens — 모든 요청을 속까지',
    description: 'Lens는 Mac을 위한 네이티브 HTTP(S) 디버깅 프록시입니다. 앱, 시뮬레이터, 기기의 트래픽을 살펴보고, 멈추고, 고쳐 보세요.',
  },
};

export const STR = {
  en: {
    copied: 'Copied to clipboard',
    copyFailed: 'Copy failed. Select the text instead.',
    csRunning: 'Lens is running',
    csCrashed: 'Lens quit unexpectedly',
    csOn: 'System proxy · On',
    csRestored: 'System proxy · Off, restored by LensHelper',
    termUser: 'Checkout fails on the iOS simulator. What is going on?',
    termAnswer: 'The app sends <code>"currency": "USD"</code>, and the payments API only accepts lowercase codes. Fix it in <code>CheckoutRequest.swift</code>, or I can add a Rewrite rule in Lens so you can keep testing meanwhile.',
    cmdPlaceholder: 'Search commands, Spaces and sections',
    cmdRecent: 'Recent',
    cmdSuggestions: 'Suggestions',
    cmdEmpty: 'No matching commands',
    cmdMove: 'Move', cmdRun: 'Run', cmdClose: 'Close', cmdClear: 'Clear',
    kSpace: 'Space', kDemo: 'Demo', kTheme: 'Theme', kSection: 'Section', kAction: 'Action', kLanguage: 'Language',
    switchTo: (n) => `Switch to ${n}`,
    cDecrypt: 'Decrypt HTTPS traffic',
    cEncrypt: 'Encrypt traffic again',
    cPay: 'Pay on the demo phone',
    cAgent: 'Replay the agent demo',
    cShuffle: 'Shuffle Space colours',
    cLight: 'Appearance: Light', cDark: 'Appearance: Dark', cAuto: 'Appearance: Match system',
    cGoSpaces: 'Go to Spaces', cGoBp: 'Go to Breakpoints', cGoToolkit: 'Go to Toolkit', cGoAgents: 'Go to Agents',
    cBrew: 'Copy Homebrew command', cMcp: 'Copy MCP command for Claude Code', cDownload: 'Download Lens',
    cLangOther: 'Language: 한국어',
    langButton: '한',
    langLabel: '한국어로 보기',
  },
  ko: {
    copied: '클립보드에 복사했습니다',
    copyFailed: '복사하지 못했습니다. 텍스트를 직접 선택해 주세요.',
    csRunning: 'Lens 실행 중',
    csCrashed: 'Lens가 예기치 않게 종료됨',
    csOn: '시스템 프록시 · 켜짐',
    csRestored: '시스템 프록시 · 꺼짐, LensHelper가 복구',
    termUser: 'iOS 시뮬레이터에서 결제가 실패해. 무슨 일이야?',
    termAnswer: '앱이 <code>"currency": "USD"</code>를 보내는데, 결제 API는 소문자 통화 코드만 받습니다. <code>CheckoutRequest.swift</code>에서 고치거나, 그동안 테스트를 이어 가도록 Lens에 Rewrite 규칙을 추가해 드릴 수 있어요.',
    cmdPlaceholder: '명령, Space, 섹션 검색',
    cmdRecent: '최근',
    cmdSuggestions: '추천',
    cmdEmpty: '일치하는 명령이 없습니다',
    cmdMove: '이동', cmdRun: '실행', cmdClose: '닫기', cmdClear: '지우기',
    kSpace: 'Space', kDemo: '데모', kTheme: '테마', kSection: '섹션', kAction: '동작', kLanguage: '언어',
    switchTo: (n) => `${n} Space로 전환`,
    cDecrypt: 'HTTPS 트래픽 복호화',
    cEncrypt: '트래픽 다시 암호화',
    cPay: '데모 폰에서 결제하기',
    cAgent: '에이전트 데모 다시 재생',
    cShuffle: 'Space 색 무작위로 섞기',
    cLight: '모양: 라이트', cDark: '모양: 다크', cAuto: '모양: 시스템 설정',
    cGoSpaces: 'Spaces로 이동', cGoBp: 'Breakpoints로 이동', cGoToolkit: '도구로 이동', cGoAgents: '에이전트로 이동',
    cBrew: 'Homebrew 명령 복사', cMcp: 'Claude Code용 MCP 명령 복사', cDownload: 'Lens 다운로드',
    cLangOther: 'Language: English',
    langButton: 'EN',
    langLabel: 'View in English',
  },
};

export function detectLang(store) {
  const q = new URLSearchParams(location.search).get('lang');
  if (LANGS.includes(q)) return q;
  const saved = store.get('lang', null);
  if (LANGS.includes(saved)) return saved;
  return (navigator.languages || [navigator.language]).some((l) => /^ko\b/i.test(l || '')) ? 'ko' : 'en';
}

export function applyDom(lang) {
  for (const [sel, ko] of KO_DOM) {
    const el = document.querySelector(sel);
    if (!el) continue;
    if (el.dataset.en === undefined) el.dataset.en = el.innerHTML;
    el.innerHTML = lang === 'ko' ? ko : el.dataset.en;
  }
  for (const [sel, attr, ko] of KO_ATTR) {
    const el = document.querySelector(sel);
    if (!el) continue;
    const key = `en${attr.replace(/[^a-z]/gi, '')}`;
    if (el.dataset[key] === undefined) el.dataset[key] = el.getAttribute(attr) ?? '';
    el.setAttribute(attr, lang === 'ko' ? ko : el.dataset[key]);
  }
  document.documentElement.lang = lang;
  document.title = META[lang].title;
  document.querySelector('meta[name="description"]')?.setAttribute('content', META[lang].description);
  document.querySelector('meta[property="og:title"]')?.setAttribute('content', META[lang].title);
  document.querySelector('meta[property="og:description"]')?.setAttribute('content', META[lang].description);
}
