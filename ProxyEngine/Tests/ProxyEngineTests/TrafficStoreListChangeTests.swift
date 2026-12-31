import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct TrafficStoreListChangeTests {
  @Test
  func `new request publishes an incremental list change`() async throws {
    let store = TrafficStore()
    let id = UUID()
    let versionBeforeRequest = store.listVersion

    try recordRequest(in: store, id: id)
    try await waitUntil("new request list change") {
      store.listVersion > versionBeforeRequest
    }

    let changes = store.trafficListChanges(since: versionBeforeRequest)
    #expect(changes.version == store.listVersion)
    #expect(changes.changedTransactionIDs == [id])
    #expect(changes.requiresFullReload == false)
  }

  @Test
  func `response failure and web socket upgrade publish projection changes`() async throws {
    let store = TrafficStore()
    let responseID = UUID()
    let failureID = UUID()
    let webSocketID = UUID()

    try recordRequest(in: store, id: responseID, path: "/response")
    try recordRequest(in: store, id: failureID, path: "/failure")
    try recordRequest(in: store, id: webSocketID, path: "/websocket")
    try await waitUntil("request setup") {
      store.transactions.count == 3
    }

    var versionBeforeChange = store.listVersion
    store.recordResponse(
      transactionId: responseID,
      statusCode: 200,
      statusMessage: "OK",
      headers: [("Content-Type", "application/json")],
      body: Data("{}".utf8),
    )
    try await waitUntil("response list change") {
      store.listVersion > versionBeforeChange
    }
    assertIncrementalChange(in: store, since: versionBeforeChange, expectedID: responseID)

    versionBeforeChange = store.listVersion
    store.recordFailure(transactionId: failureID)
    try await waitUntil("failure list change") {
      store.listVersion > versionBeforeChange
    }
    assertIncrementalChange(in: store, since: versionBeforeChange, expectedID: failureID)

    versionBeforeChange = store.listVersion
    store.recordWebSocketUpgrade(transactionId: webSocketID)
    try await waitUntil("web socket upgrade list change") {
      store.listVersion > versionBeforeChange
    }
    assertIncrementalChange(in: store, since: versionBeforeChange, expectedID: webSocketID)
  }

  @Test
  func `row only updates do not publish traffic list changes`() async throws {
    let store = TrafficStore()
    let id = UUID()

    try recordRequest(in: store, id: id)
    try await waitUntil("request setup") {
      store.transaction(byId: id) != nil
    }
    let listVersionAfterRequest = store.listVersion

    var updateVersionBeforeChange = store.updateVersion
    store.recordWebSocketMessage(
      transactionId: id,
      message: WebSocketMessage(
        direction: .sent,
        opcode: .text,
        payload: Data("hello".utf8),
      ),
    )
    try await waitUntil("web socket message row update") {
      store.updateVersion > updateVersionBeforeChange
    }
    #expect(store.listVersion == listVersionAfterRequest)

    updateVersionBeforeChange = store.updateVersion
    store.recordAppliedRule(
      transactionID: id,
      rule: AppliedRule(
        ruleID: UUID(),
        ruleName: "Rewrite auth",
        kind: .rewrite,
        phase: .request,
      ),
    )
    try await waitUntil("applied rule row update") {
      store.updateVersion > updateVersionBeforeChange
    }
    #expect(store.listVersion == listVersionAfterRequest)

    updateVersionBeforeChange = store.updateVersion
    store.recordModifiedResponse(
      transactionID: id,
      modified: ModifiedResponse(
        statusCode: 503,
        statusMessage: "Service Unavailable",
        headers: [("X-Rewritten", "1")],
        body: Data("modified".utf8),
      ),
    )
    try await waitUntil("modified response row update") {
      store.updateVersion > updateVersionBeforeChange
    }
    #expect(store.listVersion == listVersionAfterRequest)

    let changes = store.trafficListChanges(since: listVersionAfterRequest)
    #expect(changes.version == listVersionAfterRequest)
    #expect(changes.changedTransactionIDs.isEmpty)
    #expect(changes.requiresFullReload == false)
  }

  @Test(arguments: [AppliedRule.Phase.request, .response])
  func `recording a breakpoint hit updates filtering and publishes a list change`(
    phase: AppliedRule.Phase
  ) async throws {
    let store = TrafficStore()
    let id = UUID()
    let filter = TrafficFilter(showOnlyBreakpointed: true)
    try recordRequest(in: store, id: id)
    try await waitUntil("request setup") { store.transaction(byId: id) != nil }
    let transaction = try #require(store.transaction(byId: id))
    #expect(!filter.matches(transaction))
    let previousListVersion = store.listVersion
    let previousUpdateVersion = store.updateVersion

    store.recordAppliedRule(
      transactionID: id,
      rule: AppliedRule(ruleID: UUID(), ruleName: "Inspect request", kind: .breakpoint, phase: phase),
    )
    try await waitUntil("breakpoint hit list change") { store.listVersion > previousListVersion }

    #expect(!transaction.isBreakpointed)
    #expect(filter.matches(transaction))
    #expect(store.listVersion == previousListVersion + 1)
    #expect(store.updateVersion == previousUpdateVersion + 1)
    assertIncrementalChange(in: store, since: previousListVersion, expectedID: id)
  }

  @Test
  func `delete publishes removed ids and clear requires a full reload`() async throws {
    let store = TrafficStore()
    let removedID = UUID()
    let retainedID = UUID()

    try recordRequest(in: store, id: removedID, path: "/remove")
    try recordRequest(in: store, id: retainedID, path: "/retain")
    try await waitUntil("request setup") {
      store.transactions.count == 2
    }

    let versionBeforeDelete = store.listVersion
    store.deleteTransactions(ids: [removedID])

    let deletion = store.trafficListChanges(since: versionBeforeDelete)
    #expect(deletion.version == store.listVersion)
    #expect(deletion.changedTransactionIDs == [removedID])
    #expect(deletion.requiresFullReload == false)
    #expect(store.transaction(byId: retainedID) != nil)

    let versionBeforeClear = store.listVersion
    store.clearAll()

    let clearing = store.trafficListChanges(since: versionBeforeClear)
    #expect(clearing.version == store.listVersion)
    #expect(clearing.requiresFullReload)
    #expect(store.transactions.isEmpty)
  }

  @Test
  func `changes since a version coalesce repeated ids`() async throws {
    let store = TrafficStore()
    let firstID = UUID()
    let secondID = UUID()
    let initialVersion = store.listVersion

    try recordRequest(in: store, id: firstID, path: "/first")
    try recordRequest(in: store, id: secondID, path: "/second")
    try await waitUntil("request setup") {
      store.transactions.count == 2
    }
    let versionAfterRequests = store.listVersion

    store.recordResponse(
      transactionId: firstID,
      statusCode: 204,
      statusMessage: "No Content",
      headers: [],
      body: nil,
    )
    store.recordFailure(transactionId: secondID)
    try await waitUntil("coalesced projection changes") {
      store.listVersion >= versionAfterRequests + 2
    }

    let allChanges = store.trafficListChanges(since: initialVersion)
    #expect(allChanges.version == store.listVersion)
    #expect(allChanges.changedTransactionIDs == [firstID, secondID])
    #expect(allChanges.requiresFullReload == false)

    let postRequestChanges = store.trafficListChanges(since: versionAfterRequests)
    #expect(postRequestChanges.version == store.listVersion)
    #expect(postRequestChanges.changedTransactionIDs == [firstID, secondID])
    #expect(postRequestChanges.requiresFullReload == false)
  }

  @Test
  func `the core's usage counter hears each capture and each rule once`() async throws {
    let store = TrafficStore()
    var heard = [TrafficUsage]()
    store.usageObserver = { heard.append($0) }
    let id = UUID()
    let rule = AppliedRule(ruleID: UUID(), ruleName: "Mock", kind: .mapLocal, phase: .response)

    try recordRequest(in: store, id: id)
    try store.recordNewRequest(
      id: UUID(),
      method: "CONNECT",
      url: #require(URL(string: "https://passthrough.example.com:443")),
      host: "passthrough.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    store.recordAppliedRule(transactionID: id, rule: rule)
    store.recordAppliedRule(transactionID: id, rule: rule)
    try await waitUntil("rule recorded") { heard.count >= 2 }
    try await Task.sleep(for: .milliseconds(50))

    #expect(heard == [.captured(from: .unknown, foundSender: false), .ruleApplied(rule)])
  }

  private func recordRequest(
    in store: TrafficStore,
    id: UUID,
    path: String = "/",
  ) throws {
    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://example.com\(path)")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
  }

  private func assertIncrementalChange(
    in store: TrafficStore,
    since version: Int,
    expectedID: UUID,
  ) {
    let changes = store.trafficListChanges(since: version)
    #expect(changes.version == store.listVersion)
    #expect(changes.changedTransactionIDs == [expectedID])
    #expect(changes.requiresFullReload == false)
  }

  private func waitUntil(
    _ description: String,
    condition: () -> Bool,
  ) async throws {
    for _ in 0 ..< 100 {
      if condition() {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Timed out waiting for \(description)")
  }
}
