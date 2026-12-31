import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct CaptureRunLibraryTests {
  private func makeLibrary() throws -> CaptureRunLibrary {
    let database = try LensDatabase.makeTemporary()
    SpaceStore(database: database).ensureDefaultSpace()
    return CaptureRunLibrary(captureStore: CaptureStore(database: database))
  }

  private func makeTransaction(
    sequenceNumber: Int = 1,
    method: String = "POST",
    urlString: String = "https://api.example.com/v1/users?page=2",
    requestBody: Data? = Data("hello".utf8),
  ) throws -> HttpTransaction {
    let transaction = try HttpTransaction(
      sequenceNumber: sequenceNumber,
      startTime: Date(timeIntervalSinceReferenceDate: 100),
      method: method,
      url: #require(URL(string: urlString)),
      host: "api.example.com",
      requestHeaders: [("Accept", "application/json")],
      requestBody: requestBody,
      requestSize: 42,
      isHTTPS: true,
      clientAddress: "127.0.0.1",
    )
    transaction.requestSentTime = Date(timeIntervalSinceReferenceDate: 101)
    transaction.statusCode = 201
    transaction.statusMessage = "Created"
    transaction.responseHeaders = [("Content-Type", "application/json; charset=utf-8")]
    transaction.responseBody = Data(#"{"ok":true}"#.utf8)
    transaction.hasResponseBody = true
    transaction.responseSize = 27
    transaction.firstByteTime = Date(timeIntervalSinceReferenceDate: 105)
    transaction.completionTime = Date(timeIntervalSinceReferenceDate: 108)
    transaction.connectionState = .completed
    transaction.contentType = .json
    return transaction
  }

  @Test
  func `segment save keeps the selected requests and their bodies in order`() async throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let app = AppState(
      configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"),
      persistence: persistence,
      systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
    )
    let store = app.coordinator.trafficStore
    func append(_ path: String) async throws -> UUID {
      let id = UUID()
      try store.recordNewRequest(
        id: id,
        method: "GET",
        url: #require(URL(string: "https://api.example.test/" + path)),
        host: "api.example.test",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: .now,
      )
      store.recordResponse(transactionId: id, statusCode: 200, statusMessage: "OK", headers: [], body: Data(path.utf8))
      for _ in 0 ..< 100 where store.transaction(byId: id)?.statusCode == nil {
        await Task.yield()
      }
      return id
    }
    _ = try await append("before")
    let a = try await append("a")
    let b = try await append("b")
    app.beginSegmentSave([b, a], name: "Checkout")
    #expect(app.isSavingCapture)
    _ = try await append("after")
    await app.commitCaptureSave(CaptureMetadata(name: "Checkout"))
    #expect(app.captureSegment == nil)
    let library = app.captureRunLibrary
    let saved = try #require(library.runs(forSpace: app.activeSpaceId).first)
    library.openRun(saved)
    #expect(library.snapshotTransactions.map(\.url.path) == ["/a", "/b"])
    for row in library.snapshotTransactions {
      library.hydrate(transactionId: row.id)
      #expect(row.responseBody == Data(row.url.lastPathComponent.utf8))
    }
    app.beginSegmentSave([a, UUID()], name: "Stale")
    await app.commitCaptureSave(CaptureMetadata(name: "Stale"))
    #expect(library.runs(forSpace: app.activeSpaceId).count == 1)
  }

  @Test
  func `save capture lists the run only in its own space`() throws {
    let library = try makeLibrary()

    let saved = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "   "),
      transactions: [makeTransaction()],
      spaceId: Space.defaultID,
    ))

    #expect(saved.name.hasPrefix("Capture "))
    #expect(saved.transactionCount == 1)
    #expect(library.runs(forSpace: Space.defaultID).map(\.id) == [saved.id])

    #expect(library.runs(forSpace: UUID()).isEmpty)
  }

  @Test
  func `reopening a run reconstructs headers bodies and timing`() throws {
    let library = try makeLibrary()
    let original = try makeTransaction()
    let run = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Checkout bug"),
      transactions: [original],
      spaceId: Space.defaultID,
    ))

    library.openRun(run)

    #expect(library.isViewingSnapshot)
    #expect(library.openedRun?.id == run.id)
    let snapshot = try #require(library.snapshotTransactions.first)
    library.hydrate(transactionId: snapshot.id)
    #expect(snapshot.id != original.id)
    #expect(library.snapshotTransaction(byId: snapshot.id) === snapshot)
    #expect(snapshot.method == original.method)
    #expect(snapshot.url == original.url)
    #expect(snapshot.host == original.host)
    #expect(snapshot.sequenceNumber == original.sequenceNumber)
    #expect(snapshot.statusCode == 201)
    #expect(snapshot.statusMessage == "Created")
    #expect(snapshot.requestHeaders.map(\.0) == ["Accept"])
    #expect(snapshot.responseHeaders?.first?.1 == "application/json; charset=utf-8")
    #expect(snapshot.requestBody == original.requestBody)
    #expect(snapshot.responseBody == original.responseBody)
    #expect(snapshot.hasResponseBody)
    #expect(snapshot.contentType == .json)
    #expect(snapshot.isHTTPS)
    #expect(snapshot.clientAddress == "127.0.0.1")
    #expect(snapshot.startTime == original.startTime)
    #expect(snapshot.requestSentTime == original.requestSentTime)
    #expect(snapshot.firstByteTime == original.firstByteTime)
    #expect(snapshot.completionTime == original.completionTime)
    #expect(snapshot.connectionState == .completed)
  }

  @Test
  func `a saved run tells a request that failed from one that hadn't ended`() throws {
    let library = try makeLibrary()
    let failed = try makeTransaction(sequenceNumber: 1)
    failed.connectionState = .failed
    let waiting = try makeTransaction(sequenceNumber: 2)
    waiting.connectionState = .requestSent
    waiting.completionTime = nil
    let run = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Offline"),
      transactions: [failed, waiting],
      spaceId: Space.defaultID,
    ))

    library.openRun(run)

    let rows = library.snapshotTransactions
    #expect(rows.map(\.connectionState) == [.failed, .requestSent])
    #expect(rows.map(\.completionTime) == [failed.completionTime, nil])
    #expect(rows.map(\.failureReason) == [.unknown, .unknown])
  }

  @Test
  func `websocket messages survive the snapshot round trip`() throws {
    let library = try makeLibrary()
    let transaction = try makeTransaction(method: "GET", urlString: "wss://socket.example.com/live", requestBody: nil)
    transaction.isWebSocket = true
    transaction.connectionState = .webSocket
    transaction.webSocketMessages = [
      WebSocketMessage(direction: .sent, opcode: .text, payload: Data("one".utf8)),
      WebSocketMessage(direction: .received, opcode: .binary, payload: Data([1, 2, 3])),
    ]
    transaction.webSocketMessageCount = 2

    let run = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "WS"),
      transactions: [transaction],
      spaceId: Space.defaultID,
    ))
    #expect(run.webSocketMessageCount == 2)

    library.openRun(run)

    let snapshot = try #require(library.snapshotTransactions.first)
    library.hydrate(transactionId: snapshot.id)
    #expect(snapshot.isWebSocket)
    #expect(snapshot.webSocketMessageCount == 2)
    #expect(snapshot.webSocketMessages.count == 2)
    #expect(snapshot.webSocketMessages[0].direction == .sent)
    #expect(snapshot.webSocketMessages[0].payload == Data("one".utf8))
    #expect(snapshot.webSocketMessages[1].opcode == .binary)
    #expect(snapshot.webSocketMessages[1].payload == Data([1, 2, 3]))
  }

  @Test
  func `editing a session's details saves them, keeps a blanked name and clears blanked fields`() throws {
    let library = try makeLibrary()
    let saved = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Checkout", tags: ["ios"], environment: "staging", notes: "First try"),
      transactions: [makeTransaction()],
      spaceId: Space.defaultID,
    ))

    library.updateDetails(
      of: saved,
      to: CaptureMetadata(name: "  ", tags: ["ios", " login ", "IOS"], environment: " ", deviceLabel: " QA iPhone ", notes: ""),
    )

    let edited = try #require(library.runs(forSpace: Space.defaultID).first)
    #expect(edited.name == "Checkout")
    #expect(edited.tags == ["ios", "login"])
    #expect(edited.environment == nil)
    #expect(edited.deviceLabel == "QA iPhone")
    #expect(edited.notes == nil)
    #expect(edited.transactionCount == saved.transactionCount)
    #expect(edited.clientSummary == saved.clientSummary)
    #expect(library.lastError == nil)
  }

  @Test
  func `the bodies of several rows load together, without opening them`() throws {
    let library = try makeLibrary()
    let bodies = [Data("one".utf8), nil, Data("three".utf8)]
    let saved = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Checkout"),
      transactions: bodies.enumerated().map { try makeTransaction(sequenceNumber: $0.offset + 1, requestBody: $0.element) },
      spaceId: Space.defaultID,
    ))
    library.openRun(saved)
    let rows = library.snapshotTransactions
    #expect(rows.map(\.requestBody) == [nil, nil, nil])

    let loaded = library.hydrate(rows)

    #expect(loaded.map(\.id) == rows.map(\.id))
    #expect(rows.map(\.requestBody) == bodies)
    #expect(library.hydrate([rows[2], rows[0]]).map(\.id) == [rows[2].id, rows[0].id])
    library.closeRun()
    #expect(library.hydrate(rows).isEmpty)
  }

  @Test
  func `saving the same live capture twice keeps the runs independent`() throws {
    let library = try makeLibrary()
    let transaction = try makeTransaction()

    let first = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "First"),
      transactions: [transaction],
      spaceId: Space.defaultID,
    ))
    let second = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Second"),
      transactions: [transaction],
      spaceId: Space.defaultID,
    ))

    #expect(library.runs(forSpace: Space.defaultID).count == 2)

    library.openRun(first)
    #expect(library.snapshotTransactions.count == 1)
    library.openRun(second)
    #expect(library.snapshotTransactions.count == 1)
  }

  @Test
  func `back to live clears the snapshot state`() throws {
    let library = try makeLibrary()
    let run = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Open me"),
      transactions: [makeTransaction()],
      spaceId: Space.defaultID,
    ))

    library.openRun(run)
    #expect(library.isViewingSnapshot)

    library.closeRun()

    #expect(!library.isViewingSnapshot)
    #expect(library.openedRun == nil)
    #expect(library.snapshotTransactions.isEmpty)
  }

  @Test
  func `metadata round trips through save and reload`() throws {
    let library = try makeLibrary()
    let metadata = CaptureMetadata(
      name: "  Checkout bug  ",
      tags: [" auth ", "QA", "auth", ""],
      environment: " Staging ",
      deviceLabel: " iPhone 16 ",
      notes: " refresh token 401 ",
    )

    let saved = try #require(library.saveCapture(
      metadata: metadata,
      transactions: [makeTransaction()],
      spaceId: Space.defaultID,
    ))

    #expect(saved.name == "Checkout bug")
    #expect(saved.tags == ["auth", "QA"])
    #expect(saved.environment == "Staging")
    #expect(saved.deviceLabel == "iPhone 16")
    #expect(saved.notes == "refresh token 401")
    #expect(saved.sessionType == .snapshot)
    #expect(saved.clientSummary != nil)

    let reloaded = try #require(library.runs(forSpace: Space.defaultID).first { $0.id == saved.id })
    #expect(reloaded.tags == ["auth", "QA"])
    #expect(reloaded.environment == "Staging")
    #expect(reloaded.deviceLabel == "iPhone 16")
    #expect(reloaded.notes == "refresh token 401")
    #expect(reloaded.sessionType == .snapshot)
  }

  @Test
  func `run rule snapshot round trips through save and reopen`() throws {
    let library = try makeLibrary()
    let ruleSet = CapturedRuleSet(
      rewriteRules: [RewriteRule(
        name: "Add header",
        matchPattern: "*.example.com/*",
        actions: [RewriteAction(type: .addHeader, phase: .request, headerName: "X-Test", headerValue: "1")],
      )],
      mapLocalRules: [MapLocalRule(
        name: "Stub users",
        matchPattern: "*/users",
        responseSource: .inlineBody,
        responseBody: "{}",
      )],
      breakpointRules: [BreakpointRule(name: "Pause checkout", matchPattern: "*/checkout")],
    )

    let saved = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "With rules"),
      transactions: [makeTransaction()],
      spaceId: Space.defaultID,
      ruleSnapshot: ruleSet,
    ))
    #expect(saved.ruleCount == 3)

    library.openRun(saved)
    #expect(library.openedRunRules == ruleSet)

    library.closeRun()
    let reloaded = try #require(library.runs(forSpace: Space.defaultID).first { $0.id == saved.id })
    #expect(reloaded.ruleCount == 3)
    library.openRun(reloaded)
    #expect(library.openedRunRules == ruleSet)
  }

  @Test
  func `empty rule snapshot stores nothing`() throws {
    let library = try makeLibrary()
    let saved = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "No rules"),
      transactions: [makeTransaction()],
      spaceId: Space.defaultID,
      ruleSnapshot: CapturedRuleSet(),
    ))
    #expect(saved.ruleCount == 0)
    library.openRun(saved)
    #expect(library.openedRunRules == nil)
  }

  @Test
  func `applied rules survive the snapshot round trip without hydrate`() throws {
    let library = try makeLibrary()
    let transaction = try makeTransaction()
    let rewriteHit = AppliedRule(ruleID: UUID(), ruleName: "Add header", kind: .rewrite, phase: .request)
    let mapLocalHit = AppliedRule(ruleID: UUID(), ruleName: "Stub users", kind: .mapLocal, phase: .response)
    transaction.appliedRules = [rewriteHit, mapLocalHit]

    let saved = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Hits"),
      transactions: [transaction],
      spaceId: Space.defaultID,
    ))

    library.openRun(saved)
    let snapshot = try #require(library.snapshotTransactions.first)
    #expect(snapshot.appliedRules == [rewriteHit, mapLocalHit])
  }

  @Test
  func `a request Lens sent keeps its origin in a saved session`() throws {
    let library = try makeLibrary()
    let sentByLens = try makeTransaction(sequenceNumber: 1)
    sentByLens.isSentByLens = true
    let captured = try makeTransaction(sequenceNumber: 2)

    let saved = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Replays"),
      transactions: [sentByLens, captured],
      spaceId: Space.defaultID,
    ))

    library.openRun(saved)
    let snapshots = library.snapshotTransactions.sorted { $0.sequenceNumber < $1.sequenceNumber }
    #expect(snapshots.map(\.isSentByLens) == [true, false])
  }

  @Test
  func `a call that repeated another is still marked in a saved session`() throws {
    let library = try makeLibrary()
    let first = try makeTransaction(sequenceNumber: 1)
    let repeated = try makeTransaction(sequenceNumber: 2)
    repeated.duplicateOf = first.id

    let saved = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Duplicates"),
      transactions: [first, repeated],
      spaceId: Space.defaultID,
    ))

    library.openRun(saved)
    let snapshots = library.snapshotTransactions.sorted { $0.sequenceNumber < $1.sequenceNumber }
    #expect(snapshots.map(\.duplicateOf) == [nil, first.id])
  }

  @Test
  func `the calls of an N+1 are still marked in a saved session`() throws {
    let library = try makeLibrary()
    let calls = try (1 ... 3).map { try makeTransaction(sequenceNumber: $0) }
    for call in calls.prefix(2) {
      call.nPlusOneGroup = calls[0].id
    }

    let saved = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "N+1"),
      transactions: calls,
      spaceId: Space.defaultID,
    ))

    library.openRun(saved)
    let snapshots = library.snapshotTransactions.sorted { $0.sequenceNumber < $1.sequenceNumber }
    #expect(snapshots.map(\.nPlusOneGroup) == [calls[0].id, calls[0].id, nil])
  }

  @Test
  func `modified response pair survives the snapshot round trip and hydrates lazily`() throws {
    let library = try makeLibrary()
    let original = try makeTransaction()
    original.modifiedResponse = ModifiedResponse(
      statusCode: 503,
      statusMessage: "Service Unavailable",
      headers: [("X-Rewritten", "1")],
      body: Data("modified".utf8),
    )

    let run = try #require(library.saveCapture(
      metadata: CaptureMetadata(name: "Pair"),
      transactions: [original],
      spaceId: Space.defaultID,
    ))
    library.openRun(run)

    let snapshot = try #require(library.snapshotTransactions.first)
    let skeleton = try #require(snapshot.modifiedResponse)
    #expect(skeleton.statusCode == 503)
    #expect(skeleton.statusMessage == "Service Unavailable")
    #expect(skeleton.headers.first?.0 == "X-Rewritten")
    #expect(skeleton.body == nil)

    library.hydrate(transactionId: snapshot.id)
    #expect(snapshot.modifiedResponse?.body == Data("modified".utf8))
    #expect(snapshot.responseBody == original.responseBody)

    let plain = try #require(try library.saveCapture(
      metadata: CaptureMetadata(name: "Plain"),
      transactions: [makeTransaction()],
      spaceId: Space.defaultID,
    ))
    library.openRun(plain)
    #expect(library.snapshotTransactions.first?.modifiedResponse == nil)
  }
}
