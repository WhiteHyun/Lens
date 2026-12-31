import Foundation
import NIOCore
import NIOHTTP1
import Testing
@testable import ProxyEngine

@MainActor
@Suite(.serialized)
struct HeldBodyWireTests {
  @Test(arguments: [false, true])
  func `a compressed body edited to another is read right, and so is the next response`(tls: Bool) async throws {
    try await withWire(tls: tls) { wire in
      let answers = try await wire.answers { held in
        #expect(held.headers.contains { $0 == ("Content-Encoding", "gzip") })
        held.headers.removeAll { $0.0 == "Content-Encoding" }
        held.body = Data(#"{"status":"cancelled"}"#.utf8)
      }
      #expect(answers == [#"{"status":"cancelled"}"#, "200 on 1 new", #"{"next":true}"#, "200 on 0 new"])
    }
  }

  @Test(arguments: [false, true])
  func `a compressed body nobody edited goes on compressed`(tls: Bool) async throws {
    try await withWire(tls: tls) { wire in
      let answers = try await wire.answers { $0.headers.append(("X-Seen", "1")) }
      #expect(answers == [#"{"status":"shipped"}"#, "200 on 1 new", #"{"next":true}"#, "200 on 0 new"])
    }
  }

  @Test(arguments: [204, 304], [false, true])
  func `a response made one without a body leaves the next one alone`(status: UInt, tls: Bool) async throws {
    try await withWire(tls: tls) { wire in
      let answers = try await wire.answers {
        $0.statusCode = status
        $0.statusMessage = nil
      }
      #expect(answers == ["\(status) on 1 new", #"{"next":true}"#, "200 on 0 new"])
    }
  }

  @Test(arguments: [(204, "No Content"), (304, "Not Modified")])
  func `a response made one without a body is its head only`(status: UInt, reason: String) async throws {
    try await withWire(tls: false) { wire in
      let sent = try await wire.bytes(for: "GET /held") {
        $0.statusCode = status
        $0.statusMessage = nil
        $0.body = Data("typed".utf8)
      }
      #expect(sent == [
        "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Encoding: gzip\r\n\r\n",
        HeldBodyWire.last,
      ])
    }
  }

  @Test
  func `a response made an interim one is its head only and ends the connection`() async throws {
    try await withWire(tls: false) { wire in
      let sent = try await wire.bytes(for: "GET /held") {
        $0.statusCode = 103
        $0.statusMessage = "Early Hints"
      }
      #expect(sent == [
        "HTTP/1.1 103 Early Hints\r\nContent-Type: application/json\r\nContent-Encoding: gzip\r\n\r\n"
      ])
    }
  }

  @Test(arguments: ["Content-Length: 1234", "transfer-encoding: chunked"])
  func `the answer to a HEAD is its head only`(framing: String) async throws {
    let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\(framing)\r\n\r\n"
    let answers = ["HEAD /held", "HEAD /plain"].map { ($0, Data(head.utf8)) }
    try await withWire(tls: false, answers: Dictionary(uniqueKeysWithValues: answers)) { wire in
      let passedOn = try await wire.bytes(for: "HEAD /plain")
      #expect(passedOn == [head, HeldBodyWire.last])

      let resumed = try await wire.bytes(for: "HEAD /held") { _ in }
      #expect(resumed == [head, HeldBodyWire.last])

      let edited = try await wire.bytes(for: "HEAD /held") {
        $0.statusCode = 404
        $0.statusMessage = nil
        $0.body = Data("typed".utf8)
      }
      #expect(edited == [
        "HTTP/1.1 404 Not Found\r\nContent-Type: application/json\r\n\(framing)\r\n\r\n",
        HeldBodyWire.last,
      ])
    }
  }

  @Test
  func `an event stream keeps its framing, whatever was typed`() async throws {
    let events = "Content-Type: text/event-stream\r\ntransfer-encoding: chunked\r\n\r\nc\r\ndata: lamp\n\n\r\n0\r\n\r\n"
    try await withWire(tls: false, answers: ["GET /held": Data("HTTP/1.1 200 OK\r\n\(events)".utf8)]) { wire in
      let sent = try await wire.bytes(for: "GET /held") {
        $0.statusCode = 201
        $0.statusMessage = nil
        $0.headers[1].1 = "identity"
        $0.headers.append(("Content-Length", "5"))
      }
      #expect(sent == ["HTTP/1.1 201 Created\r\n\(events)", HeldBodyWire.last])
    }
  }

  @Test(arguments: [204, 304], [false, true])
  func `an event stream made a response without a body ends the connection`(status: UInt, tls: Bool) async throws {
    try await withWire(tls: tls, answers: ["GET /held": Data(HeldBodyWire.events.utf8)]) { wire in
      let answers = try await wire.answers {
        $0.statusCode = status
        $0.statusMessage = nil
      }
      #expect(answers == ["\(status) on 1 new", #"{"next":true}"#, "200 on 1 new"])
    }
  }

  @Test
  func `an event stream a rule made a 204 is its head only and ends the connection`() async throws {
    try await withWire(tls: false, answers: ["GET /gone": Data(HeldBodyWire.events.utf8)]) { wire in
      let sent = try await wire.bytes(for: "GET /gone")
      #expect(sent == ["HTTP/1.1 204 No Content\r\nContent-Type: text/event-stream\r\n\r\n"])
    }
  }

  @Test
  func `an event stream that is over leaves the connection open`() async throws {
    let none = "HTTP/1.1 204 No Content\r\nContent-Type: text/event-stream\r\n\r\n"
    let answers = ["GET /none": none, "GET /held": HeldBodyWire.events + "0\r\n\r\n"]
    try await withWire(tls: false, answers: answers.mapValues { Data($0.utf8) }) { wire in
      let passedOn = try await wire.bytes(for: "GET /none")
      #expect(passedOn == [none, HeldBodyWire.last])

      let edited = try await wire.bytes(for: "GET /held") {
        $0.statusCode = 204
        $0.statusMessage = nil
      }
      #expect(edited == [none, HeldBodyWire.last])
    }
  }

  @Test
  func `a mocked answer to a HEAD is its head only`() async throws {
    try await withWire(tls: false) { wire in
      let sent = try await wire.bytes(for: "HEAD /mocked")
      #expect(sent == [
        "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 6\r\nConnection: close\r\n\r\n"
      ])
    }
  }

  @Test
  func `Traffic has the edited response as the client got it`() async throws {
    try await withWire(tls: false) { wire in
      _ = try await wire.bytes(for: "GET /held") {
        $0.statusCode = 204
        $0.statusMessage = nil
        $0.body = Data("typed".utf8)
      }
      let recorded = try await wire.recordedEdit()
      #expect(recorded.statusCode == 204)
      #expect(recorded.statusMessage == "No Content")
      #expect(recorded.headers.elementsEqual(
        [("Content-Type", "application/json"), ("Content-Encoding", "gzip")],
        by: ==,
      ))
      #expect(recorded.body == nil)
    }
  }

  @Test
  func `Traffic has no body with a response that a rule made a 204`() async throws {
    let answer = preparedAnswer("Content-Type: text/plain", body: Data("lamp".utf8))
    try await withWire(tls: false, answers: ["GET /gone": answer]) { wire in
      let sent = try await wire.bytes(for: "GET /gone")
      #expect(sent == ["HTTP/1.1 204 No Content\r\nContent-Type: text/plain\r\n\r\n", HeldBodyWire.last])
      let recorded = try await wire.recordedEdit()
      #expect(recorded.statusCode == 204)
      #expect(recorded.body == nil)
    }
  }

  private func withWire(
    tls: Bool,
    answers: [String: Data] = [:],
    _ body: (HeldBodyWire) async throws -> Void,
  ) async throws {
    let wire = try await HeldBodyWire(tls: tls, answers: answers)
    do {
      try await body(wire)
    } catch {
      try? await wire.close()
      throw error
    }
    try await wire.close()
  }
}

@MainActor
private struct HeldBodyWire {
  static let last = "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 4\r\n\r\nlast"
  static let events = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n"
    + "transfer-encoding: chunked\r\n\r\nc\r\ndata: lamp\n\n\r\n"

  private let fixture: RuleWireFixture

  init(tls: Bool, answers: [String: Data]) async throws {
    var prepared = try [
      "GET /held": preparedAnswer(
        "Content-Type: application/json\r\nContent-Encoding: gzip",
        body: gzip(Data(#"{"status":"shipped"}"#.utf8)),
      ),
      "GET /next": preparedAnswer("Content-Type: application/json", body: Data(#"{"next":true}"#.utf8)),
      "GET /last": Data(Self.last.utf8),
    ]
    prepared.merge(answers) { $1 }
    fixture = try await RuleWireFixture(tls: tls) { [prepared] in PreparedOrigin(answers: prepared) }
    fixture.breakpoint.rules = [BreakpointRule(
      name: "Pause",
      matchPattern: "*/held",
      interceptRequest: false,
      interceptResponse: true,
    )]
    fixture.breakpoint.isArmed = true
    fixture.map.rules = [MapLocalRule(
      name: "Mock",
      matchPattern: "*/mocked",
      responseSource: .inlineBody,
      responseBody: "mocked",
    )]
    fixture.rewrite.rules = [RewriteRule(name: "Gone", matchPattern: "*/gone", actions: [
      RewriteAction(type: .setStatusCode, phase: .response, statusCode: 204)
    ])]
  }

  func answers(edit: (inout BreakpointInterception) -> Void) async throws -> [String] {
    async let answers = fixture.answers(to: ["/held", "/next"])
    try await resume(edit)
    return try await answers
  }

  func bytes(for request: String, edit: ((inout BreakpointInterception) -> Void)? = nil) async throws -> [String] {
    let origin = try #require(fixture.origin.localAddress?.port)
    async let reply = fixture.exchange([request, "GET /last"].map { line in
      line.replacing(" /", with: " http://localhost:\(origin)/") + " HTTP/1.1\r\nHost: localhost:\(origin)\r\n\r\n"
    }.joined())
    if let edit {
      try await resume(edit)
    }
    let sent = try await reply
    return sent.hasSuffix(Self.last) ? [String(sent.dropLast(Self.last.count)), Self.last] : [sent]
  }

  func recordedEdit() async throws -> ModifiedResponse {
    for _ in 0 ..< 200 {
      if let edit = fixture.traffic.transactions.lazy.compactMap(\.modifiedResponse).first {
        return edit
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw NSError(domain: "No edited response", code: 1)
  }

  func close() async throws {
    try await fixture.close()
  }

  private func resume(_ edit: (inout BreakpointInterception) -> Void) async throws {
    let held = try await fixture.waitForInterception(.response)
    var edited = held
    edit(&edited)
    fixture.breakpoint.resume(interceptionId: held.id, modified: edited)
  }
}

final class PreparedOrigin: ChannelInboundHandler {
  typealias InboundIn = HTTPServerRequestPart

  private let answers: [String: Data]
  private var request = ""

  init(answers: [String: Data]) {
    self.answers = answers
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case let .head(head):
      request = "\(head.method.rawValue) \(head.uri)"

    case .body:
      break

    case .end:
      let encoder = try? context.pipeline.syncOperations.context(handlerType: HTTPResponseEncoder.self)
      let bytes = ByteBuffer(bytes: answers[request] ?? Data())
      encoder?.writeAndFlush(NIOAny(IOData.byteBuffer(bytes)), promise: nil)
    }
  }
}

func preparedAnswer(_ headers: String, body: Data) -> Data {
  Data("HTTP/1.1 200 OK\r\n\(headers)\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body
}
