import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import Testing
import ToastUI
@testable import Lens
@testable import ProxyEngine

@MainActor
struct MCPCaptureControlTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")

  private struct Harness {
    let appState: AppState
    let control: MCPRuleControl
    let activity: MCPActivityLog
  }

  private func makeHarness() throws -> Harness {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(
      configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"),
      persistence: persistence,
      systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
    )
    let defaults = try #require(UserDefaults(suiteName: "lens.mcp.tests.\(UUID().uuidString)"))
    let activity = MCPActivityLog()
    let control = MCPRuleControl(
      appState: appState,
      activity: activity,
      networkApproval: MCPNetworkApproval(defaults: defaults) { _ in nil },
      isControlEnabled: { true },
      isFullToolSetEnabled: { true },
    )
    return Harness(appState: appState, control: control, activity: activity)
  }

  @discardableResult
  private func capture(in appState: AppState, path: String = "/v1/items", body: String = #"{"ok":true}"#) async throws
    -> UUID {
    let store = appState.coordinator.trafficStore
    let id = UUID()
    try store.recordNewRequest(
      id: id,
      method: "POST",
      url: #require(URL(string: "https://api.example.com\(path)")),
      host: "api.example.com",
      headers: [("Content-Type", "application/json")],
      body: Data(#"{"qty":1}"#.utf8),
      isHTTPS: true,
      requestSentTime: .now,
    )
    store.recordResponse(
      transactionId: id,
      statusCode: 200,
      statusMessage: "OK",
      headers: [("Content-Type", "application/json")],
      body: Data(body.utf8),
    )
    for _ in 0 ..< 50 where store.transaction(byId: id)?.statusCode == nil {
      await Task.yield()
    }
    let recorder = appState.captureRecorder
    for _ in 0 ..< 50
      where recorder.isRecording && recorder.recordedTransactions.first(where: { $0.id == id })?.statusCode == nil {
      await Task.yield()
    }
    return id
  }

  @Test
  func `the proxy starts without the system proxy and stops again`() async throws {
    let harness = try makeHarness()
    harness.appState.routesMacTraffic = true

    let endpoint = try await harness.control.startProxy(client: client)
    #expect(harness.appState.isProxyRunning)
    #expect(!harness.appState.systemProxyManager.wantsSystemProxyEnabled)
    #expect(endpoint.hasPrefix("127.0.0.1:"))
    #expect(try await harness.control.startProxy(client: client) == endpoint)

    try await harness.control.stopProxy(client: client)
    #expect(!harness.appState.isProxyRunning)
    #expect(harness.activity.entries.map(\.action) == ["Stop the proxy", "Start the proxy", "Start the proxy"])
  }

  @Test
  func `capture pauses and resumes`() async throws {
    let harness = try makeHarness()

    try await harness.control.setCapturePaused(true, client: client)
    #expect(harness.appState.coordinator.trafficStore.isPaused)
    try await harness.control.setCapturePaused(false, client: client)
    #expect(!harness.appState.coordinator.trafficStore.isPaused)
  }

  @Test
  func `a host an agent adds has no toast`() async throws {
    let harness = try makeHarness()

    let hosts = try await harness.control.inspectHost("api.agent-added.test", client: client)
    #expect(hosts == ["api.agent-added.test"])
    #expect(!ToastCenter.shared.queue.toasts.contains { $0.message == "Inspecting api.agent-added.test" })
  }

  @Test
  func `a recording needs the running proxy`() async throws {
    let harness = try makeHarness()

    await #expect(throws: ControlFailure.self) {
      try await harness.control.startRecording(SessionMetadata(name: "Nothing"), client: client)
    }
    #expect(!harness.appState.captureRecorder.isRecording)
  }

  @Test
  func `a recording is listed while it runs and readable once stopped`() async throws {
    let harness = try makeHarness()
    _ = try await harness.control.startProxy(client: client)
    let section = harness.appState.selectedSidebarSection

    let started = try await harness.control.startRecording(
      SessionMetadata(name: "Checkout", tags: ["cart"], environment: "staging"),
      client: client,
    )
    let id = try await capture(in: harness.appState, body: #"{"total":42}"#)
    let listed = await harness.control.sessions()
    #expect(listed.recording?.id == started.id)
    #expect(listed.recording?.transactionCount == 1)
    #expect(!listed.sessions.contains { $0.id == started.id })
    await #expect(throws: ControlFailure.self) {
      try await harness.control.sessionTransactions(id: started.id)
    }

    let saved = try await harness.control.stopRecording(client: client)
    let traffic = try await harness.control.sessionTransactions(id: saved.id)

    #expect(saved.id == started.id)
    #expect(saved.name == "Checkout")
    #expect(saved.kind == .recording)
    #expect(saved.tags == ["cart"])
    #expect(saved.environment == "staging")
    #expect(saved.completedAt != nil)
    #expect(await harness.control.sessions().recording == nil)
    #expect(traffic.map(\.id) == [id])
    #expect(traffic.first?.responseBody == Data(#"{"total":42}"#.utf8))
    #expect(traffic.first?.requestBody == Data(#"{"qty":1}"#.utf8))
    #expect(harness.appState.selectedSidebarSection == section)
    try await harness.control.stopProxy(client: client)
  }

  @Test
  func `stopping the proxy finishes a recording first`() async throws {
    let harness = try makeHarness()
    _ = try await harness.control.startProxy(client: client)
    _ = try await harness.control.startRecording(SessionMetadata(), client: client)

    try await harness.control.stopProxy(client: client)

    #expect(!harness.appState.captureRecorder.isRecording)
    #expect(await harness.control.sessions().sessions.count == 1)
  }

  @Test
  func `chosen live transactions are saved as a snapshot session`() async throws {
    let harness = try makeHarness()
    try await capture(in: harness.appState, path: "/skip")
    let kept = try await capture(in: harness.appState, path: "/keep")

    let saved = try await harness.control.saveSnapshot(
      SessionMetadata(name: "Only keep", notes: "From an agent"),
      transactionIDs: [kept],
      client: client,
    )
    let traffic = try await harness.control.sessionTransactions(id: saved.id)

    #expect(saved.kind == .snapshot)
    #expect(saved.transactionCount == 1)
    #expect(saved.notes == "From an agent")
    #expect(traffic.map(\.url.path) == ["/keep"])
    #expect(await harness.control.sessions().sessions.map(\.id) == [saved.id])
  }

  @Test
  func `a snapshot that can't be saved is reported to the agent alone`() async throws {
    let harness = try makeHarness()
    let id = try await capture(in: harness.appState)
    harness.appState.persistence?.remote = { _ in .failed(.transfer(.noReply)) }
    defer { harness.appState.persistence?.remote = nil }

    let failure = await #expect(throws: ControlFailure.self) {
      try await harness.control.saveSnapshot(SessionMetadata(name: "Kept"), transactionIDs: [id], client: client)
    }

    let reason = englishDescription(of: StoreUnavailable.noReply)
    #expect(failure?.message == "Lens couldn't save the session: \(reason)")
    #expect(harness.appState.captureRunLibrary.lastError == nil)
  }

  @Test
  func `an unknown session is refused`() async throws {
    let harness = try makeHarness()

    await #expect(throws: ControlFailure.self) {
      try await harness.control.sessionTransactions(id: UUID())
    }
  }
}
