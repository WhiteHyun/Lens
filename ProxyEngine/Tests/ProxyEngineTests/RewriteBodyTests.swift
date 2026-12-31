import Foundation
import NIOHTTP1
import Testing
@testable import ProxyEngine

struct RewriteBodyTests {
  @Test(arguments: CompressedSSEFixture.encodings, RewritePhase.allCases)
  func `Modify Body changes what a compressed body says`(encoding: String, phase: RewritePhase) async throws {
    let body = try CompressedSSEFixture(encoding: encoding)
    let sent = await apply(
      [.modify("안녕", to: "hello", phase: phase)],
      to: ["Content-Type": "text/plain", "Content-Encoding": encoding, "Transfer-Encoding": "chunked"],
      body.first + body.last,
    )
    #expect(sent.text == "data: first hello\r\n\r\ndata: second\n\n")
    #expect(sent.headers == ["Content-Type: text/plain", "Content-Length: 35"])
  }

  @Test(arguments: RewritePhase.allCases)
  func `Replace Body leaves nothing that tells of the body it replaces`(phase: RewritePhase) async throws {
    let sent = try await apply(
      [.replace(with: #"{"a":2}"#, phase: phase)],
      to: Self.digested,
      gzip(Data(#"{"a":1}"#.utf8)),
    )
    #expect(sent.text == #"{"a":2}"#)
    #expect(sent.headers == ["Content-Type: application/json", "ETag: \"a\"", "Content-Length: 7"])
  }

  @Test
  func `Modify Body leaves nothing that tells of the bytes it changed`() async throws {
    let sent = try await apply([.modify("1", to: "2")], to: Self.digested, gzip(Data(#"{"a":1}"#.utf8)))
    #expect(sent.text == #"{"a":2}"#)
    #expect(sent.headers == ["Content-Type: application/json", "ETag: \"a\"", "Content-Length: 7"])
  }

  @Test(arguments: [RewriteAction.modify("3", to: "4"), .modify("[0-9]{2}", to: "4", regex: true), .modify("1", to: "1")])
  func `a body the rule finds nothing to change in goes on as it came`(action: RewriteAction) async throws {
    let body = try gzip(Data(#"{"a":1}"#.utf8))
    let sent = await apply([action], to: Self.digested, body)
    #expect(sent.body == body)
    #expect(sent.headers == Self.digested.map { "\($0.name): \($0.value)" })
  }

  @Test
  func `Modify Body keeps every piece of a body compressed in pieces`() async throws {
    let sent = try await apply(
      [.modify("Ada", to: "Grace")],
      to: ["Content-Type": "text/plain", "Content-Encoding": "gzip"],
      gzip(Data("Ada, ".utf8)) + gzip(Data("Alan, Ada".utf8)),
    )
    #expect(sent.text == "Grace, Alan, Grace")
  }

  private static let digested: HTTPHeaders = [
    "Content-Type": "application/json",
    "Content-Encoding": "gzip",
    "Transfer-Encoding": "chunked",
    "Content-MD5": "abc",
    "Digest": "sha-256=abc",
    "Content-Digest": "sha-256=:abc=:",
    "Repr-Digest": "sha-256=:abc=:",
    "ETag": "\"a\"",
  ]

  @Test(arguments: [
    [RewriteAction.modify("Ada", to: "Grace"), .modify("Alan", to: "Edsger"), .modify("Grace", to: "Barbara")],
    [.modify("Ada", to: "Grace"), .replace(with: "Barbara")],
    [.replace(with: "Ada"), .modify("Ada", to: "Barbara")],
  ])
  func `an action reads what the one before it wrote`(actions: [RewriteAction]) async throws {
    let sent = try await apply(
      actions,
      to: ["Content-Type": "text/plain", "Content-Encoding": "gzip"],
      gzip(Data("Ada".utf8)),
    )
    #expect(sent.text == "Barbara")
    #expect(sent.headers == ["Content-Type: text/plain", "Content-Length: 7"])
  }

  @Test(arguments: [
    [RewriteAction.setHeader("Content-Encoding", "br"), .replace(with: "b")],
    [.replace(with: "b"), .setHeader("Content-Encoding", "br")],
    [.setHeader("Content-Encoding", "br"), .modify("a", to: "b")],
    [.modify("a", to: "b"), .setHeader("Content-Encoding", "br")],
  ])
  func `a header the rule sets stays`(actions: [RewriteAction]) async throws {
    let sent = try await apply(
      actions,
      to: ["Content-Type": "text/plain", "Content-Encoding": "gzip"],
      gzip(Data("a".utf8)),
    )
    #expect(sent.text == "b")
    #expect(sent.headers.sorted() == ["Content-Encoding: br", "Content-Length: 1", "Content-Type: text/plain"])
  }

  @Test
  func `a body is read as the headers it came with say`() async throws {
    let sent = try await apply(
      [
        .removeHeader("Content-Encoding"),
        .setHeader("Content-Type", "text/plain; charset=utf-8"),
        .modify("취소", to: "완료"),
      ],
      to: ["Content-Type": "text/html; charset=euc-kr", "Content-Encoding": "gzip"],
      gzip(#require("취소됨".data(using: Self.eucKR))),
    )
    #expect(sent.text == "완료됨")
    #expect(sent.headers == ["Content-Type: text/plain; charset=utf-8", "Content-Length: 9"])
  }

  struct Text: CustomTestStringConvertible {
    let type: String
    let body: String
    var encoding: String.Encoding = .utf8
    let find: String
    let replacement: String
    let sent: String
    var sentEncoding: String.Encoding?
    var sentType: String?

    var testDescription: String {
      "\(find) to \(replacement) under \(type)"
    }
  }

  @Test(arguments: [
    Text(type: "application/json", body: "é a", find: "a", replacement: "안녕", sent: "é 안녕"),
    Text(
      type: "text/plain",
      body: "\u{1112}\u{1161}\u{11AB}",
      find: "\u{1112}\u{1161}\u{11AB}",
      replacement: "\u{D55C}",
      sent: "\u{D55C}",
    ),
    Text(
      type: "text/html; charset=euc-kr",
      body: "<p>취소</p>",
      encoding: eucKR,
      find: "취소",
      replacement: "완료",
      sent: "<p>완료</p>",
    ),
    Text(
      type: "text/plain; charset=iso-8859-1",
      body: "café",
      encoding: .isoLatin1,
      find: "caf",
      replacement: "th",
      sent: "thé",
    ),
    Text(
      type: "text/html; charset=euc-kr",
      body: "취소",
      encoding: eucKR,
      find: "소",
      replacement: "똠",
      sent: "취똠",
      sentEncoding: .utf8,
      sentType: "text/html; charset=utf-8",
    ),
    Text(
      type: "application/json; charset=iso-8859-1",
      body: "é a",
      find: "a",
      replacement: "b",
      sent: "é b",
      sentType: "application/json; charset=utf-8",
    ),
    Text(
      type: "application/json; charset=iso-8859-1",
      body: "취소",
      find: "취소",
      replacement: "완료",
      sent: "완료",
      sentType: "application/json; charset=utf-8",
    ),
    Text(
      type: "application/json; charset=iso-8859-1",
      body: "Ada",
      find: "Ada",
      replacement: "Zoé",
      sent: "Zoé",
      sentType: "application/json; charset=utf-8",
    ),
    Text(type: "application/json; charset=iso-8859-1", body: "Ada", find: "Ada", replacement: "Grace", sent: "Grace"),
  ], [false, true])
  func `Modify Body keeps the charset a body is in`(text: Text, isCompressed: Bool) async throws {
    let plain = try #require(text.body.data(using: text.encoding))
    let sent = try await apply(
      [.modify(text.find, to: text.replacement)],
      to: ["Content-Type": text.type, "Content-Encoding": isCompressed ? "gzip" : "identity"],
      isCompressed ? gzip(plain) : plain,
    )
    #expect(sent.body == text.sent.data(using: text.sentEncoding ?? text.encoding))
    #expect(sent.headers.first == "Content-Type: \(text.sentType ?? text.type)")
  }

  @Test(arguments: [
    ("application/json", "é", "application/json"),
    ("application/json; charset=iso-8859-1", "é", "application/json; charset=utf-8"),
    ("text/html; charset=euc-kr", "완료", "text/html; charset=utf-8"),
    ("text/html; charset=euc-kr", "done", "text/html; charset=euc-kr"),
  ])
  func `Replace Body is written in UTF-8`(type: String, text: String, sentType: String) async throws {
    let sent = try await apply([.replace(with: text)], to: ["Content-Type": type], #require("취소".data(using: Self.eucKR)))
    #expect(sent.text == text)
    #expect(sent.headers == ["Content-Type: \(sentType)", "Content-Length: \(text.utf8.count)"])
  }

  @Test(arguments: [
    [RewriteAction.replace(with: "é"), .setHeader("Content-Type", "application/json")],
    [.setHeader("Content-Type", "application/json"), .replace(with: "é")],
    [.modify("caf", to: ""), .setHeader("Content-Type", "text/plain; charset=utf-8")],
    [.setHeader("Content-Type", "text/plain; charset=utf-8"), .modify("caf", to: "")],
    [.replace(with: "é"), .removeHeader("Content-Type")],
  ])
  func `a body is written in the charset of the type it goes out with`(actions: [RewriteAction]) async throws {
    let sent = try await apply(
      actions,
      to: ["Content-Type": "text/html; charset=iso-8859-1"],
      #require("café".data(using: .isoLatin1)),
    )
    #expect(sent.text == "é")
    #expect(sent.headers.contains("Content-Length: 2"))
  }

  @Test
  func `a length the rule sets after the body stays`() async throws {
    let type = "text/plain; charset=utf-8"
    let sent = try await apply(
      [.modify("caf", to: ""), .setHeader("Content-Type", type), .setHeader("Content-Length", "9")],
      to: ["Content-Type": "text/html; charset=iso-8859-1"],
      #require("café".data(using: .isoLatin1)),
    )
    #expect(sent.text == "é")
    #expect(sent.headers == ["Content-Type: \(type)", "Content-Length: 9"])
  }

  private static let eucKR: String.Encoding = HTTPCharset.encoding(forContentTypeHeader: "text/html; charset=euc-kr")

  struct Unread: CustomTestStringConvertible {
    let testDescription: String
    let headers: HTTPHeaders
    let body: Data
  }

  @Test(arguments: try [
    Unread(
      testDescription: "an image, compressed",
      headers: ["Content-Type": "image/png", "Content-Encoding": "gzip"],
      body: gzip(png),
    ),
    Unread(
      testDescription: "an image under a charset any bytes fit",
      headers: ["Content-Type": "image/png; charset=iso-8859-1"],
      body: png,
    ),
    Unread(
      testDescription: "a file that is compressed itself",
      headers: ["Content-Type": "application/gzip"],
      body: gzip(Data("IHDR".utf8)),
    ),
    Unread(
      testDescription: "half of a compressed body",
      headers: ["Content-Type": "text/plain", "Content-Encoding": "gzip"],
      body: gzip(Data("IHDR".utf8)).dropLast(10),
    ),
    Unread(
      testDescription: "a body compressed in a way Lens doesn't know",
      headers: ["Content-Type": "text/plain", "Content-Encoding": "dcb"],
      body: Data([0xFF, 0x44, 0x43, 0x42]) + Data("IHDR".utf8),
    ),
    Unread(
      testDescription: "text in a charset nothing names",
      headers: ["Content-Type": "text/plain"],
      body: Data("IHDR ".utf8) + Data([0xC3, 0xEB]),
    ),
  ])
  func `Modify Body leaves a body alone that it can't read`(item: Unread) async {
    let sent = await apply([.modify("IHDR", to: "changed"), .modify("(?s).+", to: "a", regex: true)], to: item.headers, item.body)
    #expect(sent.body == item.body)
    #expect(sent.headers == item.headers.map { "\($0.name): \($0.value)" })
  }

  private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D]) + Data("IHDR".utf8)

  @Test(arguments: ["utf-8", "gzip", ""])
  func `a body that is plain text whatever its encoding is called can be changed`(name: String) async {
    let sent = await apply(
      [.modify("Ada", to: "Grace")],
      to: ["Content-Type": "text/plain", "Content-Encoding": name],
      Data("Ada".utf8),
    )
    #expect(sent.text == "Grace")
    #expect(sent.headers == ["Content-Type: text/plain", "Content-Length: 5"])
  }

  private struct Sent {
    let headers: [String]
    let body: Data?

    var text: String? {
      body.map { String(decoding: $0, as: UTF8.self) }
    }
  }

  private func apply(_ actions: [RewriteAction], to headers: HTTPHeaders, _ body: Data) async -> Sent {
    let engine = await RewriteEngine()
    switch actions[0].phase {
    case .request:
      let head = HTTPRequestHead(version: .http1_1, method: .POST, uri: "/", headers: headers)
      let sent = engine.applyRequestActions(actions, head: head, body: body)
      return Sent(headers: sent.0.headers.map { "\($0.name): \($0.value)" }, body: sent.1)

    case .response:
      let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: headers)
      let sent = engine.applyResponseActions(actions, head: head, body: body)
      return Sent(headers: sent.0.headers.map { "\($0.name): \($0.value)" }, body: sent.1)
    }
  }
}

@MainActor
@Suite(.serialized)
struct RewriteBodyWireTests {
  @Test(arguments: [RewriteAction.modify("shipped", to: "cancelled"), .replace(with: #"{"status":"cancelled"}"#)], [false, true])
  func `a client reads the changed body of a compressed response, and the next one`(
    action: RewriteAction,
    tls: Bool,
  ) async throws {
    try await withOrder(tls: tls, action) { fixture in
      let answers = try await fixture.answers(to: ["/order", "/next"])
      #expect(answers == [#"{"status":"cancelled"}"#, "200 on 1 new", #"{"next":true}"#, "200 on 0 new"])
    }
  }

  @Test
  func `Traffic has the response as it came and as it went on`() async throws {
    try await withOrder(tls: false, .modify("shipped", to: "cancelled")) { fixture in
      _ = try await fixture.answers(to: ["/order"])
      let recorded = try #require(try await fixture.lastTransaction { $0.modifiedResponse != nil && $0.responseBody != nil })
      #expect(recorded.responseBody == Self.order)
      #expect(HTTPBodyText.header("Content-Encoding", in: recorded.responseHeaders ?? []) == "gzip")
      let modified = try #require(recorded.modifiedResponse)
      #expect(modified.body == Data(#"{"status":"cancelled"}"#.utf8))
      #expect(modified.headers.elementsEqual([("Content-Type", "application/json"), ("Content-Length", "22")], by: ==))
    }
  }

  @Test(arguments: [false, true])
  func `a server reads the changed body of a compressed request`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      fixture.rewrite.rules = [RewriteRule(name: "Name", matchPattern: "*/received", actions: [
        .modify("Ada", to: "Grace", phase: .request)
      ])]
      let file = fixture.directory.appendingPathComponent("body.gz")
      try gzip(Data(#"{"name":"Ada"}"#.utf8)).write(to: file)
      let received = try await fixture.request(
        path: "/received",
        body: "@\(file.path)",
        headers: ["Content-Type: application/json", "Content-Encoding: gzip"],
      ).text
      #expect(received.hasSuffix("\n\n{\"name\":\"Grace\"}"))
      #expect(received.contains("\nContent-Length: 16\n"))
      #expect(!received.contains("Content-Encoding"))
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test(arguments: [false, true])
  func `a body in chunks that the rule finds nothing to change in arrives whole`(tls: Bool) async throws {
    let chunks = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nship\r\n3\r\nped\r\n0\r\n\r\n"
    let answers = [
      "GET /order": Data(chunks.utf8),
      "GET /next": preparedAnswer("Content-Type: text/plain", body: Data("next".utf8)),
    ]
    let fixture = try await RuleWireFixture(tls: tls) { PreparedOrigin(answers: answers) }
    fixture.rewrite.rules = [RewriteRule(name: "Order", matchPattern: "*/order", actions: [.modify("lost", to: "found")])]
    do {
      #expect(try await fixture.answers(to: ["/order", "/next"]) == ["shipped", "200 on 1 new", "next", "200 on 0 new"])
    } catch {
      try? await fixture.close()
      throw error
    }
    try await fixture.close()
  }

  @Test
  func `a request in chunks that the rule finds nothing to change in arrives whole`() async throws {
    let fixture = try await RuleWireFixture(tls: false)
    do {
      fixture.rewrite.rules = [RewriteRule(name: "Name", matchPattern: "*/received", actions: [
        .modify("lost", to: "found", phase: .request)
      ])]
      let received = try await fixture.request(path: "/received", body: "Ada", headers: ["Transfer-Encoding: chunked"]).text
      #expect(received.hasSuffix("\n\nAda"))
      #expect(received.lowercased().contains("transfer-encoding: chunked"))
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  private static let order = try? gzip(Data(#"{"status":"shipped"}"#.utf8))

  private func withOrder(
    tls: Bool,
    _ action: RewriteAction,
    _ body: (RuleWireFixture) async throws -> Void,
  ) async throws {
    let answers = try [
      "GET /order": preparedAnswer(
        "Content-Type: application/json\r\nContent-Encoding: gzip",
        body: #require(Self.order),
      ),
      "GET /next": preparedAnswer("Content-Type: application/json", body: Data(#"{"next":true}"#.utf8)),
    ]
    let fixture = try await RuleWireFixture(tls: tls) { PreparedOrigin(answers: answers) }
    fixture.rewrite.rules = [RewriteRule(name: "Order", matchPattern: "*/order", actions: [action])]
    do {
      try await body(fixture)
    } catch {
      try? await fixture.close()
      throw error
    }
    try await fixture.close()
  }
}

extension RewriteAction {
  static func modify(
    _ find: String,
    to replacement: String,
    regex: Bool = false,
    phase: RewritePhase = .response,
  ) -> Self {
    Self(type: .modifyBody, phase: phase, findPattern: find, replaceString: replacement, useRegex: regex)
  }

  static func replace(with text: String, phase: RewritePhase = .response) -> Self {
    Self(type: .replaceBody, phase: phase, bodyContent: text)
  }

  static func setHeader(_ name: String, _ value: String) -> Self {
    Self(type: .modifyHeader, phase: .response, headerName: name, headerValue: value)
  }

  static func removeHeader(_ name: String) -> Self {
    Self(type: .removeHeader, phase: .response, headerName: name)
  }
}
