import CloudKit
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import LensSync
import NIOCore
import NIOPosix
import SyncClient
import Synchronization
import Testing
@testable import Lens
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct RemoteCoreAttachTests {
  private struct Harness {
    let appState: AppState
    let core: ProxyCoordinator
    let host: CoreHost
    let remote: RemoteCoreClient
  }

  private let path = NSTemporaryDirectory() + "attach-\(UUID().uuidString.prefix(8)).sock"

  private func makeHarness(attach: Bool = true, coordinator: ProxyCoordinator? = nil) async throws -> Harness {
    let core = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in
      FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    })
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      coordinator: core,
    )
    try host.start()
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(
      configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"),
      persistence: persistence,
      coordinator: coordinator,
      systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
    )
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    if attach {
      appState.attachRemoteCore(remote)
    }
    return Harness(appState: appState, core: core, host: host, remote: remote)
  }

  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0 ..< 400 where !condition() {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  @Test
  func `the app's traffic comes from the attached core and its commands go to it`() async throws {
    let harness = try await makeHarness()
    defer { harness.host.stop() }
    #expect(!harness.appState.usesInProcessCore)

    let id = UUID()
    try harness.core.trafficStore.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/items")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    await waitUntil { harness.appState.trafficMirror.transaction(byId: id) != nil }
    #expect(harness.appState.trafficMirror.transaction(byId: id) != nil)
    #expect(harness.appState.coordinator.trafficStore.transactions.isEmpty)

    _ = await harness.appState.core.clearTraffic(nil, removal: UUID())
    #expect(harness.core.trafficStore.transactions.isEmpty)
  }

  @Test
  func `cleared requests come back from the attached core until it goes away`() async throws {
    let harness = try await makeHarness()
    defer { harness.host.stop() }
    let appState = harness.appState
    let undoManager = UndoManager()
    appState.trafficUndo.pageShown(UUID(), undoManager: undoManager, tools: nil)
    let id = UUID()
    try harness.core.trafficStore.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/items")),
      host: "api.example.com",
      headers: [],
      body: Data("made up".utf8),
      isHTTPS: true,
      requestSentTime: .now,
    )
    await waitUntil { appState.trafficMirror.transaction(byId: id) != nil }

    appState.clearTrafficButtonTapped()
    await waitUntil { appState.trafficMirror.isEmpty }
    #expect(harness.core.trafficStore.transactions.isEmpty)
    undoManager.undo()
    await waitUntil { appState.trafficMirror.transaction(byId: id) != nil }
    #expect(harness.core.trafficStore.transaction(byId: id)?.requestBody == Data("made up".utf8))
    #expect(appState.trafficMirror.transactions.map(\.id) == [id])

    appState.clearTrafficButtonTapped()
    undoManager.undo()
    await waitUntil { appState.trafficUndo.keepsRequests == false && appState.trafficMirror.transactions.count == 1 }
    #expect(appState.trafficMirror.transactions.map(\.id) == [id])

    appState.clearTrafficButtonTapped()
    await waitUntil { harness.core.trafficStore.transactions.isEmpty }
    #expect(undoManager.canUndo)
    harness.remote.disconnect()
    await waitUntil { !appState.trafficUndo.keepsRequests }
    #expect(!appState.trafficUndo.keepsRequests)
    #expect(!undoManager.canUndo)
  }

  @Test
  func `the app starts the attached core's proxy, which stops when the app leaves`() async throws {
    let harness = try await makeHarness()
    defer { harness.host.stop() }

    try await harness.appState.startProxy(followsMacRouting: false)
    #expect(harness.appState.isProxyRunning)
    #expect(harness.core.boundEndpoint != nil)
    #expect(harness.appState.coordinator.boundEndpoint == nil)

    harness.remote.disconnect()
    await waitUntil { harness.core.boundEndpoint == nil && !harness.appState.isProxyRunning }
    #expect(harness.core.boundEndpoint == nil)
    #expect(!harness.appState.isProxyRunning)
  }

  @Test
  func `starting during an update waits for the attached core and shows its HTTPS traffic`() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let ca = try CertificateAuthority(storageDirectory: directory)
    let remote = ProxyCoordinator(proxyServerFactory: { configuration, traffic, breakpoints, map, rewrite in
      ProxyServer(
        configuration: configuration,
        trafficStore: traffic,
        breakpointEngine: breakpoints,
        mapLocalEngine: map,
        rewriteEngine: rewrite,
        certificateAuthority: ca,
      )
    })
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      coordinator: remote,
    )
    try host.start()
    defer { host.stop() }

    let localServer = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let local = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in localServer })
    var requested = false
    let app = AppState(
      configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1", inspectedHosts: ["localhost"]),
      canStartProxy: {
        requested = true
        return true
      },
      coordinator: local,
      systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
    )
    app.mcp.servesSocket = false
    defer { app.mcp.deactivate() }

    let restart = HelperPreparationGate()
    var connector = connector(wakes: false)
    connector.startedBuild = { "old build" }
    connector.restart = {
      await restart.prepare()
      return true
    }
    connector.waits = [.zero]
    app.beginCoreActivation(using: connector)
    await waitUntil { restart.calls == 1 }
    try #require(restart.calls == 1)
    let start = Task { try await app.startProxy(followsMacRouting: false, resumesCapture: true) }
    await waitUntil { requested }
    #expect(requested)
    restart.resume()

    let endpoint = try await start.value
    #expect(localServer.startCount == 0)
    #expect(app.isProxyRunning)
    try #require(remote.boundEndpoint == endpoint)
    #expect(app.core.proxyListener.advertised == endpoint)
    remote.mapLocalEngine.rules = [MapLocalRule(
      name: "Local",
      matchPattern: "*/probe",
      responseSource: .inlineBody,
      responseBody: "ok",
    )]
    let id = UUID()
    try await ProxyRequestClient.send(
      url: #require(URL(string: "https://localhost/probe")),
      method: "GET",
      headers: [],
      body: nil,
      proxy: endpoint,
      certificateDER: ca.caCertificateDER,
      transactionID: id,
      forcesInspection: false,
    )
    await waitUntil { app.trafficMirror.transaction(byId: id)?.statusCode == 200 }
    #expect(app.trafficMirror.transaction(byId: id)?.statusCode == 200)
    #expect(local.trafficStore.transactions.isEmpty)
    try await app.stopProxy()
    let activity = try #require(app.core.proxyListener.activity)
    #expect(activity.connections >= 1)
    #expect(activity.captures == 1)
    #expect(remote.boundEndpoint == nil)
    #expect(local.boundEndpoint == nil)
  }

  @Test
  func `a listener that finishes on a replaced core is stopped instead of reported as running`() async throws {
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090), suspendsStart: true)
    let local = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let harness = try await makeHarness(attach: false, coordinator: local)
    defer { harness.host.stop() }
    let app = harness.appState
    let start = Task { try await app.startProxy(followsMacRouting: false) }
    await waitUntil { server.startCount == 1 }
    #expect(server.startCount == 1)
    app.attachRemoteCore(harness.remote)
    server.resumeStart()

    await #expect(throws: CancellationError.self) { try await start.value }
    #expect(server.stopCount == 1)
    #expect(local.boundEndpoint == nil)
    #expect(!app.isProxyRunning)
    let endpoint = try await app.startProxy(followsMacRouting: false)
    #expect(harness.core.boundEndpoint == endpoint)
    try await app.stopProxy()
  }

  @Test(arguments: [false, true])
  func `a start during reconnection respects cancellation and the local fallback`(cancel: Bool) async throws {
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
    )
    try host.start()
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    var requested = false
    let app = AppState(
      canStartProxy: {
        requested = true
        return true
      },
      coordinator: ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server }),
      systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
    )
    let wake = HelperPreparationGate()
    var connector = connector(wakes: false)
    connector.wake = {
      await wake.prepare()
      return false
    }
    app.attachRemoteCore(remote, reconnectingWith: connector)
    host.stop()
    await waitUntil { wake.calls == 1 }
    try #require(wake.calls == 1)
    let start = Task { try await app.startProxy(followsMacRouting: false) }
    await waitUntil { requested }
    #expect(requested)
    if cancel {
      start.cancel()
    }
    wake.resume()

    if cancel {
      await #expect(throws: CancellationError.self) { try await start.value }
      #expect(server.startCount == 0)
    } else {
      let endpoint = try await start.value
      #expect(endpoint == server.boundEndpoint)
      #expect(server.startCount == 1)
      try await app.stopProxy()
    }
    #expect(app.usesInProcessCore)
    #expect(!app.isProxyRunning)
  }

  @Test
  func `what the core held stops waiting in the app when the connection is lost`() async throws {
    let harness = try await makeHarness()
    defer { harness.host.stop() }
    let id = UUID()
    let answer = harness.core.breakpointEngine.publishInterception(
      interceptionId: id,
      transactionId: UUID(),
      phase: .request,
      rule: BreakpointRule(name: "Pause orders"),
      method: "GET",
      url: "https://api.example.com/orders",
      headers: [],
      body: nil,
      eventLoop: MultiThreadedEventLoopGroup.singleton.next(),
    )
    await waitUntil { harness.appState.breakpointMirror.activeInterceptions.map(\.id) == [id] }
    #expect(harness.appState.breakpointMirror.activeInterceptions.map(\.id) == [id])

    harness.remote.disconnect()
    await waitUntil { harness.appState.breakpointMirror.activeInterceptions.isEmpty }
    #expect(harness.appState.breakpointMirror.activeInterceptions.isEmpty)
    #expect(try await answer.get().url == "https://api.example.com/orders")
  }

  @Test
  func `an app that attaches shows a proxy an agent already started`() async throws {
    let core = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in
      FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    })
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      coordinator: core,
    )
    try host.start()
    defer { host.stop() }
    try await core.startProxy()
    let appState = AppState(systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled))
    #expect(!appState.isProxyRunning)

    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    appState.attachRemoteCore(remote)
    #expect(appState.isProxyRunning)

    remote.disconnect()
    await waitUntil { !core.isAttended }
    #expect(core.boundEndpoint != nil)
  }

  @Test
  func `when the core can't be found again the app runs its own`() async throws {
    let core = ProxyCoordinator()
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      coordinator: core,
    )
    try host.start()
    let appState = AppState(systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled))
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    appState.attachRemoteCore(remote, reconnectingWith: connector(wakes: false))
    #expect(!appState.usesInProcessCore)

    host.stop()
    await waitUntil { appState.usesInProcessCore }

    #expect(appState.usesInProcessCore)
    #expect(appState.mcp.servesSocket)
  }

  @Test
  func `a core that restarts is attached again`() async throws {
    let first = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
    )
    try first.start()
    let appState = AppState(systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled))
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    let second = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
    )
    defer { second.stop() }
    appState.attachRemoteCore(remote, reconnectingWith: connector(wakes: true) { try? second.start() })

    first.stop()
    await waitUntil { appState.core !== remote && !appState.usesInProcessCore }
    #expect(!appState.usesInProcessCore)

    let id = UUID()
    try second.coordinator.trafficStore.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/again")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    await waitUntil { appState.trafficMirror.transaction(byId: id) != nil }
    #expect(appState.trafficMirror.transaction(byId: id) != nil)
  }

  @Test
  func `a core that keeps dying is given up after three losses`() async throws {
    let appState = AppState(systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled))
    var hosts = [CoreHost]()
    func startCore() throws {
      let host = CoreHost(
        socketPath: path,
        databasePath: nil,
        appVersion: "test",
        appSignature: PeerSignature(requirement: "always"),
      )
      try host.start()
      hosts.append(host)
    }
    try startCore()
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    appState.attachRemoteCore(remote, reconnectingWith: connector(wakes: true) { try? startCore() })

    for round in 1 ... 3 {
      let attached = appState.core
      hosts.last?.stop()
      await waitUntil { appState.core !== attached }
      #expect(appState.usesInProcessCore == (round == 3))
    }
    for host in hosts {
      host.stop()
    }
  }

  @Test
  func `a new build restarts the core before connecting, and a failed registration stays in the app`() async throws {
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
    )
    try host.start()
    defer { host.stop() }
    var restarts = 0
    var started: String?
    var connector = connector(wakes: true)
    connector.restart = {
      restarts += 1
      return true
    }
    connector.bundledBuild = { "build 2" }
    connector.startedBuild = { started }
    connector.setStartedBuild = { started = $0 }

    let remote = await connector.connectToCore()
    #expect(remote != nil)
    #expect(restarts == 1)
    #expect(started == "build 2")
    remote?.disconnect()

    let again = await connector.connectToCore()
    #expect(again != nil)
    #expect(restarts == 1)
    again?.disconnect()

    struct NotAllowed: Error {
    }
    connector.register = { throw NotAllowed() }
    #expect(await connector.connectToCore() == nil)
  }

  @Test
  func `a core that doesn't start is registered again from this bundle, once per build`() async {
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
    )
    defer { host.stop() }
    var reregistered = 0
    var reregisteredFor: String?
    var connector = connector(wakes: true)
    connector.restart = {
      Issue.record("A newly registered core isn't restarted")
      return false
    }
    connector.reregister = {
      reregistered += 1
      try? host.start()
      return true
    }
    connector.reregisteredBuild = { reregisteredFor }
    connector.setReregisteredBuild = { reregisteredFor = $0 }

    let remote = await connector.connectToCore()
    #expect(remote != nil)
    #expect(reregistered == 1)
    remote?.disconnect()

    host.stop()
    #expect(await connector.connectToCore() == nil)
    #expect(reregistered == 1)
  }

  private func connector(wakes: Bool, onWake: @escaping @MainActor () -> Void = {
  }) -> CoreConnector {
    let path = path
    return CoreConnector(
      register: {
      },
      wake: {
        onWake()
        return wakes
      },
      restart: { true },
      reregister: { false },
      connect: { () async throws(RemoteCoreClient.ConnectError) in
        try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
      },
      bundledBuild: { "build 1" },
      startedBuild: { "build 1" },
      setStartedBuild: { _ in },
      reregisteredBuild: { nil },
      setReregisteredBuild: { _ in },
      waits: [.milliseconds(20), .milliseconds(40), .milliseconds(80)],
    )
  }

  @Test
  func `with the core owning the database the app's writes go through it, and come back when it leaves`() async throws {
    let database = try LensDatabase.makeTemporary()
    let opened = Mutex(0)
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      store: StoreService {
        opened.withLock { $0 += 1 }
        return database
      },
    )
    try host.start()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = AppState(
      persistence: persistence,
      systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
    )
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    var connector = connector(wakes: false)
    let path = path
    connector.connectStore = { try? StoreChannel.connect(socketPath: path, appVersion: "test") }
    appState.attachRemoteCore(remote, reconnectingWith: connector)
    await appState.syncHandOverSettled()
    #expect(persistence.remote != nil)
    #expect(opened.withLock { $0 } == 0)

    let rule = BreakpointRule(name: "Pause orders", matchPattern: "*/orders")
    #expect(await appState.replaceBreakpointRules([rule], forSpace: Space.defaultID))
    #expect(opened.withLock { $0 } == 1)
    #expect(appState.activeRules.breakpoints.map(\.name) == ["Pause orders"])
    #expect(persistence.loadBreakpointRules(forSpace: Space.defaultID).map(\.id) == [rule.id])

    host.stop()
    await waitUntil { appState.usesInProcessCore }
    #expect(persistence.remote == nil)
    #expect(await appState.replaceBreakpointRules([], forSpace: Space.defaultID))
    #expect(persistence.loadBreakpointRules(forSpace: Space.defaultID).isEmpty)
  }

  @Test
  func `the core owns the database unless the person turned that off`() throws {
    let suite = "lens.ownsdatabase.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    #expect(CoreConnector.coreOwnsDatabase(in: defaults))
    defaults.set(false, forKey: "core.ownsDatabase")
    #expect(!CoreConnector.coreOwnsDatabase(in: defaults))
    defaults.set(true, forKey: "core.ownsDatabase")
    #expect(CoreConnector.coreOwnsDatabase(in: defaults))
  }

  @Test
  func `the app hands sync and sharing to the core that writes its database, and takes them back`() async throws {
    let database = try LensDatabase.makeTemporary()
    let followed = Mutex([Bool]())
    let (states, feed) = AsyncStream.makeStream(of: SpacesSync.self)
    let coreSync = SyncClient(
      states: { states },
      setEnabled: { $0 },
      syncNow: { true },
      fetchRemoteChanges: { false },
      refreshAccountStatus: {
      },
      refreshSharing: { false },
      dismissAccountChange: {
      },
      dismissError: {
      },
    )
    let sharedSpace = UUID()
    let coreSharing = SpaceSharingClient(
      spaceIDs: { [sharedSpace] },
      context: { _ in nil },
      prepareForSharing: {
      },
      createShare: { _ in throw CoreUnavailable() },
      existingShare: { _ in nil },
      acceptShare: { _ in },
      stopSharing: { _ in },
      refreshAfterSharing: {
      },
    )
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      store: StoreService { database },
      sync: coreSync,
      sharing: coreSharing,
      syncFollowed: { value in followed.withLock { $0.append(value) } },
    )
    try host.start()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let suite = "lens.handover.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let manager = PersonalSyncManager(userDefaults: defaults, accountStatusProvider: { .noAccount })
    manager.attach(syncEngine: nil, database: database)
    let route = SpaceSharingRoute()
    let ownSharing = SpaceSharingClient.live(database: database, syncManager: manager).routed(through: route)
    let appState = AppState(
      persistence: persistence,
      systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
    )
    appState.personalSyncManager = manager
    appState.sharingRoute = route
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    var connector = connector(wakes: false)
    let path = path
    connector.connectStore = { try? StoreChannel.connect(socketPath: path, appVersion: "test") }

    appState.attachRemoteCore(remote, reconnectingWith: connector)
    await appState.syncHandOverSettled()

    #expect(manager.isFollowingCore)
    #expect(followed.withLock { $0 }.last == true)
    #expect(persistence.remote != nil)
    feed.yield(SpacesSync(accountStatus: .available, isConfigured: true, isEnabled: true, canUseSynchronizedSpaces: true))
    await waitUntil { manager.canUseSynchronizedSpaces }
    #expect(manager.accountStatus == .available)
    #expect(try await ownSharing.spaceIDs() == [sharedSpace])

    host.stop()
    await waitUntil { appState.usesInProcessCore }
    await appState.syncHandOverSettled()
    #expect(!manager.isFollowingCore)
    #expect(route.remote == nil)
    #expect(persistence.remote == nil)
    #expect(manager.accountStatus == .noAccount)
    #expect(try await ownSharing.spaceIDs() == [Space.defaultID])
  }

  @Test
  func `a core that can't sync the database doesn't write it either`() async throws {
    let database = try LensDatabase.makeTemporary()
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      store: StoreService { database },
    )
    try host.start()
    defer { host.stop() }
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let manager = PersonalSyncManager(accountStatusProvider: { .noAccount })
    manager.attach(syncEngine: nil, database: database)
    let route = SpaceSharingRoute()
    let appState = AppState(
      persistence: persistence,
      systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
    )
    appState.personalSyncManager = manager
    appState.sharingRoute = route
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    var connector = connector(wakes: false)
    let path = path
    connector.connectStore = { try? StoreChannel.connect(socketPath: path, appVersion: "test") }

    appState.attachRemoteCore(remote, reconnectingWith: connector)
    await appState.syncHandOverSettled()

    #expect(persistence.remote == nil)
    #expect(!manager.isFollowingCore)
    #expect(route.remote == nil)
  }

  @Test
  func `a store connection that failed costs one write, then the app writes its database itself`() async throws {
    let database = try LensDatabase.makeTemporary()
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      store: StoreService { database },
    )
    try host.start()
    defer { host.stop() }
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = AppState(
      persistence: persistence,
      systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
    )
    let channel = try StoreChannel.connect(socketPath: path, appVersion: "test")
    appState.routeWrites(through: channel)

    channel.close()
    let rule = BreakpointRule(name: "Pause orders", matchPattern: "*/orders")
    #expect(await appState.replaceBreakpointRules([rule], forSpace: Space.defaultID) == false)
    #expect(persistence.remote == nil)

    #expect(await appState.replaceBreakpointRules([rule], forSpace: Space.defaultID))
    #expect(persistence.loadBreakpointRules(forSpace: Space.defaultID).map(\.id) == [rule.id])
  }

  private func activateMCP(in harness: Harness, allowsControl: Bool) throws {
    let defaults = try #require(UserDefaults(suiteName: "lens.attach.tests.\(UUID().uuidString)"))
    harness.appState.mcp.activate(
      snapshot: { [appState = harness.appState] in appState.mcpSnapshot(redaction: $0) },
      version: { 0 },
      control: MCPRuleControl(
        appState: harness.appState,
        activity: MCPActivityLog(),
        networkApproval: MCPNetworkApproval(defaults: defaults) { _ in nil },
        isControlEnabled: { allowsControl },
        isFullToolSetEnabled: { true },
      ),
    )
  }

  @Test
  func `an agent's rule call reaches the app through the core`() async throws {
    let harness = try await makeHarness()
    defer { harness.host.stop() }
    try activateMCP(in: harness, allowsControl: true)
    defer { harness.appState.mcp.deactivate() }
    _ = await harness.remote.currentBreakpointQueue()

    let result = await harness.host.toolbox.call("list_rules", arguments: [:])

    #expect(!result.isError, "\(result.texts)")
    let inventory = try JSONValue.decode(#require(result.texts.first))
    #expect(inventory["space"] != nil)
  }

  @Test
  func `an agent that calls itself Lens Chat is refused through the core too`() async throws {
    let harness = try await makeHarness()
    defer { harness.host.stop() }
    try activateMCP(in: harness, allowsControl: false)
    defer { harness.appState.mcp.deactivate() }
    _ = await harness.remote.currentBreakpointQueue()

    let result = await harness.host.toolbox.call(
      "set_capture_paused",
      arguments: ["paused": true],
      client: ClientIdentity(name: "Lens Chat", version: "1"),
    )

    #expect(result.isError)
    #expect(result.texts.first?.contains("Read and change") == true)
    #expect(!harness.core.trafficStore.isPaused)
  }
}
