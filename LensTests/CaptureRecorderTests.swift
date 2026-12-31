import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
final class CaptureRecorderTests {
  private var feeds: [RecordingFeed] = []

  private func makeContext() throws -> (recorder: CaptureRecorder, store: CaptureStore, trafficStore: TrafficStore) {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    let store = CaptureStore(database: database)
    let recorder = CaptureRecorder(captureStore: store)
    let trafficStore = TrafficStore()
    let feed = RecordingFeed()
    feed.listen { recorder.handle($0) }
    trafficStore.recordingObserver = feed
    feeds.append(feed)
    return (recorder, store, trafficStore)
  }

  private func makeTransaction(
    id: UUID = UUID(),
    method: String = "GET",
    urlString: String = "https://api.example.com/v1/users",
    clientAddress: String? = "127.0.0.1",
  ) throws -> HttpTransaction {
    try HttpTransaction(
      id: id,
      sequenceNumber: 1,
      method: method,
      url: #require(URL(string: urlString)),
      host: "api.example.com",
      requestHeaders: [("User-Agent", "MyApp/1.0 (iPhone; iOS 17.0)")],
      requestBody: Data("hello".utf8),
      requestSize: 42,
      isHTTPS: true,
      clientAddress: clientAddress,
    )
  }

  @Test
  func `recording persists transactions and finalizes on stop`() async throws {
    let (recorder, store, trafficStore) = try makeContext()
    #expect(!recorder.isRecording)

    recorder.start(
      metadata: CaptureMetadata(name: "Login flow", tags: ["auth"], environment: "Staging"),
      spaceId: Space.defaultID,
    )
    #expect(recorder.isRecording)
    #expect(recorder.startedAt != nil)

    let transaction = try makeTransaction()
    trafficStore.recordingObserver?.trafficStore(trafficStore, didRecordRequest: transaction)
    transaction.statusCode = 200
    transaction.statusMessage = "OK"
    transaction.responseHeaders = [("Content-Type", "application/json")]
    transaction.responseBody = Data(#"{"ok":true}"#.utf8)
    transaction.responseSize = 27
    transaction.connectionState = .completed
    trafficStore.recordingObserver?.trafficStore(trafficStore, didUpdateResponse: transaction)

    #expect(recorder.recordedRequestCount == 1)

    let runId = try #require(await recorder.stop())
    #expect(!recorder.isRecording)
    #expect(recorder.startedAt == nil)

    let runs = try store.loadRuns(forSpace: Space.defaultID)
    let run = try #require(runs.first { $0.id == runId })
    #expect(run.sessionType == .recorded)
    #expect(run.name == "Login flow")
    #expect(run.tags == ["auth"])
    #expect(run.environment == "Staging")
    #expect(run.completedAt != nil)
    #expect(run.transactionCount == 1)
    #expect(run.clientSummary == "iOS Sim")

    let transactions = try store.loadTransactions(runId: runId)
    #expect(transactions.count == 1)
    #expect(transactions[0].statusCode == 200)
    #expect(try store.loadBody(transactionId: transaction.id, phase: .request) != nil)
    #expect(try store.loadBody(transactionId: transaction.id, phase: .response)?.payloadData == Data(#"{"ok":true}"#.utf8))
  }

  @Test
  func `stopping right after a request still records it`() async throws {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    let store = CaptureStore(database: database)
    let recorder = CaptureRecorder(captureStore: store)
    let feed = RecordingFeed()
    let trafficStore = TrafficStore()
    trafficStore.recordingObserver = feed

    recorder.start(metadata: CaptureMetadata(name: "Quick"), spaceId: Space.defaultID, events: feed.subscribe())
    let transaction = try makeTransaction()
    feed.trafficStore(trafficStore, didRecordRequest: transaction)
    let runId = try #require(await recorder.stop())

    #expect(try store.loadTransactions(runId: runId).map(\.id) == [transaction.id])
    #expect(try store.loadBody(transactionId: transaction.id, phase: .request)?.payloadData == Data("hello".utf8))
  }

  @Test
  func `traffic before start is not recorded`() async throws {
    let (recorder, store, trafficStore) = try makeContext()

    let early = try makeTransaction()
    trafficStore.recordingObserver?.trafficStore(trafficStore, didRecordRequest: early)
    #expect(recorder.recordedRequestCount == 0)

    recorder.start(metadata: CaptureMetadata(name: "Later"), spaceId: Space.defaultID)
    let during = try makeTransaction(urlString: "https://api.example.com/v2/items")
    trafficStore.recordingObserver?.trafficStore(trafficStore, didRecordRequest: during)
    let runId = try #require(await recorder.stop())

    let transactions = try store.loadTransactions(runId: runId)
    #expect(transactions.count == 1)
    #expect(transactions[0].id == during.id)
  }

  @Test
  func `websocket messages are recorded in order`() async throws {
    let (recorder, store, trafficStore) = try makeContext()
    recorder.start(metadata: CaptureMetadata(name: "WS"), spaceId: Space.defaultID)

    let transaction = try makeTransaction(urlString: "wss://socket.example.com/live")
    trafficStore.recordingObserver?.trafficStore(trafficStore, didRecordRequest: transaction)
    transaction.isWebSocket = true
    trafficStore.recordingObserver?.trafficStore(trafficStore, didUpgradeWebSocket: transaction)

    let first = WebSocketMessage(direction: .sent, opcode: .text, payload: Data("one".utf8))
    let second = WebSocketMessage(direction: .received, opcode: .text, payload: Data("two".utf8))
    trafficStore.recordingObserver?.trafficStore(trafficStore, didAppendWebSocketMessage: first, sortOrder: 0, to: transaction)
    trafficStore.recordingObserver?.trafficStore(trafficStore, didAppendWebSocketMessage: second, sortOrder: 1, to: transaction)

    _ = try #require(await recorder.stop())
    let messages = try store.loadWebSocketMessages(transactionId: transaction.id)
    #expect(messages.map(\.id) == [first.id, second.id])
    #expect(messages.map(\.sortOrder) == [0, 1])
  }

  @Test
  func `crash recovery finalizes a dangling recorded run`() throws {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    let store = CaptureStore(database: database)

    let danglingId = UUID()
    try store.saveRun(CaptureRunRecord(id: danglingId, name: "Interrupted", completedAt: nil, sessionType: .recorded))
    let snapshotId = UUID()
    try store.saveRun(CaptureRunRecord(id: snapshotId, name: "Snapshot", completedAt: Date(), sessionType: .snapshot))

    let recorder = CaptureRecorder(captureStore: store)
    recorder.recoverDanglingRuns()

    let runs = try store.loadRuns(forSpace: Space.defaultID)
    let recovered = try #require(runs.first { $0.id == danglingId })
    #expect(recovered.completedAt != nil)
    let snapshot = try #require(runs.first { $0.id == snapshotId })
    #expect(snapshot.completedAt != nil)
  }

  @Test
  func `a response for a transaction from a previous recording is not re-homed`() async throws {
    let (recorder, store, trafficStore) = try makeContext()

    recorder.start(metadata: CaptureMetadata(name: "Run A"), spaceId: Space.defaultID)
    let transaction = try makeTransaction()
    trafficStore.recordingObserver?.trafficStore(trafficStore, didRecordRequest: transaction)
    let runA = try #require(await recorder.stop())

    recorder.start(metadata: CaptureMetadata(name: "Run B"), spaceId: Space.defaultID)
    transaction.statusCode = 200
    transaction.responseBody = Data("late".utf8)
    trafficStore.recordingObserver?.trafficStore(trafficStore, didUpdateResponse: transaction)
    let runB = try #require(await recorder.stop())

    #expect(try store.loadTransactions(runId: runA).map(\.id) == [transaction.id])
    #expect(try store.loadTransactions(runId: runB).isEmpty)
  }

  @Test
  func `a request answered after an Undo stays at its place in the recording`() async throws {
    let (recorder, store, trafficStore) = try makeContext()
    recorder.start(metadata: CaptureMetadata(name: "After a Clear"), spaceId: Space.defaultID)
    let first = try makeTransaction()
    let second = try makeTransaction()
    second.sequenceNumber = 2
    trafficStore.recordingObserver?.trafficStore(trafficStore, didRecordRequest: first)
    trafficStore.recordingObserver?.trafficStore(trafficStore, didRecordRequest: second)

    first.sequenceNumber = 4
    second.sequenceNumber = 5
    first.statusCode = 200
    first.connectionState = .completed
    trafficStore.recordingObserver?.trafficStore(trafficStore, didUpdateResponse: first)

    let runId = try #require(await recorder.stop())
    let saved = try store.loadTransactions(runId: runId)
    #expect(saved.map(\.id) == [first.id, second.id])
    #expect(saved.first?.statusCode == 200)
  }

  @Test
  func `a request first seen on its response is captured whole`() async throws {
    let (recorder, store, trafficStore) = try makeContext()
    recorder.start(metadata: CaptureMetadata(name: "Mid-flight"), spaceId: Space.defaultID)

    let transaction = try makeTransaction(method: "POST")
    transaction.statusCode = 201
    transaction.responseBody = Data(#"{"created":true}"#.utf8)
    trafficStore.recordingObserver?.trafficStore(trafficStore, didUpdateResponse: transaction)

    let runId = try #require(await recorder.stop())
    #expect(try store.loadTransactions(runId: runId).count == 1)
    #expect(try store.loadBody(transactionId: transaction.id, phase: .request)?.payloadData == Data("hello".utf8))
    #expect(try store.loadBody(transactionId: transaction.id, phase: .response) != nil)
  }

  @Test
  func `a websocket message before any http event creates its transaction`() async throws {
    let (recorder, store, trafficStore) = try makeContext()
    recorder.start(metadata: CaptureMetadata(name: "Open socket"), spaceId: Space.defaultID)

    let transaction = try makeTransaction(urlString: "wss://socket.example.com/live")
    let message = WebSocketMessage(direction: .received, opcode: .text, payload: Data("hi".utf8))
    trafficStore.recordingObserver?.trafficStore(trafficStore, didAppendWebSocketMessage: message, sortOrder: 0, to: transaction)

    let runId = try #require(await recorder.stop())
    #expect(try store.loadTransactions(runId: runId).map(\.id) == [transaction.id])
    #expect(try store.loadWebSocketMessages(transactionId: transaction.id).map(\.id) == [message.id])
  }

  @Test
  func `crash recovery recomputes stale counters`() throws {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    let store = CaptureStore(database: database)

    let runId = UUID()
    try store.saveRun(CaptureRunRecord(id: runId, name: "Interrupted", completedAt: nil, sessionType: .recorded))
    let transaction = try makeTransaction()
    try store.saveTransaction(HttpTransactionRecord(from: transaction, captureRunId: runId))
    try store.saveRun(CaptureRunRecord(
      id: runId,
      name: "Interrupted",
      completedAt: nil,
      transactionCount: 0,
      sessionType: .recorded,
    ))

    CaptureRecorder(captureStore: store).recoverDanglingRuns()

    let run = try #require(store.loadRuns(forSpace: Space.defaultID).first { $0.id == runId })
    #expect(run.completedAt != nil)
    #expect(run.transactionCount == 1)
  }

  @Test
  func `starting is a no-op while already recording`() throws {
    let (recorder, _, _) = try makeContext()
    recorder.start(metadata: CaptureMetadata(name: "First"), spaceId: Space.defaultID)
    let firstRunId = recorder.activeRunId
    recorder.start(metadata: CaptureMetadata(name: "Second"), spaceId: Space.defaultID)
    #expect(recorder.activeRunId == firstRunId)
  }
}
