import AppFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensDatabase
import LensMCPProtocol
import LensPersistence
import Testing
import TrafficFeature
@testable import Lens
@testable import ProxyEngine

struct ChatQuestionTests {
  private static func labels(_ question: String) -> [String]? {
    guard case let .find(search) = ChatQuestion(question) else { return nil }
    return search.labels
  }

  @Test(arguments: [
    ("원인이 thumbnail_url이 null인 호떡모찌 베이글 블로그 글 4건이 어디있어?", ["thumbnail_url: null", "호떡모찌", "베이글", "블로그"]),
    ("응답 JSON 중 thumbnail_url이 null인 호떡모찌 베이글 블로그 글 건 트래픽이 뭐야?", ["thumbnail_url: null", "호떡모찌", "베이글", "블로그"]),
    ("`thumbnail_url`이 null인 호떡 트래픽이 어디 있어?", ["thumbnail_url: null", "호떡"]),
    ("김치찌개가 들어 있는 응답 있어?", ["김치찌개"]),
    ("status가 완료인 주문 응답 찾아줘", ["status: 완료", "주문"]),
    ("price가 0인 상품 찾아줘", ["price: 0", "상품"]),
    ("상태 코드가 500인 결제 요청 어디 있어?", ["HTTP 500", "결제"]),
    ("POST 요청 중에 쿠폰 들어간 거 있어?", ["POST", "쿠폰"]),
    (#"\ud638\ub5a1 들어 있는 트래픽 어디 있어?"#, [#"\ud638\ub5a1"#]),
    ("🥞 들어 있는 응답 찾아줘", ["🥞"]),
    ("Which request returned order 88213?", ["order", "88213"]),
    ("Where is the request with thumbnail_url null?", ["thumbnail_url: null"]),
    ("find the response where is_active is false", ["is_active: false"]),
    (#"Show me responses containing "not found""#, ["not found"]),
    ("Find requests to /v1/payments", ["/v1/payments"]),
    ("로그인 요청 있어?", ["로그인"]),
    ("호떡 응답 찾아줄 수 있어?", ["호떡"]),
    ("Show me the login requests", ["login"]),
    ("How many login requests are there?", ["login"]),
  ])
  func `a question about specific traffic gives the conditions it names`(_ question: String, _ expected: [String]) {
    #expect(Self.labels(question) == expected)
  }

  @Test(arguments: [
    ("https://api.example.com/v1/menus?id=3&token=abc 요청 어디 있어?", ["api.example.com/v1/menus"]),
    ("http://localhost:3000/v1/menus/에서 온 응답 찾아줘", ["localhost:3000/v1/menus"]),
    ("Where is https://api.example.com/v1/%ED%98%B8%EB%96%A1?", ["api.example.com/v1/호떡"]),
    ("/v1/menus?id=3 요청 찾아줘", ["/v1/menus"]),
    ("localhost:3000 요청 찾아줘", ["localhost:3000"]),
  ])
  func `a URL is looked for by its host and path`(_ question: String, _ expected: [String]) {
    #expect(Self.labels(question) == expected)
  }

  @Test(arguments: [
    ("500 에러 난 결제 요청 찾아줘", ["HTTP 500", "결제"]),
    ("응답이 404인 요청 찾아줘", ["HTTP 404"]),
    ("Which request returned 500?", ["HTTP 500"]),
    ("Where is the response with status code 422?", ["HTTP 422"]),
    ("5xx 응답 찾아줘", ["HTTP 5xx"]),
    ("Where are the 4xx requests?", ["HTTP 4xx"]),
    ("500번대 에러 찾아줘", ["HTTP 5xx"]),
    ("가격이 500인 메뉴 찾아줘", ["가격", "500", "메뉴"]),
    ("주문번호 500 요청 찾아줘", ["주문번호", "500"]),
    ("Find the response with amount 500", ["amount", "500"]),
  ])
  func `a number is a status only where the question says so`(_ question: String, _ expected: [String]) {
    #expect(Self.labels(question) == expected)
  }

  @Test(arguments: [
    ("POST로 보낸 요청 찾아줘", ["POST"]),
    ("GET으로 보낸 menus 요청 찾아줘", ["GET", "menus"]),
    ("post 요청 찾아줘", ["POST"]),
    ("Find delete requests with coupon", ["DELETE", "coupon"]),
    ("Find the blog post response", ["blog", "post"]),
  ])
  func `a method is read with a particle and in lowercase`(_ question: String, _ expected: [String]) {
    #expect(Self.labels(question) == expected)
  }

  @Test(arguments: [
    "어떤 오류부터 확인하면 좋을까?",
    "어떤 요청이 문제야?",
    "이 요청에 뭐가 문제야?",
    "어디가 문제야?",
    "이상한 요청 있어?",
    "이 응답 코드가 뭘 의미해?",
    "어떤 요청부터 확인해야 해?",
    "전체 요청이 몇 개야?",
    "지금까지 요청 몇 건 캡처했어?",
    "응답 시간이 긴 요청 보여줘",
    "캐시할 수 있는 요청 있어?",
    "성공한 요청은 몇 건이야?",
    "Which requests should I look at first?",
    "What is wrong with this request?",
    "What headers should this request have?",
    "Is there any request that timed out?",
    "Show me the latest request",
    "What can I do to speed up these requests?",
    "Where is the time spent?",
    "Did you find any problems?",
    "반복해서 보낸 요청이 있어?",
    "P95는 중앙값보다 얼마나 높아?",
    "왜 실패했어?",
    "이 응답은 느린 편이야?",
    "Which errors should I check first?",
    "Are any requests repeated?",
    "How does P95 compare to the median?",
    "Why did this fail?",
    "Is this response slow?",
    "캡처 멈춰줘",
    "이 응답으로 한 번만 모킹해 줘.",
    "Would you mock this?",
    "어떤 요청이 가장 느려?",
    "요청이 몇 건이야?",
    "이 요청 어디서 보낸 거야?",
    "에러 난 요청 어디 있어?",
    "Where should I look first?",
  ])
  func `other questions stay with the model`(_ question: String) {
    #expect(ChatQuestion(question, previous: ChatSearch(terms: [.text("호떡")])) == .other)
  }

  @Test
  func `a question that points back repeats the last search`() {
    let last = ChatSearch(terms: [.text("호떡")])

    #expect(ChatQuestion("아니, 그 트래픽이 어디있냐고", previous: last) == .find(last))
    #expect(ChatQuestion("아니, 그 트래픽이 어디있냐고") == .unclear)
    #expect(ChatQuestion("호떡", answersUnclear: true) == .find(last))
    #expect(ChatQuestion("호떡") == .other)
  }

  @Test(arguments: [
    "호떡이 없는 응답 찾아줘",
    "호떡이 안 들어 있는 응답 찾아줘",
    "호떡 말고 붕어빵 있는 응답 찾아줘",
    "thumbnail_url이 null이 아닌 트래픽 찾아줘",
    "응답이 없는 요청 찾아줘",
    "find responses without coupon",
    "Find a response with no thumbnail",
    "Where is the response where thumbnail_url is not null?",
  ])
  func `a question that rules something out is not searched as its opposite`(_ question: String) {
    #expect(ChatQuestion(question, previous: ChatSearch(terms: [.text("쿠폰")])) == .unclear)
  }

  @Test
  func `only a question about errors is about errors`() {
    for question in ["어떤 오류부터 볼까?", "Which errors should I check?", "503이 왜 나?", "5xx가 많아?", "뭐가 문제야?", "What's wrong?"] {
      #expect(ChatQuestion.isAboutErrors(question), "\(question)")
    }
    for question in ["호떡모찌 글 4건이 어디 있어?", "P95가 뭐야?", "order 45001"] {
      #expect(!ChatQuestion.isAboutErrors(question), "\(question)")
    }
  }
}

@MainActor
struct ChatFindingsTests {
  private static let menu = #"""
    {"menus":[{"title":"\ud638\ub5a1\ubaa8\ucc0c A","thumbnail_url":"https://cdn.example/a.png"},
    {"pad":"\#(String(repeating: "x", count: 45000))"},
    {"title":"\ud638\ub5a1\ubaa8\ucc0c B","thumbnail_url":null},{"title":"\ube44\ube54\ubc25","thumbnail_url":null}]}
    """#

  private let app: AppState
  private let chat: TrafficChat

  init() throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    app = AppState(persistence: persistence)
    chat = app.trafficChat
  }

  @discardableResult
  private func capture(
    _ body: String,
    path: String = "/v1/menus",
    status: Int = 200,
    requestHeaders: [(String, String)] = [],
  ) async throws -> UUID {
    let id = UUID()
    let store = app.coordinator.trafficStore
    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com\(path)")),
      host: "api.example.com",
      headers: requestHeaders,
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    store.recordResponse(
      transactionId: id,
      statusCode: status,
      statusMessage: "",
      headers: [("Content-Type", "application/json")],
      body: Data(body.utf8),
    )
    for _ in 0 ..< 200 where app.trafficMirror.transaction(byId: id)?.statusCode == nil {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(app.trafficMirror.transaction(byId: id)?.statusCode == status)
    return id
  }

  private func ask(_ question: String) async throws -> TrafficChat.Message {
    chat.draft = question
    chat.send(
      space: app.activeSpaceId,
      read: { _ in
        Issue.record("Measurements were read for a search")
        return nil
      },
      find: app.chatFindings,
      respond: { _ in
        Issue.record("The model was asked")
        return TrafficChatReply(intent: .answer, answer: "4건입니다")
      },
    )
    for _ in 0 ..< 400 where chat.busy {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(!chat.busy)
    return try #require(chat.messages.last)
  }

  @Test
  func `asking for a null thumbnail gives the request that has it, ready to open`() async throws {
    let id = try await capture(Self.menu)
    try await capture(#"{"title":"\ud638\ub5a1\ubaa8\ucc0c","thumbnail_url":"https://cdn.example/b.png"}"#)
    try await capture(#"{"detail":"missing"}"#, path: "/analysis/action-record", status: 422)

    let answer = try await ask("thumbnail_url이 null인 호떡 트래픽이 어디 있어?")

    let findings = try #require(answer.findings)
    #expect(answer.text == "Found 1 request.")
    #expect(answer.measurements == nil)
    #expect(findings.count == 1)
    let match = try #require(findings.matches.first)
    #expect(match.id == id)
    #expect(match.request.method == "GET")
    #expect(match.request.status == 200)
    #expect(match.request.route == "api.example.com/v1/menus")
    #expect(match.body.occurrences == [
      .init(label: "thumbnail_url: null", count: 2, isTruncated: false),
      .init(label: "호떡", count: 2, isTruncated: false),
    ])
    let excerpt = try #require(match.body.excerpts.first)
    #expect(match.body.excerpts.count == 1)
    #expect(excerpt.text.contains(#""title":"호떡모찌 B","thumbnail_url":null"#))
    #expect(excerpt.text.count < 200)
    #expect(excerpt.segments.filter(\.isMatch).map(\.text) == ["호떡", #""thumbnail_url":null"#])
    app.showInTraffic(match.id)
    #expect(app.appStore.traffic.pendingSelection == id)
  }

  @Test
  func `a follow-up shows the same requests again`() async throws {
    let id = try await capture(Self.menu)
    _ = try await ask("thumbnail_url이 null인 호떡 트래픽이 어디 있어?")

    let answer = try await ask("아니, 그 트래픽이 어디있냐고")

    #expect(answer.findings?.matches.map(\.id) == [id])
  }

  @Test
  func `nothing found says so with the conditions and no number`() async throws {
    try await capture(#"{"title":"\ube44\ube54\ubc25"}"#)
    try await capture(#"{"detail":"missing"}"#, status: 422)

    let answer = try await ask("김치찌개 글 4건이 어디 있어?")

    let findings = try #require(answer.findings)
    #expect(findings.count == 0)
    #expect(findings.matches.isEmpty)
    #expect(findings.search.labels == ["김치찌개"])
    #expect(!answer.text.contains { $0.isNumber })
  }

  @Test
  func `requests that meet some of the conditions are not called a match`() async throws {
    let id = try await capture(Self.menu)

    let answer = try await ask("thumbnail_url이 null인 호떡모찌 블로그 글 4건이 어디있어?")

    let findings = try #require(answer.findings)
    #expect(findings.count == 0)
    #expect(answer.text == "No request meets every condition. These come closest.")
    #expect(findings.matches.map(\.id) == [id])
    #expect(findings.matches.first?.missing == ["블로그"])
  }

  @Test
  func `the count covers every match and the newest are listed`() async throws {
    var ids = [UUID]()
    for _ in 0 ..< 7 {
      try await ids.append(capture(#"{"title":"\ud638\ub5a1"}"#))
    }

    let answer = try await ask("호떡 들어 있는 응답 찾아줘")

    #expect(answer.text == "Found 7 requests.")
    #expect(answer.findings?.matches.map(\.id) == ids.suffix(5).reversed())
  }

  @Test
  func `a search reads neither headers nor the query`() async throws {
    try await capture(#"{"ok":true}"#, path: "/items?token=letmein", requestHeaders: [("Authorization", "Bearer s3cr3t")])

    for question in ["letmein 들어 있는 요청 찾아줘", "s3cr3t 들어 있는 요청 찾아줘"] {
      #expect(try await ask(question).findings?.matches.isEmpty == true, "\(question)")
    }
    #expect(try await ask("/items 요청 찾아줘").findings?.count == 1)
  }

  @Test
  func `a pasted URL finds its request, port and escapes included`() async throws {
    let id = try await capture(#"{"ok":true}"#, path: ":8443/v1/%ED%98%B8%EB%96%A1?page=2")
    try await capture(#"{"ok":true}"#, path: "/v1/menus?page=2")

    for address in [
      "https://api.example.com:8443/v1/%ED%98%B8%EB%96%A1?page=2",
      "https://api.example.com/v1/%ED%98%B8%EB%96%A1",
    ] {
      #expect(try await ask("\(address) 요청 어디 있어?").findings?.matches.map(\.id) == [id], "\(address)")
    }
  }

  @Test
  func `a class of statuses finds each of them`() async throws {
    try await capture(#"{"ok":true}"#)
    let first = try await capture(#"{"detail":"down"}"#, status: 500)
    let second = try await capture(#"{"detail":"busy"}"#, status: 503)
    try await capture(#"{"detail":"missing"}"#, status: 404)

    #expect(try await ask("5xx 응답 찾아줘").findings?.matches.map(\.id) == [second, first])
  }

  @Test
  func `the scope stays the attached request`() async throws {
    try await capture(#"{"title":"\ud638\ub5a1"}"#)
    let other = try await capture(#"{"title":"\ube44\ube54\ubc25"}"#)
    chat.attachment = try ChatAttachment(#require(app.trafficMirror.transaction(byId: other)))

    let answer = try await ask("이 응답에 호떡이 들어 있어? 어디 있어?")

    #expect(answer.findings?.count == 0)
    #expect(answer.text == "The attached request doesn’t meet every condition.")
  }

  @Test
  func `a question without conditions asks for them and takes the answer`() async throws {
    let id = try await capture(#"{"title":"\ud638\ub5a1"}"#)

    let asked = try await ask("그 트래픽 어디 있어?")
    #expect(asked.asksWhatToFind)
    #expect(asked.findings == nil)

    #expect(try await ask("호떡").findings?.matches.map(\.id) == [id])
  }

  @Test
  func `recent errors come only with a question about errors`() async throws {
    try await capture(#"{"detail":"missing"}"#, status: 422)

    for (question, expected) in [("P95가 뭐야?", 0), ("어떤 오류부터 봐야 해?", 1)] {
      chat.draft = question
      chat.send(space: app.activeSpaceId, read: app.chatMeasurements, find: app.chatFindings, respond: { _ in
        TrafficChatReply(intent: .answer, answer: "ok")
      })
      for _ in 0 ..< 400 where chat.busy {
        try await Task.sleep(for: .milliseconds(5))
      }
      let evidence = try #require(chat.messages.last?.measurements)
      #expect(evidence.references.count == expected, "\(question)")
      #expect(evidence.showsRecentErrors == (expected > 0), "\(question)")
    }
  }

  @Test
  func `an emoji and a broken escape at the edge of an excerpt stay whole`() async throws {
    let pancakes = String(repeating: #"\ud83e\udd5e"#, count: 40)
    try await capture(#"{"a":"\#(pancakes)\ud638\ub5a1\#(pancakes)","b":"\ud83e"}"#)

    let excerpt = try #require(await ask("호떡 들어 있는 응답 찾아줘").findings?.matches.first?.body.excerpts.first)

    #expect(excerpt.text.hasPrefix("…🥞"))
    #expect(excerpt.text.hasSuffix("🥞…"))
    #expect(!excerpt.text.unicodeScalars.contains("\u{FFFD}"))
  }
}
