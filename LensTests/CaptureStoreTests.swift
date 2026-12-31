import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct CaptureStoreTests {
  private func makeStore() throws -> CaptureStore {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    return CaptureStore(database: database)
  }

  @Test
  func `run transaction and bodies round trip`() throws {
    let store = try makeStore()
    let runId = UUID()
    let transactionId = UUID()
    let startedAt = Date(timeIntervalSinceReferenceDate: 100)
    let firstByteAt = Date(timeIntervalSinceReferenceDate: 105)
    let completedAt = Date(timeIntervalSinceReferenceDate: 108)
    let requestBody = Data("hello world".utf8)
    let responseBody = Data(#"{"ok":true}"#.utf8)

    try store.saveRun(CaptureRunRecord(id: runId, name: "Morning capture", startedAt: startedAt))

    let transaction = try HttpTransaction(
      id: transactionId,
      sequenceNumber: 1,
      startTime: startedAt,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/v1/users")),
      host: "api.example.com",
      requestHeaders: [("Accept", "application/json"), ("Content-Type", "text/plain")],
      requestBody: requestBody,
      requestSize: 42,
      isHTTPS: true,
      clientAddress: "127.0.0.1",
      clientApp: TrafficClientApp(
        name: "Shop",
        bundleIdentifier: "com.example.shop",
        path: "/Shop.app",
        simulator: TrafficSimulator(udid: "A", name: "iPhone 17 Pro", model: "iPhone-17-Pro", system: "iOS 27.2"),
      ),
    )
    transaction.requestSentTime = startedAt
    try store.saveTransaction(HttpTransactionRecord(from: transaction, captureRunId: runId))
    try store.saveBody(transactionId: transactionId, captureRunId: runId, phase: .request, payloadData: requestBody, limit: 5)

    try store.updateResponse(
      transactionId: transactionId,
      statusCode: 201,
      statusMessage: "Created",
      headers: [("Content-Type", "application/json")],
      responseSize: 27,
      contentType: .json,
      firstByteTime: firstByteAt,
      completionTime: completedAt,
    )
    try store.saveBody(
      transactionId: transactionId,
      captureRunId: runId,
      phase: .response,
      payloadData: responseBody,
      limit: nil,
    )

    let runs = try store.loadRuns()
    #expect(runs.count == 1)
    #expect(runs[0].id == runId)
    #expect(runs[0].transactionCount == 1)
    #expect(runs[0].storedPayloadByteCount == 5 + responseBody.count)

    let transactions = try store.loadTransactions(runId: runId)
    #expect(transactions.count == 1)
    #expect(transactions[0].id == transactionId)
    #expect(transactions[0].statusCode == 201)
    #expect(transactions[0].contentTypeRawValue == "json")
    #expect(transactions[0].connectionStateRawValue == ConnectionState.completed.rawValue)
    #expect(try store.rebuiltTransactions(runId: runId).first?.clientApp == transaction.clientApp)

    let maybeRequestPayload = try store.loadBody(transactionId: transactionId, phase: .request)
    let requestPayload = try #require(maybeRequestPayload)
    #expect(requestPayload.originalByteCount == requestBody.count)
    #expect(requestPayload.storedByteCount == 5)
    #expect(requestPayload.isTruncated)
    #expect(String(data: requestPayload.payloadData, encoding: .utf8) == "hello")

    let maybeResponsePayload = try store.loadBody(transactionId: transactionId, phase: .response)
    let responsePayload = try #require(maybeResponsePayload)
    #expect(responsePayload.originalByteCount == responseBody.count)
    #expect(responsePayload.storedByteCount == responseBody.count)
    #expect(!responsePayload.isTruncated)
    #expect(responsePayload.payloadData == responseBody)
  }

  @Test
  func `web socket upgrade persists before first message`() throws {
    let store = try makeStore()
    let runId = UUID()
    let transactionId = UUID()

    try store.saveRun(CaptureRunRecord(id: runId, name: "Upgrade only"))
    let original = try HttpTransaction(
      id: transactionId,
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "wss://socket.example.com/live")),
      host: "socket.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    try store.saveTransaction(HttpTransactionRecord(from: original, captureRunId: runId))

    try store.markWebSocketUpgrade(transactionId: transactionId)

    let maybeTransaction = try store.loadTransactions(runId: runId).first
    let transaction = try #require(maybeTransaction)
    #expect(transaction.isWebSocket)
    #expect(transaction.connectionStateRawValue == ConnectionState.webSocket.rawValue)
    #expect(transaction.webSocketMessageCount == 0)
  }

  @Test
  func `web socket messages preserve order and payload metadata`() throws {
    let store = try makeStore()
    let runId = UUID()
    let transactionId = UUID()

    try store.saveRun(CaptureRunRecord(id: runId, name: "WebSocket capture"))
    let original = try HttpTransaction(
      id: transactionId,
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "wss://socket.example.com/live")),
      host: "socket.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    try store.saveTransaction(HttpTransactionRecord(from: original, captureRunId: runId))

    let first = WebSocketMessage(direction: .sent, opcode: .text, payload: Data("one".utf8))
    let second = WebSocketMessage(direction: .received, opcode: .binary, payload: Data([1, 2, 3, 4, 5, 6]))
    try store.saveWebSocketMessage(
      transactionId: transactionId,
      captureRunId: runId,
      message: second,
      sortOrder: 1,
      payloadLimit: 4,
    )
    try store.saveWebSocketMessage(
      transactionId: transactionId,
      captureRunId: runId,
      message: first,
      sortOrder: 0,
      payloadLimit: 4,
    )

    let messages = try store.loadWebSocketMessages(transactionId: transactionId)
    #expect(messages.map(\.id) == [first.id, second.id])
    #expect(messages.map(\.sortOrder) == [0, 1])
    #expect(messages[1].originalByteCount == 6)
    #expect(messages[1].storedByteCount == 4)
    #expect(messages[1].isTruncated)

    let maybePayload = try store.loadWebSocketPayload(messageId: second.id)
    let payload = try #require(maybePayload)
    #expect(payload.originalByteCount == 6)
    #expect(payload.storedByteCount == 4)
    #expect(payload.isTruncated)
    #expect(payload.payloadData == Data([1, 2, 3, 4]))

    let maybeTransaction = try store.loadTransactions(runId: runId).first
    let transaction = try #require(maybeTransaction)
    #expect(transaction.isWebSocket)
    #expect(transaction.webSocketMessageCount == 2)

    let maybeRun = try store.loadRuns().first
    let run = try #require(maybeRun)
    #expect(run.webSocketMessageCount == 2)
    #expect(run.storedPayloadByteCount == 3 + 4)
  }

  @Test
  func `delete run removes scoped transactions bodies and web socket payloads`() throws {
    let store = try makeStore()
    let runId = UUID()
    let transactionId = UUID()

    try store.saveRun(CaptureRunRecord(id: runId, name: "Delete me"))
    let transaction = try HttpTransaction(
      id: transactionId,
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    try store.saveTransaction(HttpTransactionRecord(from: transaction, captureRunId: runId))
    try store.saveBody(
      transactionId: transactionId,
      captureRunId: runId,
      phase: .response,
      payloadData: Data("body".utf8),
      limit: nil,
    )
    let message = WebSocketMessage(direction: .received, opcode: .text, payload: Data("message".utf8))
    try store.saveWebSocketMessage(
      transactionId: transactionId,
      captureRunId: runId,
      message: message,
      sortOrder: 0,
      payloadLimit: nil,
    )

    try store.deleteRun(id: runId)

    #expect(try store.loadRuns().isEmpty)
    #expect(try store.loadTransactions(runId: runId).isEmpty)
    #expect(try store.loadBody(transactionId: transactionId, phase: .response) == nil)
    #expect(try store.loadWebSocketMessages(transactionId: transactionId).isEmpty)
    #expect(try store.loadWebSocketPayload(messageId: message.id) == nil)
  }

  @Test
  func `delete space removes scoped capture runs and payloads`() throws {
    let database = try LensDatabase.makeTemporary()
    let captureStore = CaptureStore(database: database)
    let spaceStore = SpaceStore(database: database)
    let deletedSpaceId = UUID()
    let deletedRunId = UUID()
    let deletedTransactionId = UUID()
    let survivingRunId = UUID()

    spaceStore.ensureDefaultSpace()
    spaceStore.saveSpace(Space(id: deletedSpaceId, name: "Deleted"))
    try captureStore.saveRun(CaptureRunRecord(id: deletedRunId, spaceId: deletedSpaceId, name: "Delete with space"))
    try captureStore.saveRun(CaptureRunRecord(id: survivingRunId, spaceId: Space.defaultID, name: "Survive"))

    let transaction = try HttpTransaction(
      id: deletedTransactionId,
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    try captureStore.saveTransaction(HttpTransactionRecord(from: transaction, captureRunId: deletedRunId))
    try captureStore.saveBody(
      transactionId: deletedTransactionId,
      captureRunId: deletedRunId,
      phase: .response,
      payloadData: Data("body".utf8),
      limit: nil,
    )

    spaceStore.deleteSpace(deletedSpaceId)

    let runs = try captureStore.loadRuns()
    #expect(!runs.contains { $0.id == deletedRunId })
    #expect(runs.contains { $0.id == survivingRunId })
    #expect(try captureStore.loadTransactions(runId: deletedRunId).isEmpty)
    #expect(try captureStore.loadBody(transactionId: deletedTransactionId, phase: .response) == nil)
  }
}
