const change = (en, ko) => ({ en: { title: en[0], text: en[1] ?? '' }, ko: { title: ko[0], text: ko[1] ?? '' } });

export const RELEASES = [
  {
    version: '1.15',
    headline: { en: 'Different rules for each simulator', ko: '시뮬레이터마다 다른 규칙' },
    summary: {
      en: 'Choose which simulators and devices a rule applies to, and see the traffic of each one. The chat pane now follows the pointer when you drag it.',
      ko: '규칙을 적용할 시뮬레이터와 기기를 고르고, 기기마다 트래픽을 따로 볼 수 있습니다. 채팅 패널을 끌면 포인터를 따라 움직입니다.',
    },
    releases: [{ version: '1.15.0', date: '2026-12-30' }],
    changes: [
      change(
        ['Different rules for each simulator', 'In a Map Local, Rewrite or Breakpoint rule, or in a folder, use Sent From to choose the simulators and devices it applies to. Run one app in several simulators and give each its own responses. Requests from other devices go to the next matching rule or to the server.'],
        ['시뮬레이터마다 다른 규칙', 'Map Local, Rewrite, Breakpoint 규칙이나 폴더의 보낸 기기에서 적용할 시뮬레이터와 실기기를 고르세요. 같은 앱을 여러 시뮬레이터에서 실행하고 서로 다른 응답을 줄 수 있습니다. 다른 기기의 요청은 다음 규칙이나 서버로 갑니다.'],
      ),
      change(
        ['The chosen devices stay on your Mac', 'iCloud and exported rules carry only the fact that a rule is limited to some devices. On your other Macs, or once none of the chosen simulators is left, the rule applies to nothing and shows Choose Device Again. In a team Space, members choose devices on their own Macs, and a rule applies to every device where nobody has chosen.'],
        ['고른 기기는 이 Mac에만 저장', 'iCloud와 내보낸 규칙에는 기기를 정한 규칙이라는 표시만 들어갑니다. 내 다른 Mac에서 열거나 고른 시뮬레이터가 모두 지워지면 규칙은 적용되지 않고 기기 다시 선택이 표시됩니다. 팀 Space에서는 멤버가 각자의 Mac에서 기기를 고르고, 고르지 않은 Mac에서는 규칙이 모든 기기에 적용됩니다.'],
      ),
      change(
        ['See traffic by simulator', 'Each simulator that sends requests has a row under This Mac in the sidebar, with its apps and hosts inside. The Client column shows the simulator after the app name.'],
        ['시뮬레이터별 트래픽 보기', '요청을 보낸 시뮬레이터가 사이드바의 이 Mac 아래에 한 줄씩 생기고, 그 안에 앱과 호스트가 표시됩니다. 클라이언트 열에는 앱 이름 뒤에 시뮬레이터 이름이 붙습니다.'],
      ),
      change(
        ['Let AI set up each simulator', 'AI clients that you let change Lens can limit rules and folders to a device, and read or compare the traffic of each one. In a terminal, use <code>lens rules devices</code> and <code>lens traffic --device</code>.'],
        ['AI로 시뮬레이터마다 규칙 나누기', '변경을 허용한 AI 클라이언트가 규칙과 폴더의 기기를 정하고, 기기별 트래픽을 읽거나 비교할 수 있습니다. 터미널에서는 <code>lens rules devices</code>와 <code>lens traffic --device</code>를 쓰세요.'],
      ),
      change(
        ['Smoother chat', 'Open Lens Chat with <kbd>⌘J</kbd> and drag the grip at the start of either pane’s bar: the pane follows the pointer and the other one makes room. While Chat works you see each step, then how long the answer took. When it needs your approval, the request takes the place of the message field.'],
        ['더 부드러운 채팅', '<kbd>⌘J</kbd>로 Lens 채팅을 열고 패널 막대 앞의 손잡이를 끌면 패널이 포인터를 따라오고 다른 패널이 자리를 비켜 줍니다. 채팅이 답을 준비하는 동안 단계를 보여 주고, 답이 오면 걸린 시간을 표시합니다. 승인이 필요하면 입력창 자리에서 묻습니다.'],
      ),
    ],
  },
  {
    version: '1.14',
    headline: { en: 'OAuth 2.0, Undo for deletes, and clearer failures', ko: 'OAuth 2.0, 삭제 되돌리기, 요청이 실패한 이유' },
    summary: {
      en: 'Get and renew OAuth 2.0 tokens in Lens, bring back what you delete, and see why a request failed. You can now use Lens without an account.',
      ko: 'Lens에서 OAuth 2.0 토큰을 받고 갱신하고, 삭제한 항목을 되돌리고, 요청이 실패한 이유를 볼 수 있습니다. 이제 계정 없이도 Lens를 쓸 수 있습니다.',
    },
    releases: [{ version: '1.14.0', date: '2026-12-29' }],
    changes: [
      change(
        ['Get OAuth 2.0 tokens', 'Choose OAuth 2.0 in the Auth tab of a request or collection, then log in with your browser or use a client secret. Lens adds the token to your requests. When the server answers 401, it gets a new token and sends the request once more. A collection can also send a login request when its refresh request brings no new token.'],
        ['OAuth 2.0 토큰 받기', '요청이나 컬렉션의 인증에서 OAuth 2.0을 고르고, 브라우저로 로그인하거나 Client Secret을 사용하세요. Lens가 요청에 토큰을 붙이고, 서버가 401로 응답하면 토큰을 새로 받아 한 번 더 보냅니다. 컬렉션의 갱신 요청으로 새 토큰을 받지 못했을 때 보낼 로그인 요청도 정할 수 있습니다.'],
      ),
      change(
        ['Undo a delete', 'Rules, folders, saved requests, collections and sessions are deleted right away. Press <kbd>⌘Z</kbd> or click Undo to bring them back while Lens is open. Lens still asks first for a session with more than 200 MB of bodies, which can’t be brought back.'],
        ['삭제한 항목 되돌리기', '규칙, 폴더, 저장한 요청, 컬렉션, 세션은 이제 바로 삭제됩니다. Lens를 종료하기 전에는 <kbd>⌘Z</kbd>나 실행 취소로 되돌릴 수 있습니다. 바디가 200MB를 넘는 세션은 되돌릴 수 없으므로 삭제하기 전에 확인합니다.'],
      ),
      change(
        ['See why a request failed', 'A failed request now gives the reason, such as a server name that was not found, a refused connection or an untrusted certificate. Binary bodies open as hex, and you can search WebSocket messages. Time and size are at the end of the tab row, so the body gets more room.'],
        ['요청이 실패한 이유 보기', '서버 이름을 찾을 수 없음, 연결 거부, 신뢰할 수 없는 인증서처럼 요청이 실패한 이유를 알려 줍니다. 바이너리 바디는 16진수로 보이고, WebSocket 메시지에서도 검색할 수 있습니다. 시간과 크기는 탭 줄 끝으로 옮겨 바디를 더 넓게 볼 수 있습니다.'],
      ),
      change(
        ['Edit requests with less typing', 'Edit form bodies as rows, and keep unchecked parameters, headers and form fields with a saved request. The body editor fills the tab. With an environment such as Prod selected, Lens asks before it sends a request that can change data.'],
        ['더 편해진 요청 편집', '폼 바디를 줄 단위로 고치고, 체크를 끈 매개변수, 헤더, 폼 필드도 요청과 함께 저장할 수 있습니다. 바디 편집기는 탭의 남은 높이를 모두 씁니다. Prod 같은 운영 환경을 골랐다면 데이터를 바꿀 수 있는 요청을 보내기 전에 확인합니다.'],
      ),
      change(
        ['Open sessions in one click', 'Each session in the list shows its app, hosts, request count and failures, and one click opens it. Press <kbd>⌘O</kbd> to open a HAR file from any page, or drop one on the window.'],
        ['한 번 눌러 세션 열기', '세션 목록에서 앱, 호스트, 요청 수, 실패 수를 바로 보고 한 번 눌러 열 수 있습니다. HAR 파일은 어느 화면에서든 <kbd>⌘O</kbd>로 열거나 창에 끌어다 놓으세요.'],
      ),
      change(
        ['No account needed, and more control for AI', 'Lens asks you to sign in only when you share with a team or join one, and team members now have names and pictures. AI clients that you let change Lens can also turn the system proxy on, after you approve it. In Lens Chat, an action you approve runs even when MCP access is off, unless your organization blocks it.'],
        ['계정 없이 사용하기, AI로 할 수 있는 일', '팀과 공유하거나 팀에 참여할 때만 로그인하면 됩니다. 팀 멤버는 이름과 그림으로 보입니다. 변경을 허용한 AI 클라이언트는 승인을 받아 시스템 프록시를 켤 수도 있습니다. Lens 채팅에서 직접 승인한 동작은 MCP 접근이 꺼져 있어도 실행되며, 조직에서 막은 경우에는 실행되지 않습니다.'],
      ),
    ],
  },
  {
    version: '1.13',
    headline: { en: 'A new sidebar, and a Traffic list that stays put', ko: '새 사이드바, 보던 자리를 지키는 트래픽' },
    summary: {
      en: 'Read a request while new ones arrive, check another page and return to the same row. Breakpoints and Rewrite rules can now edit compressed bodies too.',
      ko: '새 요청이 들어와도 보던 요청을 그대로 읽고, 다른 페이지에 다녀와도 같은 행에서 이어서 볼 수 있습니다. 압축된 바디도 Breakpoint와 Rewrite로 고칠 수 있습니다.',
    },
    releases: [{ version: '1.13.0', date: '2026-12-28' }],
    changes: [
      change(
        ['New sidebar', 'All Traffic, Rules and Sessions are now tiles at the top, and you can collapse the groups below them. Press <kbd>⌘1</kbd> to <kbd>⌘4</kbd> to switch pages. If you hide the sidebar, move the pointer to the left edge of the window to show it.'],
        ['새 사이드바', '전체 트래픽, 규칙, 세션이 위쪽 타일로 바뀌었고 아래 목록은 묶음별로 접을 수 있습니다. <kbd>⌘1</kbd>~<kbd>⌘4</kbd>로 페이지를 바꾸세요. 사이드바를 가렸다면 포인터를 창 왼쪽 끝으로 옮겨 다시 볼 수 있습니다.'],
      ),
      change(
        ['Keep your place in Traffic', 'The list stays still while a request is open, and Lens remembers the row you were on for each device, app and host. Press <kbd>⌘[</kbd> and <kbd>⌘]</kbd> to go back and forward. When you open another call to the same endpoint, its body opens at the field you were reading.'],
        ['트래픽에서 보던 자리 유지하기', '요청을 열어 둔 동안에는 목록이 움직이지 않습니다. 기기, 앱, 호스트마다 보던 행을 기억하고 <kbd>⌘[</kbd>와 <kbd>⌘]</kbd>로 앞뒤 페이지를 오갈 수 있습니다. 같은 엔드포인트의 다른 요청을 열면 읽던 필드부터 보입니다.'],
      ),
      change(
        ['Edit compressed bodies', 'Breakpoints and Rewrite rules can edit bodies compressed with gzip, Brotli, deflate or Zstandard. Lens sends an edited body uncompressed and updates its headers. If a Modify Body rule had no effect on compressed responses before, it changes them now.'],
        ['압축된 바디 편집하기', 'gzip, Brotli, deflate, Zstandard로 압축된 바디를 Breakpoint와 Rewrite 규칙으로 고칠 수 있습니다. 고친 바디는 압축하지 않고 헤더를 맞춰 보냅니다. 압축된 응답에 적용되지 않던 바디 수정 규칙도 이제 적용됩니다.'],
      ),
      change(
        ['Undo a clear, save before you leave', 'Press <kbd>⌘Z</kbd> within 10 minutes to bring back requests you cleared or deleted. Lens also asks to save an edited rule before you close it, switch Spaces or quit.'],
        ['지운 요청 되돌리기, 떠나기 전에 저장하기', '트래픽을 지우거나 요청을 삭제했다면 10분 안에 <kbd>⌘Z</kbd>를 눌러 되돌리세요. 고치던 규칙을 닫거나 Space를 바꾸거나 Lens를 종료할 때는 저장할지 먼저 묻습니다.'],
      ),
      change(
        ['Find requests by what their bodies say', 'Body search now matches text that a server sends as <code>\\uXXXX</code> escapes, such as Korean. In Lens Chat, ask for requests by host, path or body text, then click a result to open it.'],
        ['바디 내용으로 요청 찾기', '서버가 <code>\\uXXXX</code>로 바꿔 보낸 한글도 바디 검색으로 찾습니다. Lens 채팅에서 호스트, 경로, 바디에 든 글자로 요청을 찾아 달라고 하고, 결과를 눌러 열어 보세요.'],
      ),
      change(
        ['Work through requests in Collections', 'Press <kbd>⌘.</kbd> to cancel a request that is still sending. Press <kbd>⇧⌘T</kbd> to reopen a closed request with its unsaved edits, or drag tabs to reorder them. In headers and parameters, Return moves to the next field and adds a row at the end.'],
        ['컬렉션에서 요청 이어서 작업하기', '응답을 기다리는 요청은 <kbd>⌘.</kbd>로 취소합니다. 닫은 요청은 <kbd>⇧⌘T</kbd>로 저장하지 않은 편집까지 다시 열고, 탭은 끌어서 순서를 바꿀 수 있습니다. 헤더와 매개변수에서 Return을 누르면 다음 칸으로 가고 마지막에는 새 행이 생깁니다.'],
      ),
    ],
  },
  {
    version: '1.12',
    headline: { en: 'Compare requests and save them together', ko: '요청을 비교하고 한 번에 저장하기' },
    summary: {
      en: 'Compare two attempts in Traffic, then drag both into a collection to run them again. This update also fixes a capture issue when you start the proxy right after opening Lens.',
      ko: '트래픽에서 첫 요청과 재시도를 비교하고, 두 요청을 컬렉션에 함께 저장해 다시 실행하세요. Lens를 열자마자 프록시를 켰을 때 캡처 목록이 비어 있던 문제도 해결했습니다.',
    },
    releases: [{ version: '1.12.0', date: '2026-12-21' }],
    changes: [
      change(
        ['Start capturing as Lens opens', 'If you turn on the proxy while Lens is still starting, it waits for the capture engine to be ready. This fixes a case where requests went through the proxy but never appeared in Traffic.'],
        ['앱 실행 직후 캡처 누락 수정', 'Lens가 시작되는 동안 프록시를 켜면 캡처 엔진이 준비된 뒤에 프록시가 시작됩니다. 요청이 프록시를 통과해도 트래픽에 표시되지 않던 문제를 고쳤습니다.'],
      ),
      change(
        ['Save multiple requests', 'Drag selected requests from Traffic over Collections. When it opens, drop them into a folder. You can undo the copy from the notification before editing the copies.'],
        ['여러 요청 한 번에 저장하기', '트래픽에서 선택한 요청을 컬렉션 위로 끌어가세요. 컬렉션이 열리면 폴더에 놓아 사본을 저장하세요. 사본을 편집하기 전에는 알림에서 복사를 취소할 수 있습니다.'],
      ),
      change(
        ['Compare requests in Traffic', 'Select a completed request, then Shift-click another. Click Compare in the preview to see only the differences side by side. Press Esc to return to your original selection.'],
        ['트래픽에서 요청 비교하기', '완료된 요청을 선택한 뒤 Shift 키를 누른 채 다른 요청을 클릭하세요. 미리보기에서 비교를 누르면 차이만 나란히 보입니다. Esc를 누르면 원래 선택한 요청으로 돌아갑니다.'],
      ),
      change(
        ['Rename a request in its tab', 'Double-click a request tab in Collections to edit its name. Press Return to save just the name and keep other edits in your draft.'],
        ['탭에서 요청 이름 바꾸기', '컬렉션에서 요청 탭을 더블클릭해 이름을 바꾸고 Return을 누르세요. 이름만 저장되고 작성 중인 다른 내용은 초안에 남습니다.'],
      ),
      change(
        ['Find the current request', 'Click the dot on a collapsed folder to reveal the open request. Hover over another folder to preview its requests without changing your selection.'],
        ['현재 요청 위치 찾기', '접힌 폴더의 점을 누르면 열어 둔 요청까지 경로가 펼쳐집니다. 다른 폴더에 마우스를 올리면 선택을 유지한 채 안에 있는 요청을 미리 볼 수 있습니다.'],
      ),
    ],
  },
  {
    version: '1.11',
    headline: { en: 'Ask Lens about captured traffic', ko: '캡처한 트래픽을 보며 Lens에 질문하기' },
    summary: {
      en: 'Open Lens Chat beside Traffic with ⌘J. Ask about errors and response times on your Mac, then turn a captured response into a one-time mock.',
      ko: '⌘J로 트래픽 옆에 Lens 채팅을 여세요. Mac에서 오류와 응답 시간을 분석하고, 캡처한 응답으로 한 번만 적용되는 모킹 규칙을 만들 수 있습니다.',
    },
    releases: [{ version: '1.11.0', date: '2026-12-19' }],
    changes: [
      change(
        ['Follow a request in chat', 'Drag a completed request into chat or click the paperclip in its details. Ask a follow-up, then click the linked request to inspect it. Resize the panes or swap sides without losing the conversation.'],
        ['요청을 첨부하고 이어서 질문하기', '완료된 요청을 채팅에 끌어 놓거나 요청 상세에서 클립을 누르세요. 이어서 질문하고 답변에 표시된 요청을 눌러 원본을 확인할 수 있습니다. 패널 크기나 위치를 바꿔도 대화가 유지됩니다.'],
      ),
      change(
        ['Analyze traffic on this Mac', 'With Apple Intelligence, ask which errors to check first or compare median and P95 response times. Lens gives the on-device model measurements without automatically including captured URLs, headers or bodies. You can also view the measurements without Apple Intelligence.'],
        ['이 Mac에서 트래픽 분석하기', 'Apple Intelligence로 어떤 오류부터 살펴볼지 묻거나 응답 시간의 중앙값과 95번째 백분위수(P95)를 비교하세요. Lens는 캡처한 URL, 헤더, 본문을 자동으로 첨부하지 않고 측정값을 온디바이스 모델에 전달합니다. Apple Intelligence가 없어도 측정값을 볼 수 있습니다.'],
      ),
      change(
        ['Approve a one-time mock', 'With read and control permissions enabled in Settings → MCP, preview the URL and response before saving a Map Local rule. Approve once or allow one-time mocks for the same method and exact URL in this chat until you revoke permission or close the chat.'],
        ['1회 모킹 승인하기', '설정 → MCP에서 읽기와 제어를 허용했다면 Map Local 규칙을 저장하기 전에 URL과 응답을 확인할 수 있습니다. 한 번만 승인하거나 이 대화에서 메서드와 전체 URL이 같은 1회 모킹을 계속 허용하세요. 대화를 닫거나 입력창 위에서 해제하면 자동 승인이 끝납니다.'],
      ),
      change(
        ['Move markers between requests', 'Place a marker before the first attempt and another before the retry. Drag a flag to adjust the boundary, then click the count to see only the requests in that group.'],
        ['요청 사이에서 구간 조정하기', '첫 시도와 재시도 직전에 각각 마커를 넣으세요. 깃발을 끌어 구간을 조정하고 건수를 누르면 해당 구간의 요청만 볼 수 있습니다.'],
      ),
      change(
        ['Keep your place across workspaces', 'Traffic and Collections now have separate sidebars. Switch between them without losing the selected request or your draft. You can also choose a Team Space theme just for this Mac.'],
        ['화면을 전환해도 작업 유지하기', '트래픽과 컬렉션에 각각 전용 사이드바가 생겼습니다. 화면을 오가도 선택한 요청과 작성 중인 내용이 유지됩니다. Team Space 테마도 이 Mac에서 따로 고를 수 있습니다.'],
      ),
      change(
        ['Connect existing MCP clients', 'The Lens bridge now uses the official MCP Swift SDK 1.0. Keep using your existing bridge command and tool names.'],
        ['기존 MCP 연결 유지하기', 'Lens 브리지에 공식 MCP Swift SDK 1.0을 적용했습니다. 기존 브리지 실행 명령과 도구 이름을 그대로 사용할 수 있습니다.'],
      ),
    ],
  },
  {
    version: '1.10',
    headline: { en: 'Save directly to your Team Space', ko: 'Team Space에 바로 저장하기' },
    summary: {
      en: 'Select a Team Space in the sidebar. Changes you save in Rules and Collections sync automatically with your team.',
      ko: '사이드바에서 Team Space를 선택하세요. 규칙과 컬렉션에서 저장한 변경 사항이 팀원에게 자동으로 동기화됩니다.',
    },
    releases: [{ version: '1.10.0', date: '2026-12-18' }],
    changes: [
      change(
        ['Edit shared rules', 'Change a mock response in Rules and click Save Rule. Teammates working in the same Team Space receive the edit without a separate publish or apply step.'],
        ['공유 규칙 편집', '규칙에서 Mock 응답을 수정하고 규칙 저장을 누르세요. 따로 발행하거나 적용할 필요 없이 같은 Team Space의 팀원에게 반영됩니다.'],
      ),
      change(
        ['Organize requests together', 'Create a collection or save a request in Collections. Other members see the updated folders and requests in the same Space.'],
        ['요청 함께 정리하기', '컬렉션에서 폴더를 만들거나 요청을 저장하세요. 팀원도 같은 Space에서 변경된 폴더와 요청을 확인할 수 있습니다.'],
      ),
      change(
        ['Choose which rules run on this Mac', 'New rules from teammates start off. Even with view-only access, you can turn them on or off on this Mac.'],
        ['이 Mac에서 실행할 규칙 선택', '팀원에게서 새로 받은 규칙은 꺼져 있습니다. 보기 전용 권한으로도 이 Mac에서 규칙을 켜거나 끌 수 있습니다.'],
      ),
    ],
  },
  {
    version: '1.9',
    headline: { en: 'Preview requests and follow a test run', ko: '요청 미리보기와 테스트 구간 추적' },
    summary: {
      en: 'Keep your place in Traffic while you inspect another request, watch response values and save the requests from one test.',
      ko: '트래픽에서 선택한 행을 유지하며 다른 요청을 살펴보세요. 응답 값의 변화를 확인하고 한 번의 테스트에서 나온 요청만 저장할 수 있습니다.',
    },
    releases: [
      { version: '1.9.0', date: '2026-12-17' },
      { version: '1.9.1', date: '2026-12-17' },
    ],
    changes: [
      change(
        ['Peek at a request', 'Hold <kbd>Shift</kbd> and click a row to preview its request and response. Press <kbd>Esc</kbd> to return to your selection. Use <kbd>Shift</kbd> with the arrow keys to select a range.'],
        ['요청 미리보기', '<kbd>Shift</kbd> 키를 누른 채 행을 클릭하면 요청과 응답이 함께 열립니다. <kbd>Esc</kbd>로 닫아도 원래 선택한 행이 유지됩니다. 여러 행을 선택할 때는 <kbd>Shift</kbd>와 위아래 방향키를 사용하세요.'],
      ),
      change(
        ['Watch a JSON value', 'Right-click a line in a JSON response to watch the last two values from that API or show the field in a Traffic column.'],
        ['JSON 값 관찰하기', 'JSON 응답에서 원하는 줄을 우클릭하세요. 같은 API에서 받은 최근 두 값을 비교하거나 트래픽 목록에 열로 추가할 수 있습니다.'],
      ),
      change(
        ['Keep Traffic above another app', 'Open Floating Traffic from Traffic Tools. Click a request to preview it or double-click to open it in the main window. While you read older rows in the main list, the counts of new requests and errors let you jump back.'],
        ['다른 앱 위에서 트래픽 확인하기', '트래픽 도구에서 플로팅 창을 여세요. 요청을 클릭하면 미리보기가, 더블클릭하면 메인 창의 상세 화면이 열립니다. 메인 목록에서 지난 요청을 읽다가 새 요청 수나 오류 수를 클릭해 해당 행으로 이동할 수 있습니다.'],
      ),
      change(
        ['Mark a test run', 'Press <kbd>⌃⌥M</kbd> to start a group or right-click an earlier request and choose Start Marker Here. See which requests overlap in the waterfall and save a group to Sessions.'],
        ['테스트 구간 표시하기', '<kbd>⌃⌥M</kbd>으로 구간을 시작하거나 지난 요청을 우클릭해 이 요청부터 구간 시작을 선택하세요. 워터폴에서 요청이 겹친 시간을 확인하고 필요한 구간만 세션에 저장할 수 있습니다.'],
      ),
      change(
        ['Review rules and debug reports', 'Right-click a request and choose Why This Rule? to compare recorded rule hits with the conditions in your current Space. Debug Snapshot creates an editable draft without headers or query values. Review the path, field names, error codes and success flags before copying.'],
        ['적용된 규칙과 디버그 보고서 확인하기', '요청을 우클릭하고 규칙 적용 이유 보기를 선택하면 캡처 당시 적용된 규칙과 현재 Space의 조건을 비교할 수 있습니다. 디버그 보고서에서는 헤더와 쿼리를 제외한 초안을 만들고 경로, 필드 이름, 오류 코드, 성공 여부를 검토한 뒤 복사할 수 있습니다.'],
      ),
      change(
        ['Team Space visibility', 'In 1.9.1, text and buttons in Team Spaces, Share as Team Space and the copy preview stay readable when a dark sidebar theme is paired with a light window.'],
        ['Team Space 표시 오류 수정', '1.9.1에서는 밝은 창에 어두운 사이드바 테마를 써도 Team Space 관리, 공유, 복사본 미리보기 화면의 글자와 버튼이 선명하게 보입니다.'],
      ),
    ],
  },
  {
    version: '1.8',
    headline: { en: 'Team Spaces, request tabs and response comparison', ko: 'Team Space, 요청 탭과 응답 비교' },
    summary: {
      en: 'Work on the same mock API with your team. Each Mac keeps running the version you chose while the draft changes.',
      ko: '팀원과 같은 Mock API를 편집하세요. 초안이 바뀌어도 각 Mac에서는 직접 선택한 버전이 계속 실행됩니다.',
    },
    releases: [{ version: '1.8.0', date: '2026-12-16' }],
    changes: [
      change(
        ['Share a Team Space', 'Sign in and right-click an empty area of the sidebar in a personal Space. Choose Share as Team Space… and check the copy of your rules and collections for secrets. Invite a viewer or editor with a single-use link. The original stays in your personal Space.'],
        ['Team Space로 공유하기', '로그인한 뒤 개인 Space의 사이드바 빈 곳을 우클릭하고 Team Space로 공유…를 선택하세요. 규칙과 컬렉션 사본에 비밀 값이 없는지 확인한 뒤 일회용 링크로 뷰어나 편집자를 초대할 수 있습니다. 원본은 개인 Space에 남습니다.'],
      ),
      change(
        ['Edit mocks together', 'Turn on Live edits to see each other’s changes and cursors in a mock response. You can work offline, review conflicts when you reconnect and restore any of the last five drafts before saving.'],
        ['Mock 함께 편집하기', '실시간 편집을 켜면 같은 Mock 응답에서 서로의 변경 내용과 커서를 볼 수 있습니다. 오프라인에서도 편집하고, 다시 연결되면 충돌을 검토하세요. 이전 초안은 최대 5개까지 복원해 저장 전에 확인할 수 있습니다.'],
      ),
      change(
        ['Request tabs and response history', 'Switch between requests in Collections without losing edits. Press <kbd>⌘S</kbd> to save the current request. In History, compare an earlier response with the latest one or open a previous request in a new tab.'],
        ['요청 탭과 응답 기록', '컬렉션에서 다른 요청으로 옮겨도 편집한 내용이 남습니다. <kbd>⌘S</kbd>로 현재 요청을 저장하세요. 기록에서 이전 응답과 최신 응답을 비교하거나 이전 요청을 새 탭에서 열 수 있습니다.'],
      ),
      change(
        ['Choose requests to import', 'Preview requests from a Postman collection or OpenAPI file, including Apidog exports. Skip requests already saved or import another copy.'],
        ['가져올 요청 선택하기', 'Postman 컬렉션이나 Apidog에서 내보낸 파일을 포함한 OpenAPI 명세에서 요청을 미리 보고 선택하세요. 이미 저장한 요청은 건너뛰거나 사본으로 가져올 수 있습니다.'],
      ),
      change(
        ['Updates in the sidebar', 'Follow download progress in Lens and choose when to restart to install the update.'],
        ['사이드바에서 업데이트 확인', 'Lens에서 다운로드 진행 상황을 확인하고 업데이트를 설치할 때 앱을 언제 다시 시작할지 고를 수 있습니다.'],
      ),
    ],
  },
  {
    version: '1.7',
    headline: { en: 'Edit requests in Collections, environments, collection auth', ko: '컬렉션에서 바로 편집, 환경, 컬렉션 인증' },
    summary: {
      en: 'Edit and send saved requests in Collections, keep variable values per environment, and set auth and headers once for a collection.',
      ko: '저장한 요청을 컬렉션에서 바로 고쳐 보내고, 환경마다 변수 값을 따로 두며, 인증과 헤더를 컬렉션에 한 번만 정합니다.',
    },
    releases: [
      { version: '1.7.0', date: '2026-12-14' },
      { version: '1.7.1', date: '2026-12-15' },
      { version: '1.7.2', date: '2026-12-15' },
    ],
    changes: [
      change(
        ['Edit requests in Collections', 'Click a saved request to edit and send it beside the list. Its parts are tabs (Auth, Headers, Body, Save from Response), and the response opens in a dock under the request. With nothing selected, the page offers New Request, Paste cURL and New Collection.'],
        ['컬렉션에서 바로 편집', '저장한 요청을 누르면 목록 옆에서 고치고 보냅니다. 요청의 내용은 탭(인증, 헤더, 바디, 응답에서 저장)으로 나뉘고, 응답은 요청 아래 도크에 열립니다. 고른 것이 없을 때는 새 요청, cURL 붙여넣기, 새 컬렉션으로 시작합니다.'],
      ),
      change(
        ['Environments', 'Keep a set of variable values for each server, such as Dev and Prod, and pick one from the menu in the request editor. A value set in the environment is used instead of the shared one of the same name.'],
        ['환경', 'Dev, Prod처럼 서버마다 변수 값을 따로 두고, 요청 편집기의 메뉴에서 하나를 고릅니다. 같은 이름의 값이 둘 다 있으면 환경의 값을 보냅니다.'],
      ),
      change(
        ['Collection auth and headers', 'Requests inherit auth (Bearer Token, Basic Auth or API Key) and headers from their collection and its parents unless you override them. Choose a Refresh Request and Lens can refresh the token on a 401, then retry the original request once.'],
        ['컬렉션 인증과 헤더', '요청에 따로 지정하지 않으면 소속 컬렉션과 상위 컬렉션의 인증(Bearer 토큰, Basic 인증, API 키)과 헤더를 사용합니다. 갱신 요청을 지정해 두면 401 응답을 받았을 때 토큰을 갱신하고 원래 요청을 한 번 더 보냅니다.'],
      ),
      change(
        ['Variables from Traffic', 'Save as Variable… on a value in Traffic stores it as a variable, and Keep Updated changes it whenever traffic to that host carries a new value. In the editors, <code>{{name}}</code> is colored, and typing <code>{{</code> lists the variables.'],
        ['트래픽에서 변수 저장', '트래픽의 값에서 변수로 저장…을 고르면 그 값이 변수가 되고, 계속 갱신을 켜면 그 호스트의 트래픽에 새 값이 실릴 때마다 바뀝니다. 편집기에서는 <code>{{name}}</code>에 색이 들어가고, <code>{{</code>를 치면 변수 목록이 뜹니다.'],
      ),
      change(
        ['Device setup and smoother scrolling in 1.7.2', 'In Settings → Connect a device, choose iPhone, Android Phone or Android Emulator to open its proxy guide. Mouse wheel scrolling is smooth by default. You can turn it off in General. Column headers in Traffic and saved sessions now line up with their values when scroll bars are always visible.'],
        ['1.7.2 기기 연결과 부드러운 스크롤', '설정 → 기기 연결에서 iPhone, Android 휴대전화, Android 에뮬레이터를 고르면 해당 기기의 프록시 설정 안내가 열립니다. 마우스 휠을 한 칸씩 돌려도 화면이 부드럽게 움직이며, 설정 → 일반에서 끌 수 있습니다. 스크롤 막대를 항상 표시할 때 트래픽과 저장된 세션의 열 제목이 값과 어긋나던 문제도 고쳤습니다.'],
      ),
      change(
        ['And more', 'In 1.7.1, request details open faster, arrow keys scroll the list less, and HTTPS works in more apps that share wildcard certificates. Traffic is faster in languages other than English. Agents using MCP read and set a collection’s auth and headers, environments, and a request’s Save from Response rules, and read multipart bodies part by part.'],
        ['그 밖에', '1.7.1에서 요청 상세 화면이 더 빨리 열리고 방향키로 이동할 때 불필요한 스크롤이 줄었습니다. 같은 와일드카드 인증서를 쓰는 일부 앱의 HTTPS 연결 오류와 영어 이외의 언어에서 목록이 버벅이던 문제도 고쳤습니다. MCP로 연결한 에이전트가 컬렉션의 인증과 헤더, 환경, 요청의 응답에서 저장 규칙을 읽고 바꾸며, multipart 바디를 파트별로 읽습니다.'],
      ),
    ],
  },
  {
    version: '1.6',
    headline: { en: 'Header and body search, request variables, match limits', ko: '헤더와 바디 검색, 요청 변수, 적용 횟수' },
    summary: {
      en: 'Search inside headers and bodies, save response values as request variables, and limit how many times a Map Local rule responds.',
      ko: '헤더와 바디를 검색하고, 응답 값을 요청 변수로 저장해 재사용하며, Map Local 규칙의 응답 횟수를 제한합니다.',
    },
    releases: [{ version: '1.6.0', date: '2026-12-04' }],
    changes: [
      change(
        ['Search headers and bodies', 'Choose where the search field looks: URL and host, headers, or bodies. Matches are marked in the body so you can step through them. Filters also match headers, bodies, and regular expressions.'],
        ['헤더와 바디 검색', '검색 필드가 찾을 범위를 URL과 호스트, 헤더, 바디 중에서 고릅니다. 찾은 결과는 바디에 표시되며 하나씩 넘겨 볼 수 있습니다. 필터도 헤더, 바디, 정규 표현식을 지원합니다.'],
      ),
      change(
        ['Request variables', 'Save a value from a response, like a login token, and send it in later requests as <code>{{name}}</code>.'],
        ['요청 변수', '로그인 토큰 같은 응답 값을 저장해 두었다가 다음 요청에 <code>{{name}}</code>으로 넣어 보냅니다.'],
      ),
      change(
        ['Map Local match limits', 'Set a rule to answer a fixed number of times, then pass later requests to the next rule or the server. Useful for testing retries.'],
        ['Map Local 적용 횟수', '규칙이 정한 횟수만 응답하고, 그다음 요청은 다음 규칙이나 서버로 넘깁니다. 재시도를 테스트할 때 씁니다.'],
      ),
      change(
        ['What’s New', 'After an update, Lens shows what’s new once. Open Help › What’s New in Lens to view it again.'],
        ['새로운 기능 안내', '업데이트 뒤 처음 실행할 때 새로운 기능을 한 번 보여 줍니다. 도움말 › Lens의 새로운 기능에서 다시 봅니다.'],
      ),
      change(
        ['And more', '<kbd>⌘K</kbd> clears traffic on the open page. Copy Method and Path copies a request as <code>POST /orders/:id</code>. Toasts stack and expand into a list under the pointer, traffic rows alternate shading, and a shared Space checks iCloud when a push doesn’t deliver changes.'],
        ['그 밖에', '<kbd>⌘K</kbd>로 열린 페이지의 트래픽을 지웁니다. 메서드와 경로 복사로 요청을 <code>POST /orders/:id</code>처럼 복사합니다. 토스트가 겹쳐 쌓이고 포인터를 올리면 목록으로 펼쳐지며, 트래픽 목록은 한 줄 걸러 음영을 넣었습니다. 공유 Space는 알림으로 변경이 오지 않으면 iCloud에 직접 확인합니다.'],
      ),
      change(
        ['Fixes', 'WebSockets to inspected hosts now open properly. Lens no longer sends headers containing line breaks, and line numbers in the body editor stay aligned while scrolling.'],
        ['고친 것', '검사하는 호스트로 가는 WebSocket이 정상적으로 열립니다. 줄바꿈이 든 헤더는 보내지 않으며, 바디 편집기의 줄 번호가 스크롤해도 어긋나지 않습니다.'],
      ),
    ],
  },
  {
    version: '1.5',
    headline: { en: 'Optional usage statistics and repeated call markers', ko: '선택하는 사용 통계, 표시되는 중복 호출' },
    summary: {
      en: 'Lens can send anonymous usage statistics and crash reports with separate switches for each, and Traffic marks repeated calls.',
      ko: '익명 사용 통계와 크래시 보고서를 각각 켜고 끌 수 있고, 트래픽에서 되풀이되는 호출을 표시합니다.',
    },
    releases: [
      { version: '1.5.0', date: '2026-11-27' },
      { version: '1.5.1', date: '2026-11-28' },
    ],
    changes: [
      change(
        ['Usage statistics, crash reports, and feedback', 'Settings › Privacy adds separate switches for usage statistics and crash reports, both on by default. Use Help › Send Feedback… to message the team. Lens never sends anything from your traffic. <a href="/privacy">What Lens sends</a>'],
        ['사용 통계, 크래시 보고서, 피드백', '설정 › 개인정보 보호에서 사용 통계와 크래시 보고서를 각각 끌 수 있으며, 처음에는 켜져 있습니다. 도움말 › 피드백 보내기…로 팀에 메시지를 보냅니다. 트래픽 내용은 보내지 않습니다. <a href="/privacy?lang=ko">Lens가 보내는 것</a>'],
      ),
      change(
        ['Duplicate and N+1 call markers', 'Traffic marks a call that repeats one just made as Duplicate, and a quick run of calls fetching one item at a time as N+1. Cache-busters in the URL don’t hide either.'],
        ['중복 호출과 N+1 호출을 표시합니다', '방금 한 호출을 되풀이하면 중복으로, 항목을 하나씩 잇달아 부르면 N+1로 표시합니다. URL에 캐시 버스터가 붙어 있어도 구분합니다.'],
      ),
      change(
        ['Rules from API specs', 'View a Map Local body beside its Swift or Kotlin model. Rules imported from a spec generate models from that spec, turn listed values into enums, and keep the schema aligned with the rule.'],
        ['API 명세로 만든 규칙', 'Map Local 바디 옆에 Swift나 Kotlin 모델을 함께 봅니다. 명세에서 가져온 규칙은 명세에 맞춰 모델을 만들고, 나열된 값은 enum으로 바꾸며, 스키마도 규칙에 따라 갱신합니다.'],
      ),
      change(
        ['Separate Request window and Xcode themes', 'Edit requests in their own window. Code views can use Xcode theme colors, with separate themes for light and dark mode.'],
        ['요청 창과 Xcode 테마', '요청을 별도 창에서 편집합니다. 코드 화면에 Xcode 테마 색상을 적용할 수 있으며, 라이트 모드와 다크 모드 테마를 따로 고릅니다.'],
      ),
      change(
        ['Tidier sidebar', 'Groups show with indentation, and hosts sit inside a collapsed Domains group. Click the address or port on the status card to copy it.'],
        ['정리된 사이드바', '그룹은 들여쓰기로 구분하고, 호스트는 접힌 도메인 그룹 안에 모았습니다. 상태 카드의 주소나 포트를 클릭하면 복사합니다.'],
      ),
      change(
        ['Smoother scrolling under heavy traffic', 'The window no longer redraws on every recorded request, so long captures scroll smoothly. The main window reopens at its last position and size.'],
        ['트래픽이 많아도 밀리지 않습니다', '요청을 기록할 때마다 창을 다시 그리지 않아 긴 캡처도 부드럽게 스크롤됩니다. 메인 창은 닫았을 때의 위치와 크기로 다시 열립니다.'],
      ),
    ],
  },
  {
    version: '1.4',
    headline: { en: 'Traffic in sortable columns', ko: '열로 보는 트래픽' },
    summary: {
      en: 'Traffic and saved sessions display one row per request in sortable columns, and requests from this Mac show the app that sent them.',
      ko: '트래픽과 저장한 세션을 정렬할 수 있는 열로 한 줄씩 보여 주고, 이 Mac의 요청에는 보낸 앱 이름을 붙입니다.',
    },
    releases: [
      { version: '1.4.0', date: '2026-11-23' },
      { version: '1.4.1', date: '2026-11-23' },
      { version: '1.4.2', date: '2026-11-23' },
      { version: '1.4.3', date: '2026-11-23' },
      { version: '1.4.4', date: '2026-11-23' },
      { version: '1.4.5', date: '2026-11-23' },
      { version: '1.4.6', date: '2026-11-23' },
      { version: '1.4.7', date: '2026-11-23' },
      { version: '1.4.8', date: '2026-11-24' },
      { version: '1.4.9', date: '2026-11-24' },
    ],
    changes: [
      change(
        ['One row per request', 'Traffic and saved sessions show each request on a single line. Click any column header to sort by it.'],
        ['요청마다 한 줄씩 표시', '트래픽과 저장한 세션에서 요청이 한 줄씩 보입니다. 열 제목을 클릭하면 그 기준으로 정렬합니다.'],
      ),
      change(
        ['App names on local requests', 'Requests from this Mac display the app that sent them, even when the app connects through the Mac’s network address.'],
        ['요청을 보낸 앱 표시', '이 Mac에서 보낸 요청에 앱 이름이 붙습니다. 앱이 Mac의 네트워크 주소로 Lens에 연결해도 표시합니다.'],
      ),
      change(
        ['Hosts first, request beside response', 'Connections Lens doesn’t inspect lead with their host, and the Detail dock opens with the request and response side by side.'],
        ['호스트가 먼저, 요청과 응답은 나란히', 'Lens가 검사하지 않는 연결은 호스트를 먼저 보여 주고, 상세 도크는 요청과 응답을 나란히 놓고 열립니다.'],
      ),
      change(
        ['One body editor', 'Every body Lens sends uses a single JSON-aware editor, and the Request panel starts with one address bar.'],
        ['바디 편집기 통합', 'Lens가 보내는 모든 바디를 JSON을 지원하는 편집기 하나로 고치고, 요청 패널은 주소 막대 하나에서 시작합니다.'],
      ),
      change(
        ['Easier rule organization', 'Rule rows start with their method and status. Drag and drop follows the pointer, with grouping and Ungroup support.'],
        ['정리하기 쉬운 규칙', '규칙 행 앞에 메서드와 상태를 표시합니다. 끌어다 놓을 때 포인터를 따라 움직이며, 묶기와 그룹 해제를 지원합니다.'],
      ),
      change(
        ['Fixes', 'Create Rule saves again, and you can select <code>.har</code> and <code>.lensrules</code> files again. Re-importing an API spec keeps its rules, and sync recreates a Space if iCloud no longer has it.'],
        ['고친 것', '규칙 생성이 다시 저장되고, <code>.har</code>와 <code>.lensrules</code> 파일을 다시 고를 수 있습니다. API 명세를 다시 가져와도 규칙이 사라지지 않으며, iCloud에 없는 Space는 동기화할 때 다시 만듭니다.'],
      ),
    ],
  },
  {
    version: '1.3',
    headline: { en: 'QA scenarios from OpenAPI specs', ko: 'OpenAPI로 만드는 QA 시나리오' },
    summary: {
      en: 'Import an OpenAPI file as Map Local rules, manage collections inline without sheets, and see updates in the sidebar.',
      ko: 'OpenAPI 파일을 Map Local 규칙으로 가져오고, 시트 없이 컬렉션을 다루며, 사이드바에서 업데이트를 확인합니다.',
    },
    releases: [{ version: '1.3.0', date: '2026-11-21' }],
    changes: [
      change(
        ['Import an API spec', 'Import API Spec… turns an OpenAPI file into QA scenarios saved as Map Local rules.'],
        ['API 명세 가져오기', 'API 명세 가져오기…로 OpenAPI 파일을 QA 시나리오용 Map Local 규칙으로 바꿉니다.'],
      ),
      change(
        ['Collections without sheets', 'Create and rename collections right in the row, save requests to a collection directly from Traffic, and build a new collection from selected rows.'],
        ['시트 없이 다루는 컬렉션', '컬렉션을 그 행에서 만들고 이름을 바꿉니다. 트래픽에서 바로 컬렉션에 저장하고, 고른 행으로 새 컬렉션을 만들 수 있습니다.'],
      ),
      change(
        ['Updates in the sidebar', 'When an update is ready, the sidebar shows a notice with Restart and Update.'],
        ['사이드바 업데이트 알림', '업데이트가 준비되면 사이드바에 알림이 뜨고, 재시작하고 업데이트로 바로 적용합니다.'],
      ),
      change(
        ['System Proxy switch', 'The status card includes a switch to route this Mac’s traffic through Lens or stop it.'],
        ['시스템 프록시 스위치', '상태 카드의 스위치로 이 Mac의 트래픽을 Lens로 보내거나 멈춥니다.'],
      ),
      change(
        ['Requests by device', 'Each request labels the device it came from. Traffic lists inspected requests first and collapses connections it didn’t read.'],
        ['기기별 요청 표시', '요청마다 보낸 기기를 표시합니다. 트래픽은 Lens가 읽은 요청을 먼저 보여 주고, 읽지 않은 연결은 접어 둡니다.'],
      ),
      change(
        ['Editable saved sessions', 'Rename saved sessions and edit their details.'],
        ['저장한 세션 이름과 정보 수정', '저장한 세션의 이름과 세부 정보를 고칠 수 있습니다.'],
      ),
    ],
  },
  {
    version: '1.2',
    headline: { en: 'Korean interface and per-host inspection', ko: '한국어 지원과 호스트별 검사' },
    summary: {
      en: 'Lens adds a Korean interface, decrypts only the hosts you list, and lets agents keep working when the app is closed.',
      ko: '메뉴와 창, 설정을 한국어로 지원하고, 적어 둔 호스트만 복호화하며, 앱을 닫아도 에이전트가 계속 일합니다.',
    },
    releases: [{ version: '1.2.0', date: '2026-11-19' }],
    changes: [
      change(
        ['Lens in Korean', 'Menus, windows, and settings are translated into Korean.'],
        ['한국어 지원', 'Lens의 메뉴, 창, 설정을 한국어로 제공합니다.'],
      ),
      change(
        ['Inspect only listed hosts', 'Lens decrypts only the hosts you specify. Other connections appear as single rows with a one-step option to add their host. Agents can read and add to the list too.'],
        ['고른 호스트만 검사', '적어 둔 호스트만 복호화합니다. 나머지 연결은 한 줄씩 보이고, 클릭 한 번으로 검사 목록에 더할 수 있습니다. 에이전트도 목록을 읽고 추가합니다.'],
      ),
      change(
        ['Android setup', 'Set up an Android phone or the Android Emulator step by step.'],
        ['Android 설정 안내', 'Android 폰과 Android 에뮬레이터를 차례대로 설정합니다.'],
      ),
      change(
        ['Agents work with the app closed', 'AI agents and the <code>lens</code> command can read traffic, change rules, and record sessions even when the Lens window isn’t open.'],
        ['앱을 닫아도 일하는 에이전트', 'Lens 창을 닫아 두어도 AI 에이전트와 <code>lens</code> 명령이 트래픽을 읽고 규칙을 바꾸며 세션을 기록합니다.'],
      ),
      change(
        ['One theme editor', 'Pick Space themes in a single theme editor that now renders every theme.'],
        ['통합 테마 편집기', 'Space의 테마를 테마 편집기 하나에서 고르며, 모든 테마를 이 편집기가 그립니다.'],
      ),
      change(
        ['Rewrite to another server', 'A Rewrite rule’s Modify URL action can route a request to a different server.'],
        ['다른 서버로 Rewrite', 'Rewrite 규칙의 URL 수정으로 요청을 다른 서버에 보냅니다.'],
      ),
    ],
  },
  {
    version: '1.1',
    headline: { en: 'Free for everyone, with MCP for AI agents', ko: '무료 전환, AI 에이전트를 위한 MCP' },
    summary: {
      en: 'Lens is now free, and Claude Code, Codex, and Cursor can read captured traffic over MCP.',
      ko: 'Lens가 무료가 되었고, Claude Code, Codex, Cursor가 MCP로 캡처한 트래픽을 읽습니다.',
    },
    releases: [
      { version: '1.1.0', date: '2026-11-11' },
      { version: '1.1.1', date: '2026-11-11' },
    ],
    changes: [
      change(
        ['Lens is free', 'No license and no trial.'],
        ['무료로 제공', '라이선스와 체험 기간이 없습니다.'],
      ),
      change(
        ['AI agents over MCP', 'Claude Code, Codex, and Cursor can read traffic Lens captures. With your permission, they can also change rules, handle paused breakpoints, and replay requests.'],
        ['MCP로 연결하는 AI 에이전트', 'Claude Code, Codex, Cursor가 Lens의 트래픽을 읽습니다. 허용하면 규칙을 바꾸고, 멈춘 Breakpoint를 처리하며, 요청을 다시 보낼 수도 있습니다.'],
      ),
      change(
        ['The lens command and agent skill', 'Control Lens from a terminal with the <code>lens</code> command line tool, and use Install Skill to add a Lens skill for agents.'],
        ['lens 명령과 스킬', '<code>lens</code> 명령줄 도구로 터미널에서 Lens를 다루고, 스킬 설치로 에이전트용 Lens 스킬을 추가합니다.'],
      ),
      change(
        ['Rules and collections in folders', 'All rules live on one Rules page organized in folders, and collections support nested folders too.'],
        ['폴더로 정리하는 규칙과 컬렉션', '모든 규칙이 규칙 페이지 하나에 폴더로 모이고, 컬렉션에도 폴더를 만들 수 있습니다.'],
      ),
      change(
        ['One Request panel and Command Bar', 'Use a single Request panel anywhere in the app, run pasted cURL commands as requests, and press <kbd>⌘L</kbd> to open the Command Bar.'],
        ['통합 요청 패널과 명령 막대', '앱 어디서나 같은 요청 패널을 쓰고, 붙여 넣은 cURL 명령을 바로 실행합니다. <kbd>⌘L</kbd>로 명령 막대를 엽니다.'],
      ),
      change(
        ['Import and export', 'Export and import rules as <code>.lensrules</code> files and sessions as HAR.'],
        ['가져오기와 내보내기', '규칙은 <code>.lensrules</code> 파일로, 세션은 HAR 형식으로 내보내고 가져옵니다.'],
      ),
    ],
  },
  {
    version: '1.0',
    headline: { en: 'The first Lens', ko: '첫 Lens' },
    summary: {
      en: 'A native HTTPS debugging proxy for Mac with rules, Spaces, and sessions from the start.',
      ko: '규칙, Space, 세션을 갖춘 Mac용 네이티브 HTTPS 디버깅 프록시입니다.',
    },
    releases: [
      { version: '1.0.0', date: '2026-02-15' },
      { version: '1.0.1', date: '2026-07-10' },
      { version: '1.0.2', date: '2026-08-19' },
      { version: '1.0.3', date: '2026-08-19' },
      { version: '1.0.4', date: '2026-08-19' },
      { version: '1.0.5', date: '2026-08-20' },
      { version: '1.0.6', date: '2026-08-20' },
      { version: '1.0.7', date: '2026-10-17' },
      { version: '1.0.8', date: '2026-10-17' },
      { version: '1.0.9', date: '2026-10-18' },
      { version: '1.0.10', date: '2026-10-19' },
      { version: '1.0.11', date: '2026-10-19' },
    ],
    changes: [
      change(
        ['Decrypted HTTPS and WebSockets', 'Capture HTTP and HTTPS traffic on your Mac and decrypt it with per-host certificates. WebSocket messages appear as they arrive.'],
        ['HTTPS 복호화와 WebSocket', 'Mac의 HTTP와 HTTPS 트래픽을 캡처하고 호스트별 인증서로 복호화합니다. WebSocket 메시지도 오가는 대로 보여 줍니다.'],
      ),
      change(
        ['Map Local, Rewrite, and Breakpoints', 'Answer requests with local files, edit headers and bodies on the fly, or pause a request or response to modify it before it continues.'],
        ['Map Local, Rewrite, Breakpoints', '요청에 로컬 파일로 응답하고, 헤더와 바디를 즉석에서 바꾸며, 요청이나 응답을 멈춰 고친 뒤 보냅니다.'],
      ),
      change(
        ['Spaces', 'Give each project its own Space with separate rules, sessions, and saved requests. Spaces sync with iCloud and can be shared with your team.'],
        ['Space', '프로젝트마다 규칙, 세션, 저장한 요청을 따로 관리하는 Space를 둡니다. Space는 iCloud로 동기화하고 팀과 공유할 수 있습니다.'],
      ),
      change(
        ['Sessions and Collections', 'Record captures into sessions to reopen later, and store frequent requests in Collections.'],
        ['세션과 컬렉션', '캡처를 세션으로 기록해 두었다가 다시 열고, 자주 쓰는 요청은 컬렉션에 모아 둡니다.'],
      ),
      change(
        ['iPhone and iOS Simulator', 'Follow step-by-step guides to set up an iPhone or the iOS Simulator and trust Lens’s certificate.'],
        ['iPhone과 iOS 시뮬레이터', 'iPhone이나 iOS 시뮬레이터를 설정하고 Lens 인증서를 신뢰하는 과정을 차례대로 안내합니다.'],
      ),
      change(
        ['Crash-safe proxy and in-app updates', 'If Lens quits unexpectedly, its helper turns the System Proxy back off so your network keeps working. Updates arrive inside Lens.'],
        ['크래시에 안전한 프록시와 앱 내 업데이트', 'Lens가 갑자기 종료되어도 헬퍼가 시스템 프록시를 꺼서 네트워크가 끊기지 않습니다. 새 버전은 Lens 안에서 바로 받습니다.'],
      ),
    ],
  },
];

export function compareVersions(a, b) {
  const pa = a.split('.').map(Number);
  const pb = b.split('.').map(Number);
  for (let i = 0; i < Math.max(pa.length, pb.length); i += 1) {
    const d = (pa[i] || 0) - (pb[i] || 0);
    if (d !== 0) return d;
  }
  return 0;
}

export function publishedReleases(releases = RELEASES) {
  return [...releases].sort((a, b) => compareVersions(b.version, a.version));
}
