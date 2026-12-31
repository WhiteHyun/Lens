import Foundation
import ProxyEngine
import Testing
@testable import TrafficFeature

@MainActor
struct DuplicateCallNoticeTests {
  private func call(_ method: String = "GET", at offset: TimeInterval = 0) -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: 0,
      startTime: Date(timeIntervalSinceReferenceDate: 1000 + offset),
      method: method,
      url: URL(string: "https://api.example.com/orders")!,
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
  }

  private func answered(_ call: HttpTransaction, status: Int = 200, body: String? = nil) -> HttpTransaction {
    call.statusCode = status
    call.completionTime = call.startTime.addingTimeInterval(0.1)
    call.responseBody = body.map { Data($0.utf8) }
    call.responseSize = body?.utf8.count ?? 0
    return call
  }

  @Test
  func `a read says what it repeats, and a write that it was sent before`() {
    #expect(
      DuplicateCallNotice.sentence(isWrite: false, gap: 0.32, responses: nil) == "Repeats a call made 320 ms earlier."
    )
    #expect(
      DuplicateCallNotice.sentence(isWrite: true, gap: 1.44, responses: .different)
        == "The same request was sent 1.4 s earlier. The responses differ."
    )
    #expect(
      DuplicateCallNotice.sentence(isWrite: false, gap: nil, responses: nil) == "Repeats a call made just before."
    )
    #expect(
      DuplicateCallNotice.sentence(isWrite: false, gap: 0.05, responses: .same)
        == "Repeats a call made 50 ms earlier. Both got the same response."
    )
  }

  @Test
  func `the two answers are compared as far as what is loaded can say`() {
    typealias Comparison = DuplicateCallNotice.ResponseComparison
    #expect(Comparison(call(), answered(call())) == nil)

    #expect(Comparison(answered(call(), body: "{}"), answered(call(), body: "{}")) == .same)
    #expect(Comparison(answered(call(), body: "{\"id\":1}"), answered(call(), body: "{\"id\":2}")) == .different)
    #expect(Comparison(answered(call(), status: 200), answered(call(), status: 304)) == .different)
    #expect(Comparison(answered(call(), body: "{}"), answered(call(), body: "{\"a\":1}")) == .different)

    let short = answered(call(), body: "{}")
    let long = answered(call(), body: "{}")
    long.responseSize = 120
    #expect(Comparison(short, long) == .same)

    let loaded = answered(call(), body: "{\"id\":1}")
    let unloaded = HttpTransaction(mirroring: TrafficRow(answered(call(), body: "{\"id\":2}")))
    #expect(!unloaded.bodiesLoaded)
    #expect(Comparison(loaded, unloaded) == .sameStatusAndSize)
    unloaded.responseSize = 99
    #expect(Comparison(loaded, unloaded) == nil)
    #expect(Comparison(answered(call(), status: 204), answered(call(), status: 204)) == .same)
  }

  @Test
  func `a write repeated is told apart from a read`() {
    #expect(DuplicateCallTag.isWrite("post"))
    #expect(DuplicateCallTag.isWrite("DELETE"))
    #expect(!DuplicateCallTag.isWrite("GET"))
    #expect(!DuplicateCallTag.isWrite("HEAD"))
  }
}
