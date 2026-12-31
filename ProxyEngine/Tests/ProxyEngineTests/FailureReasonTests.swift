import Foundation
import NIOCore
import NIOHTTP1
import NIOSSL
import Testing
@testable import ProxyEngine

@MainActor
struct FailureReasonTests {
  private let store: TrafficStore = .init()

  @Test(arguments: [
    (ECONNREFUSED, .connectionRefused),
    (ENETUNREACH, .noRoute),
    (ENETDOWN, .noRoute),
    (EHOSTUNREACH, .noRoute),
    (EHOSTDOWN, .noRoute),
    (ETIMEDOUT, .timedOut),
    (ECONNRESET, .serverClosed),
    (ECONNABORTED, .serverClosed),
    (EPIPE, .serverClosed),
    (EMFILE, .unknown),
  ] as [(CInt, FailureReason)])
  func `an error of the socket to the server tells why`(code: CInt, reason: FailureReason) {
    #expect(FailureReason(IOError(errnoCode: code, reason: "connect")) == reason)
  }

  @Test(arguments: [
    (ChannelError.connectTimeout(.seconds(10)), .timedOut),
    (ChannelError.ioOnClosedChannel, .unknown),
    (HTTPParserError.invalidEOFState, .serverClosed),
    (HTTPParserError.invalidHeaderToken, .unknown),
    (MITMSetupError.originTLSHandshakeTimedOut, .timedOut),
    (MITMSetupError.originClosedBeforeTLSHandshake, .serverClosed),
    (MITMSetupError.clientClosedDuringOriginSetup, .unknown),
    (NIOSSLError.uncleanShutdown, .serverClosed),
    (NIOSSLError.handshakeFailed(.sslError([.eofDuringHandshake])), .serverClosed),
    (NIOSSLError.handshakeFailed(.sslError([])), .unknown),
    (NIOSSLExtraError.failedToValidateHostname, .certificateNotTrusted),
  ] as [(any Error, FailureReason)])
  func `an error of what is spoken over it tells why`(error: any Error, reason: FailureReason) {
    #expect(FailureReason(error) == reason)
  }

  @Test(arguments: [
    (.timedOut, .timedOut),
    (.cannotFindHost, .hostNotFound),
    (.dnsLookupFailed, .hostNotFound),
    (.cannotConnectToHost, .connectionRefused),
    (.notConnectedToInternet, .noRoute),
    (.networkConnectionLost, .serverClosed),
    (.serverCertificateUntrusted, .certificateNotTrusted),
    (.serverCertificateHasBadDate, .certificateNotTrusted),
    (.serverCertificateHasUnknownRoot, .certificateNotTrusted),
    (.serverCertificateNotYetValid, .certificateNotTrusted),
    (.badServerResponse, .unknown),
  ] as [(URLError.Code, FailureReason)])
  func `Foundation's errors tell the same`(code: URLError.Code, reason: FailureReason) {
    #expect(FailureReason(URLError(code)) == reason)
  }

  @Test
  func `what one address of the server said counts before the one that no route leads to`() {
    let unreachable = IOError(errnoCode: ENETUNREACH, reason: "connect")
    let refused = IOError(errnoCode: ECONNREFUSED, reason: "connect")
    #expect(FailureReason(attempts: []) == .hostNotFound)
    #expect(FailureReason(attempts: [unreachable]) == .noRoute)
    #expect(FailureReason(attempts: [unreachable, refused]) == .connectionRefused)
    #expect(FailureReason(attempts: [unreachable, ChannelError.connectTimeout(.seconds(10))]) == .timedOut)
    #expect(FailureReason(attempts: [ChannelError.ioOnClosedChannel]) == .unknown)
  }

  @Test
  func `a reason is found again from what the core says of it`() {
    for reason in FailureReason.allCases where reason != .unknown {
      #expect(reason.englishSentence.flatMap(FailureReason.init(englishSentence:)) == reason)
    }
    #expect(FailureReason.unknown.englishSentence == nil)
    #expect(FailureReason(englishSentence: "The proxy is off.") == nil)
  }

  @Test
  func `the first reason stays`() async throws {
    let row = try await record()
    store.recordFailure(transactionId: row.id, reason: .connectionRefused)
    await settle()
    let ended = row.completionTime
    store.recordFailure(transactionId: row.id, reason: .clientClosed)
    await settle()

    #expect(row.connectionState == .failed)
    #expect(row.failureReason == .connectionRefused)
    #expect(row.completionTime == ended)
  }

  @Test
  func `a request that was cancelled has no reason`() async throws {
    let row = try await record(isSentByLens: true)
    store.recordFailure(transactionId: row.id, reason: .serverClosed)
    await settle()
    #expect(row.failureReason == .serverClosed)

    store.recordCancellation(of: row.id)
    store.recordFailure(transactionId: row.id, reason: .clientClosed)
    await settle()
    #expect(row.isCancelled)
    #expect(row.failureReason == .unknown)
  }

  @Test(arguments: [(false, .clientClosed), (true, .timedOut)] as [(Bool, FailureReason)])
  func `Lens hangs up on a request of its own when its time is up`(isSentByLens: Bool, reason: FailureReason) async throws {
    let row = try await record(isSentByLens: isSentByLens)
    store.recordFailure(transactionId: row.id, reason: .clientClosed)
    await settle()
    #expect(row.failureReason == reason)
  }

  @Test
  func `the app's mirror has the reason too`() async throws {
    let row = try await record()
    let mirror = TrafficStore()
    try mirror.apply(overTheWire(store.mirrorChanges(since: 0)))
    let mirrored = try #require(mirror.transaction(byId: row.id))
    #expect(mirrored.failureReason == .unknown)

    store.recordFailure(transactionId: row.id, reason: .hostNotFound)
    await settle()
    try mirror.apply(overTheWire(store.mirrorChanges(since: mirror.mirroredVersion)))
    #expect(mirrored.connectionState == .failed)
    #expect(mirrored.failureReason == .hostNotFound)
  }

  @Test
  func `a row from an older or a newer core has no reason, and is read all the same`() async throws {
    let row = try await record()
    store.recordFailure(transactionId: row.id, reason: .timedOut)
    await settle()
    let data = try JSONEncoder().encode(TrafficRow(row))
    var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(fields["failureReason"] as? String == "timedOut")

    fields["failureReason"] = "serverAsleep"
    #expect(try decode(fields).failureReason == .unknown)

    fields["failureReason"] = nil
    let older = try decode(fields)
    #expect(older.failureReason == .unknown)
    #expect(older.id == row.id)
  }

  @Test
  func `a row without a reason doesn't mention it`() async throws {
    let row = try await record()
    let data = try JSONEncoder().encode(TrafficRow(row))
    let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(fields["failureReason"] == nil)
  }

  private func record(isSentByLens: Bool = false) async throws -> HttpTransaction {
    let id = UUID()
    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
      isSentByLens: isSentByLens,
    )
    await settle()
    return try #require(store.transaction(byId: id))
  }

  private func settle() async {
    await Task { @MainActor in }.value
  }

  private func overTheWire(_ batch: TrafficMirrorBatch) throws -> TrafficMirrorBatch {
    try JSONDecoder().decode(TrafficMirrorBatch.self, from: JSONEncoder().encode(batch))
  }

  private func decode(_ fields: [String: Any]) throws -> TrafficRow {
    try JSONDecoder().decode(TrafficRow.self, from: JSONSerialization.data(withJSONObject: fields))
  }
}
