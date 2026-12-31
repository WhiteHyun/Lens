import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct TrafficStoreTests {
  @Test
  func `initial state transactions`() {
    let store = TrafficStore()
    #expect(store.transactions.isEmpty)
  }

  @Test
  func `initial state unique hosts`() {
    let store = TrafficStore()
    #expect(store.uniqueHosts.isEmpty)
  }

  @Test
  func `paused capture rejects unrelated verification before main actor work`() async throws {
    let store = TrafficStore()
    let observer = RejectingVerificationObserver()
    store.verificationObserver = observer
    store.setPaused(true)

    try store.recordNewRequest(
      id: UUID(),
      method: "GET",
      url: #require(URL(string: "https://example.com/unrelated")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    #expect(observer.mainActorChecks == 0)
    #expect(observer.changes == 0)
    #expect(store.transactions.isEmpty)
  }

  @Test
  func `paused capture still records a request Lens sent`() async throws {
    let store = TrafficStore()
    store.setPaused(true)
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com/panel")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
      isSentByLens: true,
    )
    try await Task.sleep(for: .milliseconds(100))

    let transaction = try #require(store.transaction(byId: id))
    #expect(transaction.isSentByLens)
    #expect(store.transactions.map(\.id) == [id])
  }

  @Test
  func `clear all removes all transactions`() async throws {
    let store = TrafficStore()

    try store.recordNewRequest(
      id: UUID(),
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try store.recordNewRequest(
      id: UUID(),
      method: "POST",
      url: #require(URL(string: "https://other.com")),
      host: "other.com",
      headers: [],
      body: nil,
      isHTTPS: false,
      requestSentTime: Date(),
    )

    try await Task.sleep(for: .milliseconds(100))

    #expect(store.transactions.count == 2)

    store.clearAll()
    #expect(store.transactions.isEmpty)
    #expect(store.uniqueHosts.isEmpty)
  }

  @Test
  func `transaction by id returns nil for unknown id`() {
    let store = TrafficStore()
    #expect(store.transaction(byId: UUID()) == nil)
  }

  @Test
  func `transaction by id returns correct transaction`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com/test")),
      host: "example.com",
      headers: [("Accept", "text/html")],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: id)
    #expect(transaction != nil)
    #expect(transaction?.method == "GET")
    #expect(transaction?.host == "example.com")
    #expect(transaction?.url.absoluteString == "https://example.com/test")
  }

  @Test
  func `unique hosts sorted unique`() async throws {
    let store = TrafficStore()

    try store.recordNewRequest(
      id: UUID(),
      method: "GET",
      url: #require(URL(string: "https://beta.com")),
      host: "beta.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try store.recordNewRequest(
      id: UUID(),
      method: "GET",
      url: #require(URL(string: "https://alpha.com")),
      host: "alpha.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try store.recordNewRequest(
      id: UUID(),
      method: "GET",
      url: #require(URL(string: "https://beta.com/other")),
      host: "beta.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )

    try await Task.sleep(for: .milliseconds(100))

    let hosts = store.uniqueHosts
    #expect(hosts == ["alpha.com", "beta.com"])
  }

  @Test
  func `record new request stores client address`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
      clientAddress: "192.168.1.100",
    )

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: id)
    #expect(transaction?.clientAddress == "192.168.1.100")
  }

  @Test
  func `record new request without client address defaults to nil`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: id)
    #expect(transaction?.clientAddress == nil)
  }

  @Test
  func `record web socket upgrade sets is web socket and state`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    store.recordWebSocketUpgrade(transactionId: id)
    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: id)
    #expect(transaction?.isWebSocket == true)
    #expect(transaction?.connectionState == .webSocket)
  }

  @Test
  func `record web socket upgrade ignores unknown transaction`() async throws {
    let store = TrafficStore()
    store.recordWebSocketUpgrade(transactionId: UUID())
    try await Task.sleep(for: .milliseconds(100))
    #expect(store.transactions.isEmpty)
  }

  @Test
  func `record web socket message appends to transaction`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let msg = WebSocketMessage(direction: .sent, opcode: .text, payload: Data("hello".utf8))
    store.recordWebSocketMessage(transactionId: id, message: msg)
    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: id)
    #expect(transaction?.webSocketMessages.count == 1)
    #expect(transaction?.webSocketMessages.first?.direction == .sent)
    #expect(transaction?.webSocketMessages.first?.opcode == .text)
  }

  @Test
  func `record web socket message preserves order`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let msg1 = WebSocketMessage(direction: .sent, opcode: .text, payload: Data("first".utf8))
    let msg2 = WebSocketMessage(direction: .received, opcode: .text, payload: Data("second".utf8))
    let msg3 = WebSocketMessage(direction: .sent, opcode: .binary, payload: Data([0x01]))

    store.recordWebSocketMessage(transactionId: id, message: msg1)
    store.recordWebSocketMessage(transactionId: id, message: msg2)
    store.recordWebSocketMessage(transactionId: id, message: msg3)
    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: id)
    #expect(transaction?.webSocketMessages.count == 3)
    #expect(transaction?.webSocketMessages[0].direction == .sent)
    #expect(transaction?.webSocketMessages[1].direction == .received)
    #expect(transaction?.webSocketMessages[2].opcode == .binary)
  }

  @Test
  func `record web socket message ignores unknown transaction`() async throws {
    let store = TrafficStore()
    let msg = WebSocketMessage(direction: .sent, opcode: .text, payload: Data("test".utf8))
    store.recordWebSocketMessage(transactionId: UUID(), message: msg)
    try await Task.sleep(for: .milliseconds(100))
    #expect(store.transactions.isEmpty)
  }

  @Test
  func `web socket upgrade then message`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    store.recordWebSocketUpgrade(transactionId: id)
    try await Task.sleep(for: .milliseconds(100))

    let msg = WebSocketMessage(direction: .received, opcode: .text, payload: Data("hello".utf8))
    store.recordWebSocketMessage(transactionId: id, message: msg)
    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: id)
    #expect(transaction?.isWebSocket == true)
    #expect(transaction?.connectionState == .webSocket)
    #expect(transaction?.webSocketMessages.count == 1)
  }

  @Test
  func `record new request increments host counts`() async throws {
    let store = TrafficStore()

    try store.recordNewRequest(
      id: UUID(),
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    #expect(store.transactionCount(forHost: "example.com") == 1)
  }

  @Test
  func `duplicate host increments count only`() async throws {
    let store = TrafficStore()

    for _ in 0 ..< 3 {
      try store.recordNewRequest(
        id: UUID(),
        method: "GET",
        url: #require(URL(string: "https://example.com/path")),
        host: "example.com",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
      )
    }
    try await Task.sleep(for: .milliseconds(100))

    #expect(store.uniqueHosts == ["example.com"])
    #expect(store.transactionCount(forHost: "example.com") == 3)
  }

  @Test
  func `delete transactions rebuilds host counts`() async throws {
    let store = TrafficStore()
    let id1 = UUID()
    let id2 = UUID()

    try store.recordNewRequest(
      id: id1,
      method: "GET",
      url: #require(URL(string: "https://alpha.com")),
      host: "alpha.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try store.recordNewRequest(
      id: id2,
      method: "GET",
      url: #require(URL(string: "https://beta.com")),
      host: "beta.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    store.deleteTransactions(ids: [id1])
    #expect(store.uniqueHosts == ["beta.com"])
    #expect(store.transactionCount(forHost: "alpha.com") == 0)
    #expect(store.transactionCount(forHost: "beta.com") == 1)
  }

  @Test
  func `clear all resets host counts`() async throws {
    let store = TrafficStore()

    try store.recordNewRequest(
      id: UUID(),
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    store.clearAll()
    #expect(store.uniqueHosts.isEmpty)
    #expect(store.transactionCount(forHost: "example.com") == 0)
  }

  @Test
  func `record new request increments update version`() async throws {
    let store = TrafficStore()
    let initial = store.updateVersion

    try store.recordNewRequest(
      id: UUID(),
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    #expect(store.updateVersion > initial)
  }

  @Test
  func `record response increments update version`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let versionAfterRequest = store.updateVersion
    store.recordResponse(transactionId: id, statusCode: 200, statusMessage: "OK", headers: [], body: nil)
    try await Task.sleep(for: .milliseconds(100))

    #expect(store.updateVersion > versionAfterRequest)
  }

  @Test
  func `record failure increments update version`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let versionBefore = store.updateVersion
    store.recordFailure(transactionId: id)
    try await Task.sleep(for: .milliseconds(100))

    #expect(store.updateVersion > versionBefore)
  }

  @Test
  func `record web socket upgrade increments update version`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let versionBefore = store.updateVersion
    store.recordWebSocketUpgrade(transactionId: id)
    try await Task.sleep(for: .milliseconds(100))

    #expect(store.updateVersion > versionBefore)
  }

  @Test
  func `record web socket message increments update version`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let versionBefore = store.updateVersion
    let msg = WebSocketMessage(direction: .sent, opcode: .text, payload: Data("hi".utf8))
    store.recordWebSocketMessage(transactionId: id, message: msg)
    try await Task.sleep(for: .milliseconds(100))

    #expect(store.updateVersion > versionBefore)
  }

  @Test
  func `unique hosts removes host when count reaches zero`() async throws {
    let store = TrafficStore()
    let id1 = UUID()
    let id2 = UUID()

    try store.recordNewRequest(
      id: id1,
      method: "GET",
      url: #require(URL(string: "https://only.com")),
      host: "only.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try store.recordNewRequest(
      id: id2,
      method: "GET",
      url: #require(URL(string: "https://keep.com")),
      host: "keep.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    #expect(store.uniqueHosts == ["keep.com", "only.com"])

    store.deleteTransactions(ids: [id1])
    #expect(store.uniqueHosts == ["keep.com"])
  }

  @Test
  func `has response body and web socket message count flags`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    var transaction = store.transaction(byId: id)
    #expect(transaction?.hasResponseBody == false)
    #expect(transaction?.webSocketMessageCount == 0)

    store.recordResponse(
      transactionId: id,
      statusCode: 200,
      statusMessage: "OK",
      headers: [],
      body: Data("hello".utf8),
    )
    try await Task.sleep(for: .milliseconds(100))

    transaction = store.transaction(byId: id)
    #expect(transaction?.hasResponseBody == true)

    store.recordWebSocketUpgrade(transactionId: id)
    let msg = WebSocketMessage(direction: .sent, opcode: .text, payload: Data("ws".utf8))
    store.recordWebSocketMessage(transactionId: id, message: msg)
    store.recordWebSocketMessage(transactionId: id, message: msg)
    try await Task.sleep(for: .milliseconds(100))

    transaction = store.transaction(byId: id)
    #expect(transaction?.webSocketMessageCount == 2)
  }

  @MainActor
  private final class RuleHitSpy: TrafficRecordingObserver {
    var applied: [(rule: AppliedRule, id: UUID)] = []
    func trafficStore(_: TrafficStore, didRecordRequest _: HttpTransaction) {
    }

    func trafficStore(_: TrafficStore, didUpdateResponse _: HttpTransaction) {
    }

    func trafficStore(_: TrafficStore, didFail _: HttpTransaction) {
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

    func trafficStore(_: TrafficStore, didApplyRule rule: AppliedRule, toTransactionID id: UUID) {
      applied.append((rule, id))
    }

    func trafficStore(_: TrafficStore, didRecordModifiedResponse transaction: HttpTransaction) {
      modifiedIDs.append(transaction.id)
    }

    var modifiedIDs: [UUID] = []
  }

  @Test
  func `record modified response stores the pair and notifies observer`() async throws {
    let store = TrafficStore()
    let spy = RuleHitSpy()
    store.recordingObserver = spy
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let versionBefore = store.updateVersion
    store.recordModifiedResponse(
      transactionID: id,
      modified: ModifiedResponse(
        statusCode: 503,
        statusMessage: "Service Unavailable",
        headers: [("X-Rewritten", "1")],
        body: Data("modified".utf8),
      ),
    )
    try await Task.sleep(for: .milliseconds(100))

    let pair = try #require(store.transaction(byId: id)?.modifiedResponse)
    #expect(pair.statusCode == 503)
    #expect(pair.statusMessage == "Service Unavailable")
    #expect(pair.headers.count == 1)
    #expect(pair.body == Data("modified".utf8))
    #expect(store.updateVersion > versionBefore)
    #expect(spy.modifiedIDs == [id])
  }

  @Test
  func `record applied rule marks dedups bumps version and notifies observer`() async throws {
    let store = TrafficStore()
    let spy = RuleHitSpy()
    store.recordingObserver = spy
    let id = UUID()

    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let versionBefore = store.updateVersion
    let rule = AppliedRule(ruleID: UUID(), ruleName: "Rewrite auth", kind: .rewrite, phase: .request)

    store.recordAppliedRule(transactionID: id, rule: rule)
    try await Task.sleep(for: .milliseconds(100))

    #expect(store.transaction(byId: id)?.appliedRules == [rule])
    #expect(store.updateVersion > versionBefore)
    #expect(spy.applied.count == 1)
    #expect(spy.applied.first?.rule == rule)
    #expect(spy.applied.first?.id == id)

    let duplicate = AppliedRule(ruleID: rule.ruleID, ruleName: rule.ruleName, kind: .rewrite, phase: .request)
    store.recordAppliedRule(transactionID: id, rule: duplicate)
    try await Task.sleep(for: .milliseconds(100))
    #expect(store.transaction(byId: id)?.appliedRules == [rule])

    let responsePhase = AppliedRule(ruleID: rule.ruleID, ruleName: rule.ruleName, kind: .rewrite, phase: .response)
    store.recordAppliedRule(transactionID: id, rule: responsePhase)
    try await Task.sleep(for: .milliseconds(100))
    #expect(store.transaction(byId: id)?.appliedRules == [rule, responsePhase])
  }

  @Test
  func `record applied rule ignores unknown transaction`() async throws {
    let store = TrafficStore()
    store.recordAppliedRule(
      transactionID: UUID(),
      rule: AppliedRule(ruleID: UUID(), ruleName: "x", kind: .mapLocal, phase: .response),
    )
    try await Task.sleep(for: .milliseconds(100))
    #expect(store.transactions.isEmpty)
  }
}

@MainActor
private final class RejectingVerificationObserver: TrafficVerificationObserver {
  private(set) var mainActorChecks = 0
  private(set) var changes = 0

  nonisolated func trafficStoreShouldObserve(_: TrafficVerificationRequest) -> Bool {
    false
  }

  func trafficStore(_: TrafficStore, shouldObserve _: HttpTransaction) -> Bool {
    mainActorChecks += 1
    return false
  }

  func trafficStore(_: TrafficStore, didChange _: HttpTransaction) {
    changes += 1
  }
}
