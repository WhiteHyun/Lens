# Localization

English is the source language and Korean (`ko`) is translated. The app and every module share `Lens/Localizable.xcstrings`. `scripts/check-localization.py` and SwiftLint enforce the mechanics; this file holds what they can't check.

- Give a key of its own to English that needs different Korean by context: `String(localized: "connection.open", defaultValue: "Open")`.
- Use the wording of iOS, Android and macOS for their menus: "시스템 설정 > 일반 > 로그인 항목".
- Leave example values, commands, certificate names and copied output (Markdown, CSV, JSON trees) in English.

## Style

- Descriptions end in "~합니다", guidance in "~하세요", buttons and menus in a noun: "규칙 삭제".
- Confirmations ask "규칙을 삭제할까요?". Toasts say what was done: "URL을 복사함".
- Number the format arguments when their order changes: `%1$@`, `%2$@`.
- Reword a sentence whose particle depends on an inserted value: "%@ 항목을 대치할까요?", not "%@을(를) 대치할까요?". Never attach a particle to a URL.

## Not translated

| English | In Korean |
|---|---|
| Lens | Lens |
| Space, Spaces, Shared Space, Local Space, Team Space | Space, Spaces, 공유 Space, 로컬 Space, 팀 Space |
| Breakpoint(s), Breakpoint Queue | Breakpoint(s), Breakpoint 대기열 |
| Map Local, Rewrite | unchanged |
| HAR, cURL, MCP, HTTP(S), WebSocket, JSON, URL, CA, PAC, Wi-Fi, iCloud | unchanged |
| Lens Root CA, Lens Card.png, the `lens` command | unchanged |
| Header names, methods, status codes, hosts | unchanged |

## Glossary

| English | Korean |
|---|---|
| Rules, Rule | 규칙 |
| Sessions, Session | 세션 |
| Collections, Collection | 컬렉션 |
| Traffic | 트래픽 |
| Capture | 캡처 |
| Recording, Start/Stop Recording | 기록, 기록 시작/중지 |
| Proxy, System Proxy | 프록시, 시스템 프록시 |
| Proxy Auto-Config | 프록시 자동 구성(PAC) |
| Certificate, Root Certificate, Trust | 인증서, 루트 인증서, 신뢰 |
| Certificate authority | 인증 기관(CA) |
| Helper, Helper Tool | 헬퍼, 헬퍼 도구 |
| Command Bar | 명령 막대 |
| Muted Hosts, Mute, Unmute | 음소거한 호스트, 음소거, 음소거 해제 |
| Capture (sidebar group), Domains (its hosts) | 캡처, 도메인 (Host elsewhere: "호스트") |
| Request, Response | 요청, 응답 |
| API Spec, Parameter | API 명세, 매개변수 |
| Duplicate (Collections command / traffic state) | 복제 (`collection.duplicate`) / 중복 |
| Headers, Query, Cookies, Body | 헤더, 쿼리, 쿠키, 바디 |
| Status, Status Code | 상태, 상태 코드 |
| Repeat Request, Edit and Repeat | 요청 다시 보내기, 편집 후 다시 보내기 |
| Start Proxy and Repeat | 프록시 시작하고 다시 보내기 |
| Copy as cURL, Copy URL | cURL로 복사, URL 복사 |
| Pretty, Raw, Tree | 정리, 원문, 트리 |
| Original (before a rule changed it) | 원본 |
| Format, Minify (body editor) | 정리, 공백 제거 |
| Show Value, Hide Value | 값 보기, 값 가리기 |
| Folder | 폴더 |
| Appearance, Theme, Light, Dark, System | 화면 모드, 테마, 라이트, 다크, 시스템 |
| Settings, Account, Sync, Shortcuts | 설정, 계정, 동기화, 단축키 |
| Sign in, Sign Out | 로그인, 로그아웃 |
| Device, Simulator | 기기, 시뮬레이터 |
| AI client | AI 클라이언트 |
| Command Line Tool, Skill | 명령줄 도구, 스킬 |
| Detail dock, Timeline | 상세 도크, 타임라인 |
| Workspace | 작업 공간 |
| Owner, Editor, Viewer | 소유자, 편집자, 뷰어 |
| History (sidebar) | 지난 기록 |
| Snapshot | 스냅샷 |
| Enabled, Disabled / On, Off | 켜짐, 꺼짐 |
| Installed, Trusted, Connected, Ready | 설치됨, 신뢰됨, 연결됨, 준비됨 |
| Paused | 일시 정지됨 |
| Login Items | 로그인 항목 |
| Keychain | 키체인 |
| Safe Mode | 안전 모드 |
| Credentials | 자격 증명 |
| Sign-in code | 로그인 코드 |
| Replace | 대치 |
| Rotate (CA) | 교체 |
| Listening (server state) | 대기 중 |
| Redact | 가리기 |
| Sign Out Everywhere | 모든 기기에서 로그아웃 |
| Inspected hosts | 검사하는 호스트 |
| Agent, Agent skill | 에이전트, 에이전트 스킬 |
| “Agent changes” (folder name) | unchanged |
| Request and Response, Messages | 요청과 응답, 메시지 |
| Query Parameters, Scheme, Path | 쿼리 매개변수, 스킴, 경로 |
| Duration, Start Time, First Byte | 소요 시간, 시작 시간, 첫 바이트 |
| DNS Lookup, TCP Connect, TLS Handshake, Waiting (TTFB), Content Download | DNS 조회, TCP 연결, TLS 핸드셰이크, 대기(TTFB), 콘텐츠 다운로드 |
| Pending, Receiving, Paused, Failed, Capturing | 대기 중, 받는 중, 일시 정지됨, 실패, 캡처 중 |
| Filter, Advanced filters, Condition | 필터, 고급 필터, 조건 |
| Pin, Archive, Restore | 고정, 보관, 복원 |
| Highlight | 강조 |
| Sent, Received (WebSocket) | 보냄, 받음 |
| Payload | 페이로드 |
| OK, Cancel, Delete, Rename, Close, Save, Continue, Back | 확인, 취소, 삭제, 이름 변경, 닫기, 저장, 계속, 뒤로 |
| Armed, Off (Breakpoints) | 켜짐, 꺼짐 |
| Pause, Resume | 일시 정지, 재개 |
| Drop (Breakpoint: closes the connection, sends nothing) | 연결 끊기 |
| Discard (edits) | 버리기 |
| Match, Pattern, Wildcard, Regex | 일치, 패턴, 와일드카드, 정규식 |
| Action (Rewrite) | 동작 |
| When, Then (rule editor) | 다음과 일치하면, 다음 동작 실행 |
| Local File, Inline Body | 로컬 파일, 인라인 바디 |
| Phase | 단계 |
| is, is not, contains, does not contain, starts with, ends with | 다음과 같음, 다음과 같지 않음, 포함, 포함하지 않음, 다음으로 시작, 다음으로 끝남 |
| Content Type, Size | 콘텐츠 유형, 크기 |
| Emulator, Physical Device, Phone | 에뮬레이터, 실제 기기, 폰 |
| Profile (iOS configuration profile) | 프로파일 |
| Full trust | 전체 신뢰 |
| Listener, Endpoint, Probe | 리스너, 엔드포인트, 프로브 |
| Verify, Verification (first capture) | 확인 |
| Tap (device steps) | 탭합니다 |
| Lens Card (on screen and in share previews) | Lens 카드 |
| macOS App, iOS Device, iOS Sim, Native App, Bot (traffic origin) | macOS 앱, iOS 기기, iOS 시뮬레이터, 네이티브 앱, 봇 |
| Android Emulator (traffic origin) | Android 에뮬레이터 ("Android" unchanged) |
| This Mac, Device, Apple Device, Unknown (sending device) | 이 Mac, 기기, Apple 기기, 알 수 없음 (iPhone, iPad, Android, Mac, Windows PC and Linux unchanged) |
| Client (Traffic column, Detail address), App (Detail) | 클라이언트, 앱 |
