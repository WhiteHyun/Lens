import AppFeature
import AppKit
import CloudKit
import ComposableArchitecture
import Dependencies
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPServer
import LensPersistence
import LensSync
import MapLocalEditorFeature
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import RequestSenderClient
import RequestWindowFeature
import RulesClient
import SpaceAccessClient
import SQLiteData
import SwiftUI
import ThemeUI
import TrafficFeature
import XCTest
@testable import Lens
@testable import ProxyEngine
@testable import ToastUI

final class RequestReplayIntegrationTests: XCTestCase {
  @MainActor
  func testReplayUsesRulesForHTTPAndHTTPS() async throws {
    for tls in [false, true] {
      let fixture = try await ReplayFixture(tls: tls)
      do {
        let coordinator = fixture.coordinator
        coordinator.mapLocalEngine.rules = [MapLocalRule(
          name: "Replay local",
          matchPattern: "*/local",
          responseSource: .inlineBody,
          responseBody: "local-replay",
        )]
        let localError = await fixture.send("/local")
        XCTAssertNil(localError)
        try await fixture.waitUntil { coordinator.trafficStore.transactions.last?.responseBody == Data("local-replay".utf8) }
        coordinator.rewriteEngine.rules = [RewriteRule(name: "Replay rewrite", matchPattern: "*/echo", actions: [
          RewriteAction(type: .replaceBody, phase: .request, bodyContent: "rewritten-replay"),
          RewriteAction(type: .modifyBody, phase: .response, findPattern: "rewritten", replaceString: "verified"),
        ])]
        let rewriteError = await fixture.send("/echo", body: "before")
        XCTAssertNil(rewriteError)
        try await fixture
          .waitUntil { coordinator.trafficStore.transactions.last?.modifiedResponse?.body == Data("verified-replay".utf8) }
        coordinator.breakpointEngine.isArmed = true
        coordinator.breakpointEngine.rules = [BreakpointRule(
          name: "Replay pause",
          matchPattern: "*/pause",
          interceptRequest: true,
          interceptResponse: true,
        )]
        let sending = Task { await fixture.send("/pause", body: "before") }
        try await fixture.waitUntil { coordinator.breakpointEngine.activeInterceptions.first?.phase == .request }
        let request = try XCTUnwrap(coordinator.breakpointEngine.activeInterceptions.first)
        var edited = request
        edited.body = Data("edited-replay".utf8)
        coordinator.breakpointEngine.resume(interceptionId: request.id, modified: edited)
        try await fixture.waitUntil { coordinator.breakpointEngine.activeInterceptions.first?.phase == .response }
        let response = try XCTUnwrap(coordinator.breakpointEngine.activeInterceptions.first)
        XCTAssertEqual(response.body, Data("edited-replay".utf8))
        coordinator.breakpointEngine.resumeOriginal(interceptionId: response.id)
        let breakpointError = await sending.value
        XCTAssertNil(breakpointError)
        try await fixture.waitUntil { coordinator.trafficStore.transactions.count == 3 }
        XCTAssertTrue(coordinator.trafficStore.transactions.allSatisfy { !$0.appliedRules.isEmpty })
        XCTAssertTrue(coordinator.trafficStore.transactions.allSatisfy { $0.isHTTPS == tls })
        let streaming = Task { await fixture.send("/stream") }
        try await fixture.waitUntil {
          coordinator.trafficStore.transactions.last?.responseBody?.starts(with: Data("data: first".utf8)) == true
        }
        XCTAssertNil(coordinator.trafficStore.transactions.last?.completionTime)
        let streamError = await streaming.value
        XCTAssertNil(streamError)
        try await fixture.close()
      } catch {
        try? await fixture.close()
        throw error
      }
    }
  }

  @MainActor
  func testMCPReplayIsCapturedUnderItsTransactionID() async throws {
    let fixture = try await ReplayFixture(tls: true)
    do {
      let database = try LensDatabase.makeTemporary()
      let persistence = PersistenceManager(database: database)
      persistence.ensureDefaultSpace()
      let appState = AppState(
        configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"),
        persistence: persistence,
        coordinator: fixture.coordinator,
        systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
      )
      try await appState.startProxy()
      let defaults = try XCTUnwrap(UserDefaults(suiteName: "lens.mcp.tests.\(UUID().uuidString)"))
      let prompts = PromptCounter()
      let control = MCPRuleControl(
        appState: appState,
        activity: MCPActivityLog(),
        networkApproval: MCPNetworkApproval(defaults: defaults) { _ in
          prompts.count += 1
          return .once
        },
        isControlEnabled: { true },
        database: database,
      )
      let request = try ReplayRequest(
        source: .transaction(UUID()),
        method: "POST",
        url: XCTUnwrap(URL(string: "https://localhost:\(XCTUnwrap(fixture.origin.localAddress?.port))/echo")),
        headers: [("X-Agent", "1")],
        body: Data("from-agent".utf8),
        appliesRules: true,
        timeout: .seconds(10),
      )

      let outcome = try await control.replay(request, client: nil)

      XCTAssertEqual(outcome, ReplayOutcome(approval: .once, completed: true))
      XCTAssertEqual(prompts.count, 1)
      let store = fixture.coordinator.trafficStore
      try await fixture.waitUntil { store.transaction(byId: request.transactionID)?.responseBody != nil }
      let captured = try XCTUnwrap(store.transaction(byId: request.transactionID))
      XCTAssertEqual(captured.requestBody, Data("from-agent".utf8))
      XCTAssertEqual(captured.statusCode, 200)
      XCTAssertTrue(captured.requestHeaders.contains { $0.0 == "X-Agent" })
      XCTAssertFalse(captured.requestHeaders.contains {
        $0.0.caseInsensitiveCompare(ProxyRequestClient.transactionIDHeader) == .orderedSame
      })
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @MainActor
  func testPastedCurlWithApplyRulesOffRunsThroughProxyWithoutRulesForHTTPAndHTTPS() async throws {
    for tls in [false, true] {
      let fixture = try await ReplayFixture(tls: tls)
      do {
        let coordinator = fixture.coordinator
        coordinator.mapLocalEngine.rules = [MapLocalRule(
          name: "Would hide the origin",
          matchPattern: "*/echo",
          responseSource: .inlineBody,
          responseBody: "local",
        )]
        let url = "\(tls ? "https" : "http")://localhost:\(fixture.origin.localAddress!.port!)/echo"
        let model = Store(initialState: RequestEditor.State(
          request: RepeatableRequest(id: UUID(), source: .new, name: "", method: "GET", urlString: "https://")
        )) {
          RequestEditor()
        } withDependencies: {
          $0.uuid = .incrementing
          $0.continuousClock = ContinuousClock()
          $0.date = DateGenerator { Date() }
          $0.requestSender = RequestSenderClient(sender: coordinator.requestSender)
        }
        model.send(.binding(.set(
          \.urlString,
          "curl '\(url)' -H 'content-type: text/plain' --data-raw 'from-curl' --compressed -k",
        )))
        XCTAssertEqual(model.method, "POST")
        XCTAssertEqual(model.ignoredCurlOptions, ["-k"])
        XCTAssertTrue(model.appliesRules)
        model.send(.binding(.set(\.appliesRules, false)))

        await model.send(.sendButtonTapped).finish()
        XCTAssertNotNil(model.lastSend)
        XCTAssertNil(model.lastSend?.failure)
        try await fixture.waitUntil {
          coordinator.trafficStore.transactions.last?.connectionState == .completed
        }
        let transaction = try XCTUnwrap(coordinator.trafficStore.transactions.last)
        XCTAssertEqual(transaction.statusCode, 200)
        XCTAssertEqual(transaction.responseBody, Data("from-curl".utf8))
        XCTAssertTrue(transaction.appliedRules.isEmpty)
        XCTAssertEqual(transaction.id, model.lastSend?.transactionID)
        XCTAssertTrue(transaction.isSentByLens)
        try await fixture.close()
      } catch { try? await fixture.close(); throw error }
    }
  }

  @MainActor
  func testEmptyMapLocalResponseCanBeCapturedAndReusedForHTTPAndHTTPS() async throws {
    for tls in [false, true] {
      let fixture = try await ReplayFixture(tls: tls)
      do {
        for (method, statusCode) in [("GET", 200), ("GET", 204), ("HEAD", 200)] {
          let coordinator = fixture.coordinator
          let previousCount = coordinator.trafficStore.transactions.count
          coordinator.mapLocalEngine.rules = [MapLocalRule(
            name: "Empty response",
            matchPattern: "*/empty",
            responseSource: .inlineBody,
            responseBody: "",
            statusCode: statusCode,
          )]
          let firstError = await fixture.send("/empty", method: method)
          XCTAssertNil(firstError)
          try await fixture.waitUntil {
            coordinator.trafficStore.transactions.count == previousCount + 1
              && coordinator.trafficStore.transactions.last?.connectionState == .completed
          }
          let transaction = try XCTUnwrap(coordinator.trafficStore.transactions.last)
          XCTAssertEqual(transaction.statusCode, statusCode)
          XCTAssertTrue(transaction.responseBody?.isEmpty ?? true)
          XCTAssertGreaterThan(transaction.responseSize ?? 0, 0)

          let context = TransactionRuleDraft(kind: .mapLocal, transaction: transaction, spaceId: Space.defaultID)
          guard case let .mapLocal(rule) = context.rule else { return XCTFail("Expected a Map Local rule") }
          let editor = MapLocalEditorDraft(mode: .create(prefill: rule))
          XCTAssertFalse(editor.isSaveDisabled)
          coordinator.mapLocalEngine.rules = [editor.makeRule()]
          let replayError = await fixture.send("/empty", method: method)
          XCTAssertNil(replayError)
          try await fixture.waitUntil {
            coordinator.trafficStore.transactions.last?.appliedRules.contains { $0.ruleID == rule.id } == true
          }
          XCTAssertEqual(coordinator.trafficStore.transactions.last?.statusCode, statusCode)
          XCTAssertTrue(coordinator.trafficStore.transactions.last?.responseBody?.isEmpty ?? true)
        }
        try await fixture.close()
      } catch { try? await fixture.close(); throw error }
    }
  }

  @MainActor
  func testCompressedSSEReplayPublishesRewrittenEventsBeforeCompletion() async throws {
    for tls in [false, true] {
      let fixture = try await ReplayFixture(tls: tls)
      do {
        fixture.coordinator.rewriteEngine.rules = [RewriteRule(name: "Gzip event", matchPattern: "*/stream-gzip", actions: [
          RewriteAction(type: .modifyBody, phase: .response, findPattern: "first", replaceString: "rewritten")
        ])]
        fixture.coordinator.breakpointEngine.isArmed = true
        fixture.coordinator.breakpointEngine.rules = [BreakpointRule(
          name: "Gzip pause",
          matchPattern: "*/stream-gzip",
          interceptRequest: false,
          interceptResponse: true,
        )]
        let sending = Task { await fixture.send("/stream-gzip") }
        try await fixture.waitUntil { !fixture.coordinator.breakpointEngine.activeInterceptions.isEmpty }
        let hit = try XCTUnwrap(fixture.coordinator.breakpointEngine.activeInterceptions.first)
        XCTAssertNil(hit.body)
        fixture.coordinator.breakpointEngine.resumeOriginal(interceptionId: hit.id)
        try await fixture.waitUntil {
          fixture.coordinator.trafficStore.transactions.last?.modifiedResponse?.body == Data("data: rewritten\n\n".utf8)
        }
        XCTAssertNil(fixture.coordinator.trafficStore.transactions.last?.completionTime)
        let error = await sending.value
        XCTAssertNil(error)
        let response = try XCTUnwrap(fixture.coordinator.trafficStore.transactions.last?.modifiedResponse)
        XCTAssertEqual(response.body, Data("data: rewritten\n\ndata: second\n\n".utf8))
        XCTAssertFalse(response.headers.contains { $0.0.lowercased() == "content-encoding" })
        try await fixture.close()
      } catch { try? await fixture.close(); throw error }
    }
  }

  @MainActor
  func testInteractiveReplayWorkspace() async throws {
    try await runInteractiveWorkspace(inspector: false)
  }

  @MainActor
  func testInteractiveRequestInspector() async throws {
    guard ProcessInfo.processInfo.environment["LENS_INSPECTOR_UI_QA"] == "1" else {
      throw XCTSkip("Set LENS_INSPECTOR_UI_QA=1 to verify inspector actions interactively.")
    }
    try await runInteractiveWorkspace(inspector: true)
  }

  @MainActor
  private func runInteractiveWorkspace(inspector: Bool) async throws {
    guard inspector || ProcessInfo.processInfo.environment["LENS_RULE_UI_QA"] == "1" else {
      throw XCTSkip("Set LENS_RULE_UI_QA=1 for interactive desktop verification.")
    }
    prepareDependencies {
      $0.uuid = UUIDGenerator { UUID() }
      $0.date.now = Date()
    }
    let fixture = try await ReplayFixture(tls: true)
    let database = try LensDatabase.makeTemporary()
    let session = AuthSession(
      accessToken: "local-test",
      refreshToken: "local-test",
      identity: AuthIdentity(userID: UUID(), sessionID: UUID()),
      expiresAt: Date().addingTimeInterval(3600),
    )
    let persisted = PersistedAuthSession(
      refreshToken: session.refreshToken,
      userID: session.identity.userID,
      sessionID: session.identity.sessionID,
      lastValidatedAt: Date(),
    )
    let defaultsName = "Lens.ReplayQA.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
    defer { defaults.removePersistentDomain(forName: defaultsName) }
    for key in ["hasCompletedOnboarding", "hasCompletedProxySetup", "hasShownDeviceSetup"] {
      defaults.set(true, forKey: key)
    }
    defaults.set(1, forKey: "onboardingProgressMigrationVersion")
    try await withDependencies {
      $0.defaultDatabase = database
      $0.date.now = Date()
      $0.uuid = UUIDGenerator { UUID() }
      $0.spaceAccess = .personal
      $0.authAPIClient = AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      )
      $0.authCredentialStore = AuthCredentialStoreClient(load: { persisted }, save: { _ in }, delete: {
      })
      $0.authAccountCache = .noop
    } operation: {
      let auth = AuthSessionStore()
      await auth.restore()
      let account = AccountStore(client: .preview, accountID: session.identity.userID)
      let persistence = PersistenceManager(database: database)
      persistence.ensureDefaultSpace()
      let appState = AppState(
        configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"),
        persistence: persistence,
        accountStore: account,
        coordinator: fixture.coordinator,
        systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
      )
      try await appState.startProxy()
      let seedError = await fixture.send("/pause", body: "before")
      XCTAssertNil(seedError)
      try await fixture.waitUntil { !fixture.coordinator.trafficStore.transactions.isEmpty }
      let transaction = try XCTUnwrap(fixture.coordinator.trafficStore.transactions.first)
      if !inspector {
        fixture.coordinator.rewriteEngine.rules = [RewriteRule(name: "UI rewrite", matchPattern: "*/pause", actions: [
          RewriteAction(type: .replaceBody, phase: .request, bodyContent: "rewritten-ui")
        ])]
        fixture.coordinator.breakpointEngine.rules = [BreakpointRule(
          name: "UI pause",
          matchPattern: "*/pause",
          interceptRequest: true,
          interceptResponse: true,
        )]
        fixture.coordinator.breakpointEngine.isArmed = true
      } else {
        appState.appStore.send(.traffic(.selectionChanged(transaction.id)))
      }
      let sync = PersonalSyncManager(userDefaults: defaults, accountStatusProvider: { .noAccount })
      let theme = ThemeManager()
      let view = ReplayQAView(request: RepeatableRequest(from: transaction), showsEditor: !inspector)
        .environment(appState).environment(auth).environment(account).environment(sync)
        .environment(SpaceSharingManager(database: database, syncManager: sync))
        .environment(theme).environment(\.lensThemePalette, theme.palette)
        .environment(appState.networkMonitor).environment(fixture.coordinator.trafficStore)
        .environment(fixture.coordinator.breakpointEngine).environment(fixture.coordinator.mapLocalEngine)
        .environment(fixture.coordinator.rewriteEngine).defaultAppStorage(defaults)
      let hosting = NSHostingView(rootView: view)
      hosting.sizingOptions = []
      let window = NSWindow(
        contentRect: NSRect(x: 80, y: 80, width: inspector ? 780 : 1200, height: 780),
        styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false,
      )
      window.isReleasedWhenClosed = false
      window.title = inspector ? "Lens — Inspector verification" : "Lens — Replay verification"
      window.contentView = hosting
      window.makeKeyAndOrderFront(nil)
      NSApp.activate()
      defer { window.close() }
      if inspector {
        for _ in 0 ..< 6000 {
          if !window.isVisible {
            break
          }
          try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(window.isVisible, "Close the fixture window to finish manual UI verification")
        XCTAssertEqual(fixture.coordinator.mapLocalEngine.rules.count, 1)
        XCTAssertEqual(fixture.coordinator.rewriteEngine.rules.count, 1)
        XCTAssertEqual(fixture.coordinator.breakpointEngine.rules.count, 1)
        XCTAssertFalse(fixture.coordinator.breakpointEngine.isArmed)
        XCTAssertGreaterThanOrEqual(fixture.coordinator.trafficStore.transactions.count, 2)
        XCTAssertEqual(fixture.coordinator.trafficStore.transactions.last?.connectionState, .completed)
        let applied = fixture.coordinator.trafficStore.transactions.flatMap(\.appliedRules)
        XCTAssertTrue(applied.contains { $0.kind == .mapLocal })
        XCTAssertTrue(applied.contains { $0.kind == .rewrite })
        XCTAssertTrue(applied.contains { $0.kind == .breakpoint })
      } else {
        for _ in 0 ..< 1800 {
          if
            fixture.coordinator.trafficStore.transactions.count >= 2,
            fixture.coordinator.trafficStore.transactions.last?.connectionState == .completed,
            fixture.coordinator.breakpointEngine.activeInterceptions.isEmpty,
            appState.appStore.requestWindow.editor?.isSending != true {
            break
          }
          try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(fixture.coordinator.trafficStore.transactions.count, 2)
        XCTAssertEqual(fixture.coordinator.trafficStore.transactions.last?.responseBody, Data("rewritten-ui".utf8))
        XCTAssertEqual(fixture.coordinator.trafficStore.transactions.last?.connectionState, .completed)
        XCTAssertTrue(fixture.coordinator.breakpointEngine.activeInterceptions.isEmpty)
        XCTAssertNotEqual(appState.appStore.requestWindow.editor?.isSending, true)
        XCTAssertNil(appState.appStore.requestWindow.editor?.alert)
        try await Task.sleep(for: .seconds(40))
      }
    }
    try await fixture.close()
  }

  @MainActor
  func testRepeatRequestFindsTheRequestItSent() async throws {
    let fixture = try await ReplayFixture(tls: false)
    do {
      let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
      persistence.ensureDefaultSpace()
      let appState = withDependencies {
        $0.uuid = UUIDGenerator { UUID() }
      } operation: {
        AppState(
          configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"),
          persistence: persistence,
          coordinator: fixture.coordinator,
          systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
        )
      }
      try await appState.startProxy()
      let sendError = await fixture.send("/echo", body: "once more")
      XCTAssertNil(sendError)
      let mirror = appState.trafficMirror
      try await fixture.waitUntil { mirror.transactions.first?.connectionState == .completed }
      let old = try XCTUnwrap(mirror.transactions.first?.id)
      appState.appStore.send(.traffic(.selectionChanged(old)))
      appState.selectedSidebarSection = .rules

      await appState.repeatSelectedTransaction()
      let sent = { ToastCenter.shared.queue.toasts.filter { $0.message == "Sent again" } }
      try await fixture.waitUntil { !sent().isEmpty }
      XCTAssertEqual(sent().map(\.actionTitle), ["Show"])
      XCTAssertNil(appState.appStore.traffic.awaitedRepeat)
      XCTAssertEqual(appState.appStore.traffic.selectedTransactionId, old)

      try await fixture.waitUntil { mirror.transactions.count == 2 && mirror.transactions.last?.connectionState == .completed }
      let new = try XCTUnwrap(mirror.transactions.last)
      XCTAssertEqual(new.requestBody ?? fixture.coordinator.trafficStore.transactions.last?.requestBody, Data("once more".utf8))
      try ToastCenter.shared.performAction(of: XCTUnwrap(sent().first?.id))
      XCTAssertEqual(appState.selectedSidebarSection, .allTraffic)
      XCTAssertEqual(appState.appStore.traffic.pendingSelection, new.id)
      try await fixture.waitUntil { !appState.appStore.traffic.isRepeating }
      XCTAssertNil(appState.appStore.traffic.repeatError)

      try await fixture.coordinator.stopProxy()
      await appState.repeatSelectedTransaction()
      let failure = { ToastCenter.shared.queue.toasts.last { $0.kind == .failure && $0.message.contains("Start Lens’s proxy") } }
      try await fixture.waitUntil { failure() != nil }
      XCTAssertNil(appState.appStore.traffic.repeatError)
      try ToastCenter.shared.dismiss(XCTUnwrap(failure()).id)
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @MainActor
  func testStoppedReplayDoesNotStartUnobservedListener() async {
    let coordinator = ProxyCoordinator(configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"))
    let request = RepeatableRequest(id: UUID(), source: .new, name: "Stopped", method: "GET", urlString: "http://127.0.0.1:1/")
    let error = await coordinator.requestSender.sendRequest(request)
    XCTAssertEqual(error, "Start Lens’s proxy before sending requests.")
    XCTAssertNil(coordinator.boundEndpoint)
    XCTAssertTrue(coordinator.trafficStore.transactions.isEmpty)
  }
}

@MainActor
private final class PromptCounter {
  var count = 0
}

@MainActor
private final class ReplayFixture {
  let directory: URL
  let group: MultiThreadedEventLoopGroup = .init(numberOfThreads: 1)
  let origin: Channel
  let coordinator: ProxyCoordinator
  let tls: Bool

  init(tls: Bool) async throws {
    self.tls = tls
    directory = FileManager.default.temporaryDirectory.appendingPathComponent("lens-replay-\(UUID())")
    let ca = try CertificateAuthority(storageDirectory: directory)
    let store = CertificateStore(certificateAuthority: ca)
    let (cert, key) = try await store.certificateForHost("localhost")
    let root = try await store.caCertificateNIOSSL()
    let serverContext = try NIOSSLContext(configuration: .makeServerConfiguration(
      certificateChain: [.certificate(cert), .certificate(root)],
      privateKey: .privateKey(key),
    ))
    var trust = TLSConfiguration.makeClientConfiguration()
    trust.trustRoots = .certificates([root])
    let originTrust = try NIOSSLContext(configuration: trust)
    origin = try await ServerBootstrap(group: group).childChannelInitializer { channel in
      channel.eventLoop.makeCompletedFuture {
        if tls {
          try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: serverContext))
        }
        try channel.pipeline.syncOperations.addHandlers([
          HTTPResponseEncoder(),
          ByteToMessageHandler(HTTPRequestDecoder()),
          ReplayOriginHandler(),
        ])
      }
    }.bind(host: "127.0.0.1", port: 0).get()
    coordinator = ProxyCoordinator(
      configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"),
      proxyServerFactory: { configuration, traffic, breakpoint, map, rewrite in
        ProxyServer(
          configuration: configuration,
          trafficStore: traffic,
          breakpointEngine: breakpoint,
          mapLocalEngine: map,
          rewriteEngine: rewrite,
          certificateAuthority: ca,
          upstreamTLSContext: originTrust,
        )
      },
    )
    try await coordinator.startProxy()
  }

  func send(_ path: String, body: String? = nil, method: String? = nil) async -> String? {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Replay QA",
      method: method ?? (body == nil ? "GET" : "POST"),
      urlString: "\(tls ? "https" : "http")://localhost:\(origin.localAddress!.port!)\(path)",
      body: body.map { Data($0.utf8) },
    )
    let send = Task { await coordinator.requestSender.sendRequest(request) }
    let timeout = Task { try await Task.sleep(for: .seconds(15)); send.cancel() }
    let result = await send.value
    timeout.cancel()
    return result
  }

  func waitUntil(_ condition: @MainActor () -> Bool) async throws {
    for _ in 0 ..< 500 {
      if condition() {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw NSError(domain: "Replay condition timed out", code: 1)
  }

  func close() async throws {
    try await coordinator.stopProxy()
    try await origin.close().get()
    try await group.shutdownGracefully()
    try FileManager.default.removeItem(at: directory)
  }
}

private final class ReplayOriginHandler: ChannelInboundHandler {
  typealias InboundIn = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart
  private var head: HTTPRequestHead?
  private var body: ByteBuffer = .init()

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case let .head(head): self.head = head; body.clear()
    case var .body(chunk): body.writeBuffer(&chunk)
    case .end:
      if head?.uri == "/stream" || head?.uri == "/stream-gzip" {
        let compressed = head?.uri == "/stream-gzip"
        var headers: HTTPHeaders = ["Content-Type": "text/event-stream", "Transfer-Encoding": "chunked"]
        if compressed {
          headers.add(name: "Content-Encoding", value: "gzip")
        }
        context.write(
          wrapOutboundOut(.head(.init(
            version: .http1_1,
            status: .ok,
            headers: headers,
          ))),
          promise: nil,
        )
        let first = compressed ? Data(base64Encoded: "H4sIAAAAAAAAE0pJLEm0UkjLLCou4eICAAAA//8=")! : Data("data: first\n\n".utf8)
        let last = compressed ? Data(base64Encoded: "SwFzilOT8/NSuLgAaL6WWhsAAAA=")! : Data("data: second\n\n".utf8)
        context.writeAndFlush(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: first)))), promise: nil)
        let channel = context.channel
        channel.eventLoop.scheduleTask(in: .seconds(2)) {
          channel.write(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(bytes: last))), promise: nil)
          channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
        }
      } else {
        context.write(
          wrapOutboundOut(.head(.init(version: .http1_1, status: .ok, headers: ["Content-Length": "\(body.readableBytes)"]))),
          promise: nil,
        )
        context.write(wrapOutboundOut(.body(.byteBuffer(body))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
      }
    }
  }
}

@MainActor
private struct ReplayQAView: View {
  @Environment(AppState.self) private var appState
  let request: RepeatableRequest
  var showsEditor = true
  var body: some View {
    MainWindow().onAppear {
      if showsEditor {
        appState.appStore.send(.requestWindow(.open(request)))
      }
    }
  }
}
