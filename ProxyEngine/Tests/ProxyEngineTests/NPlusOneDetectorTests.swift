import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct NPlusOneDetectorTests {
  private let base: Date = .init(timeIntervalSince1970: 1_764_000_000)

  private func call(
    _ path: String,
    at offset: TimeInterval,
    method: String = "GET",
    host: String = "api.example.com",
    client: String? = "192.168.0.7",
    accept: String? = nil,
  ) -> HttpTransaction {
    HttpTransaction(
      id: UUID(),
      sequenceNumber: 0,
      startTime: base.addingTimeInterval(offset),
      method: method,
      url: URL(string: "https://\(host)\(path)")!,
      host: host,
      requestHeaders: accept.map { [("Accept", $0)] } ?? [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: client,
    )
  }

  private func marks(_ calls: [HttpTransaction]) -> [NPlusOneDetector.Mark?] {
    var detector = NPlusOneDetector()
    return calls.map { detector.mark(for: $0) }
  }

  private func users(_ count: Int, every gap: TimeInterval = 0.1, from start: TimeInterval = 0) -> [HttpTransaction] {
    (0 ..< count).map { call("/users/\($0 + 1)", at: start + Double($0) * gap) }
  }

  @Test
  func `the fifth item asked for one by one marks the run, the first four too`() {
    let calls = users(6)
    let marks = marks(calls)
    #expect(marks.prefix(4).allSatisfy { $0 == nil })
    #expect(marks[4] == NPlusOneDetector.Mark(group: calls[0].id, ids: calls.prefix(5).map(\.id)))
    #expect(marks[5] == NPlusOneDetector.Mark(group: calls[0].id, ids: [calls[5].id]))
  }

  @Test
  func `four items, or a pause longer than a second, aren't an N+1`() {
    #expect(marks(users(4)).allSatisfy { $0 == nil })
    let calls = users(3) + users(2, from: 2.5).map { _ in call("/users/9", at: 2.5) }
    #expect(marks(calls).allSatisfy { $0 == nil })
    #expect(marks(users(6, every: 0.9)).compactMap(\.self).count == 2)
  }

  @Test
  func `the same URL again is a duplicate, not another item`() {
    let calls = (0 ..< 6).map { call("/users/1", at: Double($0) * 0.1) }
    #expect(marks(calls).allSatisfy { $0 == nil })
  }

  @Test
  func `calls are of one kind by method, host, client and the URL without its ids`() {
    let mixed = [
      call("/users/1", at: 0),
      call("/users/2", at: 0.1, client: "192.168.0.8"),
      call("/users/3", at: 0.2, host: "other.example.com"),
      call("/users/4", at: 0.3, method: "DELETE"),
      call("/users/5", at: 0.4),
    ]
    #expect(marks(mixed).allSatisfy { $0 == nil })
    let queried = (1 ... 5).map { call("/users?id=\($0)", at: Double($0) * 0.1) }
    #expect(marks(queried)[4]?.ids.count == 5)
  }

  @Test
  func `a run whose calls were all removed is forgotten, one with a call left goes on`() {
    var detector = NPlusOneDetector()
    let calls = users(6)
    for call in calls {
      _ = detector.mark(for: call)
    }
    detector.forget(Set(calls.dropLast().map(\.id)))
    let seventh = call("/users/7", at: 0.6)
    #expect(detector.mark(for: seventh) == NPlusOneDetector.Mark(group: calls[0].id, ids: [seventh.id]))

    detector.forget(Set(calls.map(\.id) + [seventh.id]))
    #expect(detector.mark(for: call("/users/8", at: 0.7)) == nil)
  }

  @Test
  func `images, fonts, media, scripts and stylesheets load one by one rightly`() {
    let images = (1 ... 6).map { call("/photos/\($0).jpg", at: Double($0) * 0.1) }
    #expect(marks(images).allSatisfy { $0 == nil })
    let accepted = (1 ... 6).map { call("/photos/\($0)", at: Double($0) * 0.1, accept: "image/avif,image/webp") }
    #expect(marks(accepted).allSatisfy { $0 == nil })
  }

  @Test
  func `a browser's preflights before each call aren't a run of their own`() {
    let preflights = (1 ... 6).map { call("/users/\($0)", at: Double($0) * 0.1, method: "OPTIONS") }
    #expect(marks(preflights).allSatisfy { $0 == nil })
  }

  private func seconds(_ offset: TimeInterval) -> Int {
    Int(base.addingTimeInterval(offset).timeIntervalSince1970)
  }

  private func milliseconds(_ offset: TimeInterval) -> Int {
    Int(base.addingTimeInterval(offset).timeIntervalSince1970 * 1000)
  }

  @Test
  func `a poll that adds the time or a random number to get past a cache asks for one thing`() {
    let jQuery = (0 ..< 6).map { call("/status?_=\(1_700_000_000_000 + $0)", at: Double($0) * 0.1) }
    #expect(marks(jQuery).allSatisfy { $0 == nil })
    let timed = (0 ..< 6).map { call("/status?t=\(seconds(Double($0) * 0.9))", at: Double($0) * 0.9) }
    #expect(Set(timed.map(\.url)).count >= 5)
    #expect(marks(timed).allSatisfy { $0 == nil })
    let polled = (0 ..< 6).map { call("/feed?page=1&ts=\(milliseconds(Double($0) * 0.1))", at: Double($0) * 0.1) }
    #expect(Set(polled.map(\.url)).count == 6)
    #expect(marks(polled).allSatisfy { $0 == nil })
    let fractions = (0 ..< 6).map { call("/status?time=\(seconds(0)).\(100 + $0)", at: Double($0) * 0.1) }
    #expect(marks(fractions).allSatisfy { $0 == nil })
    let random = (0 ..< 6).map { call("/status?r=0.\(8_123_456_789_012 + $0)", at: Double($0) * 0.1) }
    #expect(marks(random).allSatisfy { $0 == nil })
    let nonces = (0 ..< 6).map { call("/status?nonce=\(UUID().uuidString)", at: Double($0) * 0.1) }
    #expect(marks(nonces).allSatisfy { $0 == nil })
  }

  @Test
  func `items asked for past a cache are still an N+1`() {
    let calls = (1 ... 5).map { call("/users/\($0)?_=\(1_700_000_000_000 + $0)", at: Double($0) * 0.1) }
    #expect(marks(calls)[4]?.ids.count == 5)
    let ids = (1 ... 5).map { call("/users?id=170000000\($0)", at: Double($0) * 0.1) }
    #expect(marks(ids)[4]?.ids.count == 5)
    let messages = (1 ... 5).map { call("/messages?message_id=\(milliseconds(Double(-$0)))", at: Double($0) * 0.1) }
    #expect(marks(messages)[4]?.ids.count == 5)
    let hours = (0 ..< 5).map { call("/stats?hour=\(seconds(Double(-$0) * 3600))", at: Double($0) * 0.1) }
    #expect(marks(hours)[4]?.ids.count == 5)
  }

  @Test
  func `a cache-buster's name is left out of the call's pattern`() throws {
    let url = try #require(URL(string: "https://a.test/users/42?_=1&page=2&nocache=x"))
    #expect(NPlusOneDetector.pattern(of: url) == "/users/{id}?page")
  }

  @Test
  func `ids in a path are numbers, UUIDs and long tokens with a digit`() {
    let url = { (path: String) in NPlusOneDetector.pattern(of: URL(string: "https://a.test\(path)")!) }
    #expect(url("/users/42/orders") == "/users/{id}/orders")
    #expect(url("/items/3F2504E0-4F89-11D3-9A0C-0305E82C3301") == "/items/{id}")
    #expect(url("/files/a1b2c3d4e5f6g7h8i9") == "/files/{id}")
    #expect(url("/v1/users/me") == "/v1/users/me")
    #expect(url("/articles/how-to-write-swift") == "/articles/how-to-write-swift")
    #expect(url("/search?q=lens&page=2&q=more") == "/search?page&q")
  }

  @Test
  func `the store marks the whole run once it is one, and the filter finds it`() async throws {
    let store = TrafficStore()
    let ids = (0 ..< 5).map { _ in UUID() }
    for (index, id) in ids.enumerated() {
      try store.recordNewRequest(
        id: id,
        method: "GET",
        url: #require(URL(string: "https://api.example.com/users/\(index + 1)")),
        host: "api.example.com",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
        clientAddress: "192.168.0.7",
      )
    }
    let deadline = ContinuousClock.now + .seconds(3)
    while store.transactions.count < 5, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(store.transactions.map(\.nPlusOneGroup) == Array(repeating: ids[0], count: 5))

    let rules = FilterQueryLanguage.parse("is-n-plus-one")
    #expect(rules.count == 1)
    #expect(store.transactions.filter { rules.matches($0) }.count == 5)
    var filter = TrafficFilter()
    filter.setShowsOnlyNPlusOne(true)
    #expect(filter.showsOnlyNPlusOne)

    let row = TrafficRow(store.transactions[0])
    let decoded = try JSONDecoder().decode(TrafficRow.self, from: JSONEncoder().encode(row))
    #expect(decoded.nPlusOneGroup == ids[0])
  }
}
