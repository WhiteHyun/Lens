import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct TrafficCancellationTests {
  private let store: TrafficStore = .init()

  private func record(_ id: UUID = UUID()) async throws -> HttpTransaction {
    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
      isSentByLens: true,
    )
    await settle()
    return try #require(store.transaction(byId: id))
  }

  private func respond(_ id: UUID, body: String = "{}", isComplete: Bool = true) {
    store.recordResponse(
      transactionId: id,
      statusCode: 200,
      statusMessage: "OK",
      headers: [("Content-Type", "application/json")],
      body: Data(body.utf8),
      isComplete: isComplete,
    )
  }

  private func settle() async {
    await Task { @MainActor in }.value
  }

  @Test
  func `a cancelled request ends as a failed one that says so`() async throws {
    let request = try await record()
    #expect(request.completionTime == nil)
    let version = store.listVersion

    store.recordCancellation(of: request.id)

    #expect(request.isCancelled)
    #expect(request.connectionState == .failed)
    #expect(request.completionTime != nil)
    #expect(request.statusCode == nil)
    #expect(store.trafficListChanges(since: version).changedTransactionIDs == [request.id])
  }

  @Test
  func `what arrives after the cancel is ignored`() async throws {
    let request = try await record()
    store.recordCancellation(of: request.id)
    let ended = request.completionTime

    respond(request.id)
    store.recordModifiedResponse(
      transactionID: request.id,
      modified: ModifiedResponse(statusCode: 500, statusMessage: nil, headers: [], body: nil),
    )
    store.recordWebSocketUpgrade(transactionId: request.id)
    store.recordFailure(transactionId: request.id)
    await settle()

    #expect(request.isCancelled)
    #expect(request.connectionState == .failed)
    #expect(request.completionTime == ended)
    #expect(request.statusCode == nil)
    #expect(request.responseBody == nil)
    #expect(request.modifiedResponse == nil)
    #expect(!request.isWebSocket)
  }

  @Test
  func `what had arrived of the response stays`() async throws {
    let request = try await record()
    respond(request.id, body: "data: 1\n\n", isComplete: false)
    await settle()

    store.recordCancellation(of: request.id)
    respond(request.id, body: "data: 1\n\ndata: 2\n\n")
    await settle()

    #expect(request.connectionState == .failed)
    #expect(request.statusCode == 200)
    #expect(request.responseBody == Data("data: 1\n\n".utf8))
    #expect(request.completionTime != nil)
  }

  @Test
  func `a cancel after the answer wins, and the row keeps when it had ended`() async throws {
    let request = try await record()
    respond(request.id)
    await settle()
    #expect(request.connectionState == .completed)
    let ended = request.completionTime

    store.recordCancellation(of: request.id)

    #expect(request.isCancelled)
    #expect(request.connectionState == .failed)
    #expect(request.completionTime == ended)
  }

  @Test
  func `a second cancel changes nothing`() async throws {
    let request = try await record()
    store.recordCancellation(of: request.id)
    let ended = request.completionTime
    let version = store.updateVersion

    store.recordCancellation(of: request.id)

    #expect(request.completionTime == ended)
    #expect(store.updateVersion == version)
  }

  @Test
  func `a request cancelled before its row is there is cancelled once it is`() async throws {
    let id = UUID()
    store.recordCancellation(of: id)
    #expect(store.transactions.isEmpty)

    let request = try await record(id)

    #expect(request.isCancelled)
    #expect(request.connectionState == .failed)
    #expect(request.completionTime != nil)
    #expect(store.cancelledAhead.isEmpty)
    #expect(try await !record().isCancelled)
  }

  @Test
  func `cancels whose rows never come don't pile up`() {
    let ids = (0 ... TrafficStore.cancelledAheadLimit).map { _ in UUID() }
    for id in ids {
      store.recordCancellation(of: id)
    }
    #expect(store.cancelledAhead == Array(ids.dropFirst()))
    store.recordCancellation(of: ids[1])
    #expect(store.cancelledAhead == ids.dropFirst(2) + [ids[1]])
  }

  @Test
  func `a request cancelled after it was cleared comes back cancelled`() async throws {
    let request = try await record()
    let removal = UUID()
    store.clear(removal: removal)

    store.recordCancellation(of: request.id)
    respond(request.id)
    await settle()
    #expect(store.restore(removal))

    let restored = try #require(store.transaction(byId: request.id))
    #expect(restored.isCancelled)
    #expect(restored.connectionState == .failed)
    #expect(restored.statusCode == nil)
  }

  @Test
  func `a recording hears once that the request ended`() async throws {
    let observer = FailureObserver()
    store.recordingObserver = observer
    let request = try await record()

    store.recordCancellation(of: request.id)
    store.recordCancellation(of: request.id)

    #expect(observer.failed == [request.id])
  }

  @Test
  func `the app's mirror says it too, over the wire`() async throws {
    let answered = try await record()
    respond(answered.id)
    let request = try await record()
    let mirror = TrafficStore()
    try mirror.apply(overTheWire(store.mirrorChanges(since: 0)))
    let mirrored = try #require(mirror.transaction(byId: request.id))
    #expect(!mirrored.isCancelled)

    store.recordCancellation(of: request.id)
    try mirror.apply(overTheWire(store.mirrorChanges(since: mirror.mirroredVersion)))

    #expect(mirrored.isCancelled)
    #expect(mirrored.connectionState == .failed)
    #expect(mirrored.completionTime == request.completionTime)
    #expect(mirror.transaction(byId: answered.id)?.isCancelled == false)
  }

  private func overTheWire(_ batch: TrafficMirrorBatch) throws -> TrafficMirrorBatch {
    try JSONDecoder().decode(TrafficMirrorBatch.self, from: JSONEncoder().encode(batch))
  }
}

@MainActor
private final class FailureObserver: TrafficRecordingObserver {
  private(set) var failed: [UUID] = []

  func trafficStore(_: TrafficStore, didFail transaction: HttpTransaction) {
    failed.append(transaction.id)
  }

  func trafficStore(_: TrafficStore, didRecordRequest _: HttpTransaction) {
  }

  func trafficStore(_: TrafficStore, didUpdateResponse _: HttpTransaction) {
  }

  func trafficStore(_: TrafficStore, didUpgradeWebSocket _: HttpTransaction) {
  }

  func trafficStore(
    _: TrafficStore,
    didAppendWebSocketMessage _: WebSocketMessage,
    sortOrder _: Int,
    to _: HttpTransaction,
  ) {
  }

  func trafficStore(_: TrafficStore, didApplyRule _: AppliedRule, toTransactionID _: UUID) {
  }

  func trafficStore(_: TrafficStore, didRecordModifiedResponse _: HttpTransaction) {
  }
}
