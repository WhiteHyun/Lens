import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct DuplicateCallDetectorTests {
  private let base: Date = .init(timeIntervalSince1970: 1_764_000_000)

  private func call(
    _ method: String = "GET",
    _ url: String = "https://api.example.com/orders?page=1",
    at offset: TimeInterval,
    body: String? = nil,
    client: String? = "192.168.0.7",
    app: TrafficClientApp? = nil,
  ) -> HttpTransaction {
    HttpTransaction(
      id: UUID(),
      sequenceNumber: 0,
      startTime: base.addingTimeInterval(offset),
      method: method,
      url: URL(string: url)!,
      host: "api.example.com",
      requestHeaders: [],
      requestBody: body.map { Data($0.utf8) },
      requestSize: body?.count ?? 0,
      isHTTPS: true,
      clientAddress: client,
      clientApp: app,
    )
  }

  private func verdicts(_ calls: [HttpTransaction]) -> [UUID?] {
    var detector = DuplicateCallDetector()
    var recorded = [UUID: HttpTransaction]()
    return calls.map { call in
      call.duplicateOf = detector.duplicate(of: call) { recorded[$0] }
      recorded[call.id] = call
      return call.duplicateOf
    }
  }

  private func finished(_ call: HttpTransaction, status: Int = 200, after: TimeInterval = 0.1) -> HttpTransaction {
    call.statusCode = status
    call.completionTime = call.startTime.addingTimeInterval(after)
    call.connectionState = .completed
    return call
  }

  @Test
  func `the same call again within two seconds repeats the first`() {
    let first = finished(call(at: 0))
    let second = call(at: 1.5)
    #expect(verdicts([first, second]) == [nil, first.id])
    #expect(second.isDuplicate)
    #expect(!first.isDuplicate)
  }

  @Test
  func `later than that it is a call of its own, as polling is`() {
    let first = finished(call(at: 0))
    #expect(verdicts([first, call(at: 2.5)]) == [nil, nil])
  }

  @Test
  func `a call made while the first still waits repeats it, unless that one has waited long`() {
    let waiting = call(at: 0)
    #expect(verdicts([waiting, call(at: 6)]) == [nil, waiting.id])

    let stream = call(at: 0)
    #expect(verdicts([stream, call(at: 11)]) == [nil, nil])
  }

  @Test
  func `a call made again after it failed is a retry`() {
    let serverError = finished(call(at: 0), status: 503)
    #expect(verdicts([serverError, call(at: 0.5)]) == [nil, nil])

    let dropped = call(at: 0)
    dropped.connectionState = .failed
    #expect(verdicts([dropped, call(at: 0.5)]) == [nil, nil])

    #expect(verdicts([finished(call(at: 0), status: 429), call(at: 1)]) == [nil, nil])
    #expect(verdicts([finished(call(at: 0), status: 408), call(at: 1)]) == [nil, nil])
    let notFound = finished(call(at: 0), status: 404)
    #expect(verdicts([notFound, call(at: 1)]) == [nil, notFound.id])
  }

  @Test
  func `a call made again while Lens held the first at a breakpoint is a retry`() {
    let held = call("POST", at: 0, body: "{}")
    held.isBreakpointed = true
    #expect(verdicts([held, call("POST", at: 5, body: "{}")]) == [nil, nil])

    let released = call("POST", at: 0, body: "{}")
    released.appliedRules = [AppliedRule(ruleID: UUID(), ruleName: "Orders", kind: .breakpoint, phase: .request)]
    #expect(verdicts([released, call("POST", at: 5, body: "{}")]) == [nil, nil])
  }

  @Test
  func `another address, body, method or client is another call`() {
    #expect(verdicts([finished(call(at: 0)), call("GET", "https://api.example.com/orders?page=2", at: 0.2)]) == [nil, nil])
    #expect(verdicts([finished(call(at: 0)), call("HEAD", at: 0.2)]) == [nil, nil])
    #expect(verdicts([finished(call(at: 0)), call(at: 0.2, client: "192.168.0.9")]) == [nil, nil])
    #expect(verdicts([
      finished(call("POST", at: 0, body: #"{"event":"a1"}"#)),
      call("POST", at: 0.2, body: #"{"event":"b2"}"#),
    ]) == [nil, nil])
    let figma = TrafficClientApp(name: "Figma", bundleIdentifier: "com.figma.Desktop", path: "/Applications/Figma.app")
    let curl = TrafficClientApp(name: "curl", path: "/usr/bin/curl")
    #expect(verdicts([finished(call(at: 0, app: figma)), call(at: 0.2, app: curl)]) == [nil, nil])
  }

  @Test
  func `a call made again with a new cache-buster repeats the first`() {
    let first = finished(call("GET", "https://api.example.com/orders?page=1&_=1700000000000", at: 0))
    let again = call("GET", "https://api.example.com/orders?page=1&_=1700000000001", at: 0.3)
    #expect(verdicts([first, again]) == [nil, first.id])
    let now = Int(base.timeIntervalSince1970 * 1000)
    let timed = finished(call("GET", "https://api.example.com/orders?page=1&t=\(now)", at: 0))
    let timedAgain = call("GET", "https://api.example.com/orders?page=1&t=\(now + 300)", at: 0.3)
    #expect(verdicts([timed, timedAgain]) == [nil, timed.id])
    let other = call("GET", "https://api.example.com/orders?page=2&_=1700000000002", at: 0.3)
    #expect(verdicts([finished(call("GET", "https://api.example.com/orders?page=1&_=1", at: 0)), other]) == [nil, nil])
    let fetched = finished(call("GET", "https://api.example.com/messages?after=\(now - 5000)", at: 0))
    let fetchedLater = call("GET", "https://api.example.com/messages?after=\(now + 200)", at: 0.4)
    #expect(verdicts([fetched, fetchedLater]) == [nil, nil])
  }

  @Test
  func `a write made again with a new cache-buster is sent twice only with the same body`() {
    let url = { (buster: Int) in "https://api.example.com/orders?_=\(1_700_000_000_000 + buster)" }
    let first = finished(call("POST", url(0), at: 0, body: #"{"menu_id":4821}"#))
    let twice = call("POST", url(1), at: 0.3, body: #"{"menu_id":4821}"#)
    #expect(verdicts([first, twice]) == [nil, first.id])
    let another = call("POST", url(2), at: 0.3, body: #"{"menu_id":4822}"#)
    #expect(verdicts([finished(call("POST", url(0), at: 0, body: #"{"menu_id":4821}"#)), another]) == [nil, nil])
  }

  @Test
  func `a write sent twice with the same body repeats`() {
    let first = finished(call("POST", at: 0, body: #"{"menu_id":4821}"#))
    #expect(verdicts([first, call("POST", at: 0.3, body: #"{"menu_id":4821}"#)]) == [nil, first.id])
  }

  @Test
  func `a burst shares its first call`() {
    let first = finished(call(at: 0))
    let second = finished(call(at: 1.5))
    let third = call(at: 3)
    #expect(verdicts([first, second, third]) == [nil, first.id, first.id])
  }

  @Test
  func `what Lens sent, a tunnel and a socket don't count`() {
    let sent = call(at: 0.2)
    sent.isSentByLens = true
    #expect(verdicts([finished(call(at: 0)), sent]) == [nil, nil])
    let lens = finished(call(at: 0))
    lens.isSentByLens = true
    #expect(verdicts([lens, call(at: 0.2)]) == [nil, nil])

    #expect(verdicts([
      call("CONNECT", "https://api.example.com:443", at: 0),
      call("CONNECT", "https://api.example.com:443", at: 0.2),
    ]) == [nil, nil])

    let socket = call(at: 0)
    socket.isWebSocket = true
    #expect(verdicts([socket, call(at: 0.2)]) == [nil, nil])
  }

  @Test
  func `the store marks a repeat as it records it, and the filter finds it`() async throws {
    let store = TrafficStore()
    let url = try #require(URL(string: "https://api.example.com/orders"))
    let ids = [UUID(), UUID()]
    for id in ids {
      store.recordNewRequest(
        id: id,
        method: "GET",
        url: url,
        host: "api.example.com",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
        clientAddress: "192.168.0.7",
      )
    }
    let deadline = ContinuousClock.now + .seconds(3)
    while store.transactions.count < 2, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(store.transactions.map(\.duplicateOf) == [nil, ids[0]])

    let rules = FilterQueryLanguage.parse("is-duplicate")
    #expect(rules.count == 1)
    #expect(store.transactions.filter { rules.matches($0) }.map(\.id) == [ids[1]])

    let row = TrafficRow(store.transactions[1])
    let decoded = try JSONDecoder().decode(TrafficRow.self, from: JSONEncoder().encode(row))
    #expect(decoded.duplicateOf == ids[0])

    store.recordWebSocketUpgrade(transactionId: ids[1])
    try await Task.sleep(for: .milliseconds(100))
    #expect(store.transactions[1].duplicateOf == nil)
  }
}
