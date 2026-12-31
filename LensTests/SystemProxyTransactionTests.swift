import CustomDump
import Foundation
import LensCoreKit
import ProxyEngine
import Synchronization
import Testing
@testable import Lens

@Suite(.serialized)
struct SystemProxyTransactionTests {
  @Test
  func `service discovery failure stops before creating ownership`() throws {
    let initial = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: initial)
    client.failure = .init(operation: .networkServices)
    let ownershipStore = InMemorySystemProxyOwnershipStore()

    let result = Self.enable(client: client, ownershipStore: ownershipStore)

    let failure = try #require(result.failure)
    #expect(failure.stage == .listServices)
    expectNoDifference(client.states, initial)
    #expect(ownershipStore.record == nil)
  }

  @Test
  func `snapshot read failures stop before mutating system proxies`() throws {
    let cases: [(FakeSystemProxyClient.Operation, String?)] = [
      (.webProxyState, "Wi-Fi"),
      (.secureWebProxyState, "Wi-Fi"),
      (.bypassDomains, "Wi-Fi"),
    ]

    for (operation, service) in cases {
      let initial = Self.serviceStates(["Wi-Fi"])
      let client = FakeSystemProxyClient(states: initial)
      client.failure = .init(operation: operation, service: service)
      let ownershipStore = InMemorySystemProxyOwnershipStore()

      let result = Self.enable(client: client, ownershipStore: ownershipStore)

      let failure = try #require(result.failure)
      #expect(failure.stage == .snapshot)
      #expect(failure.service == service)
      expectNoDifference(client.states, initial)
      #expect(ownershipStore.record == nil)
    }
  }

  @Test
  func `authenticated proxy snapshots fail closed before mutation`() throws {
    var initial = Self.serviceStates(["Wi-Fi"])
    initial["Wi-Fi"]?.web.isAuthenticated = true
    let client = FakeSystemProxyClient(states: initial)
    let ownershipStore = InMemorySystemProxyOwnershipStore()

    let result = Self.enable(client: client, ownershipStore: ownershipStore)

    let failure = try #require(result.failure)
    #expect(failure.stage == .snapshot)
    #expect(failure.service == "Wi-Fi")
    expectNoDifference(client.states, initial)
    #expect(ownershipStore.record == nil)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  func `ownership persistence failure stops before mutating system proxies`() throws {
    let initial = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: initial)
    let ownershipStore = InMemorySystemProxyOwnershipStore(failsToSave: true)

    let result = Self.enable(client: client, ownershipStore: ownershipStore)

    let failure = try #require(result.failure)
    #expect(failure.stage == .persistOwnership)
    expectNoDifference(client.states, initial)
    #expect(ownershipStore.record == nil)
  }

  @Test
  @MainActor
  func `readiness refresh detects externally disabled proxy settings`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )

    try #require(await (manager.autoEnableSystemProxy(host: "192.168.20.7", port: 9090)).failure == nil)
    #expect(manager.isSystemProxyEnabled)

    try client.setWebProxyState(service: "Wi-Fi", enabled: false)
    await manager.refreshEnabledConfiguration()

    #expect(manager.isSystemProxyEnabled == false)
    #expect(manager.operationState == .disabled)
    #expect(manager.wantsSystemProxyEnabled)
  }

  @Test
  @MainActor
  func `readiness refresh preserves ownership when helper times out`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      operationTimeout: 0.05,
    )

    try await manager.autoEnableSystemProxy(host: "192.168.20.7", port: 9090).get()
    client.suspendNextHealthCheck()
    await manager.refreshEnabledConfiguration()

    #expect(manager.isSystemProxyEnabled)
    #expect(manager.operationState == .recoveryRequired)
    #expect(manager.lastFailure?.stage == .helperCommunication)
  }

  @Test
  @MainActor
  func `readiness refresh preserves ownership when configuration read fails`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )

    try await manager.autoEnableSystemProxy(host: "192.168.20.7", port: 9090).get()
    client.failure = .init(operation: .networkServices)
    await manager.refreshEnabledConfiguration()

    #expect(manager.isSystemProxyEnabled)
    #expect(manager.operationState == .recoveryRequired)
    #expect(manager.lastFailure?.stage == .helperCommunication)
  }

  @Test
  func `every apply-stage failure restores the complete snapshot`() throws {
    let cases: [(FakeSystemProxyClient.Operation, SystemProxyFailure.Stage)] = [
      (.setWebProxy, .setWebProxy),
      (.setWebProxyState, .enableWebProxy),
      (.setSecureWebProxy, .setSecureWebProxy),
      (.setSecureWebProxyState, .enableSecureWebProxy),
      (.setBypassDomains, .setBypassDomains),
    ]

    for (operation, expectedStage) in cases {
      let initial = Self.serviceStates(["Wi-Fi", "Thunderbolt Bridge"])
      let client = FakeSystemProxyClient(states: initial)
      client.failure = .init(operation: operation, service: "Wi-Fi")
      let ownershipStore = InMemorySystemProxyOwnershipStore()

      let result = Self.enable(client: client, ownershipStore: ownershipStore)

      let failure = try #require(result.failure)
      #expect(failure.stage == expectedStage)
      #expect(failure.service == "Wi-Fi")
      expectNoDifference(client.states, initial)
      #expect(ownershipStore.record == nil)
    }
  }

  @Test
  func `secure proxy failure restores the first service snapshot`() throws {
    let initial = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: initial)
    client.failure = .init(operation: .setSecureWebProxy, service: "Wi-Fi")
    let ownershipStore = InMemorySystemProxyOwnershipStore()

    let result = SystemProxyTransaction.enable(
      client: client,
      ownershipStore: ownershipStore,
      host: "192.168.20.7",
      port: 9090,
      bypassDomains: ["localhost", "apple.com"],
      appPID: 42,
    )

    let failure = try #require(result.failure)
    #expect(failure.stage == .setSecureWebProxy)
    #expect(failure.service == "Wi-Fi")
    #expect(failure.recoveryFailures.isEmpty)
    expectNoDifference(client.states, initial)
    #expect(ownershipStore.record == nil)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  func `later service failure restores every earlier service`() throws {
    let initial = Self.serviceStates(["Wi-Fi", "Thunderbolt Bridge"])
    let client = FakeSystemProxyClient(states: initial)
    client.failure = .init(operation: .setBypassDomains, service: "Thunderbolt Bridge")
    let ownershipStore = InMemorySystemProxyOwnershipStore()

    let result = SystemProxyTransaction.enable(
      client: client,
      ownershipStore: ownershipStore,
      host: "10.0.0.12",
      port: 9090,
      bypassDomains: ["localhost"],
      appPID: 42,
    )

    let failure = try #require(result.failure)
    #expect(failure.stage == .setBypassDomains)
    #expect(failure.service == "Thunderbolt Bridge")
    expectNoDifference(client.states, initial)
    #expect(ownershipStore.record == nil)
  }

  @Test
  func `re-enable snapshots and configures services added after ownership began`() throws {
    let original = Self.serviceStates(["Wi-Fi", "USB Ethernet"])
    let existingRecord = try Self.ownershipRecord(for: ["Wi-Fi": #require(original["Wi-Fi"])])
    let client = FakeSystemProxyClient(states: original, isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: existingRecord)

    let enabledRecord = try Self.enable(client: client, ownershipStore: ownershipStore).get()

    #expect(Set(enabledRecord.services.map(\.service)) == Set(original.keys))
    #expect(client.states.values.allSatisfy { $0.web.host == "192.168.20.7" })
    #expect(client.states.values.allSatisfy { $0.secureWeb.host == "192.168.20.7" })

    try SystemProxyTransaction.disable(client: client, ownershipStore: ownershipStore).get()
    expectNoDifference(client.states, original)
  }

  @Test
  func `re-enable keeps the bypass list owned by the active transaction`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let lensState = try FakeSystemProxyClient.ServiceState(
      service: "Wi-Fi",
      web: .init(isEnabled: true, host: record.host, port: record.port),
      secureWeb: .init(isEnabled: true, host: record.host, port: record.port),
      bypassDomains: #require(record.ownedBypassDomains),
    )
    let client = FakeSystemProxyClient(states: [lensState.service: lensState], isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    let enabledRecord = try SystemProxyTransaction.enable(
      client: client,
      ownershipStore: ownershipStore,
      host: record.host,
      port: record.port,
      bypassDomains: ["localhost", "new-default.example.com"],
      appPID: 42,
    ).get()

    #expect(enabledRecord.ownedBypassDomains == record.ownedBypassDomains)
    #expect(client.states["Wi-Fi"]?.bypassDomains == record.ownedBypassDomains)
    try SystemProxyTransaction.disable(client: client, ownershipStore: ownershipStore).get()
    expectNoDifference(client.states, original)
  }

  @Test
  func `re-enable does not snapshot a renamed Lens-owned service as its original`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let renamed = try FakeSystemProxyClient.ServiceState(
      service: "Office Wi-Fi",
      web: .init(isEnabled: true, host: record.host, port: record.port),
      secureWeb: .init(isEnabled: true, host: record.host, port: record.port),
      bypassDomains: #require(record.ownedBypassDomains),
    )
    let client = FakeSystemProxyClient(states: [renamed.service: renamed], isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    let enabledRecord = try Self.enable(client: client, ownershipStore: ownershipStore).get()
    #expect(enabledRecord.services.map(\.service) == ["Wi-Fi"])

    let result = SystemProxyTransaction.disable(client: client, ownershipStore: ownershipStore)
    #expect(result.failure?.recoveryFailures.first?.operation == "restoreProxyBypassDomains")
    #expect(client.states[renamed.service]?.web.isEnabled == false)
    #expect(client.states[renamed.service]?.secureWeb.isEnabled == false)
    #expect(ownershipStore.record == enabledRecord)
  }

  @Test
  func `re-enable fails closed when a renamed service has mixed ownership`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let mixedState = try FakeSystemProxyClient.ServiceState(
      service: "Office Wi-Fi",
      web: .init(isEnabled: true, host: record.host, port: record.port),
      secureWeb: .init(isEnabled: true, host: "corporate.proxy", port: 8080),
      bypassDomains: #require(record.ownedBypassDomains),
    )
    let client = FakeSystemProxyClient(states: [mixedState.service: mixedState])
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    let failure = try #require(Self.enable(client: client, ownershipStore: ownershipStore).failure)

    #expect(failure.stage == .snapshot)
    expectNoDifference(client.states, [mixedState.service: mixedState])
    #expect(ownershipStore.record == record)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  @MainActor
  func `CA restart moves system proxy ownership to the new listener endpoint`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
    )
    let appState = AppState(systemProxyManager: manager)

    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()
    try await appState.reconfigureSystemProxyAfterRestart(
      wasEnabled: true,
      endpoint: ProxyEndpoint(host: "127.0.0.1", port: 9093),
    )

    #expect(manager.operationState == .enabled(host: "127.0.0.1", port: 9093))
    #expect(client.states.values.allSatisfy { $0.web.host == "127.0.0.1" && $0.web.port == 9093 })
    #expect(client.states.values.allSatisfy { $0.secureWeb.host == "127.0.0.1" && $0.secureWeb.port == 9093 })
    #expect(ownershipStore.record?.port == 9093)
  }

  @Test
  @MainActor
  func `CA restart reconfiguration uses the latest advertised endpoint`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 9090))
    let localIPAddress = MutableIPAddress("192.168.20.2")
    var servers = [server]
    let coordinator = ProxyCoordinator(
      advertisedHostProvider: { _ in localIPAddress.value },
      proxyServerFactory: { _, _, _, _, _ in servers.removeFirst() },
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let restartEndpoint = try await appState.startProxy()
    try await manager.autoEnableSystemProxy(
      host: restartEndpoint.host,
      port: restartEndpoint.port,
    ).get()

    localIPAddress.value = "10.0.0.9"
    coordinator.refreshAdvertisedEndpoint()
    try await appState.reconfigureSystemProxyAfterRestart(
      wasEnabled: true,
      endpoint: restartEndpoint,
    )

    #expect(manager.operationState == .enabled(host: "10.0.0.9", port: 9090))
    #expect(client.states.values.allSatisfy { $0.web.host == "10.0.0.9" })
    #expect(client.states.values.allSatisfy { $0.secureWeb.host == "10.0.0.9" })
  }

  @Test
  @MainActor
  func `settings restart keeps old listener when system proxy restore fails`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let endpoint = try await appState.startProxy()
    try await manager.autoEnableSystemProxy(host: endpoint.host, port: endpoint.port).get()
    client.failure = .init(operation: .restoreProxyConfiguration, service: "Wi-Fi")

    await #expect(throws: (any Error).self) {
      try await appState.restartProxyWithCurrentConfiguration()
    }

    #expect(appState.isProxyRunning)
    #expect(server.stopCount == 0)
    #expect(coordinator.effectiveEndpoint == endpoint)
    #expect(manager.operationState == .recoveryRequired)
  }

  @Test
  @MainActor
  func `settings restart leaves system proxy restored when listener start fails`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let oldServer = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let failedServer = FakeProxyServer(
      boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9091),
      startError: CARotationTestError.restart,
    )
    var servers = [oldServer, failedServer]
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in servers.removeFirst() })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let endpoint = try await appState.startProxy()
    try await manager.autoEnableSystemProxy(host: endpoint.host, port: endpoint.port).get()

    await #expect(throws: (any Error).self) {
      try await appState.restartProxyWithCurrentConfiguration()
    }

    #expect(!appState.isProxyRunning)
    #expect(manager.operationState == .disabled)
    expectNoDifference(client.states, original)
  }

  @Test
  @MainActor
  func `settings restart succeeds on the new listener when system proxy re-enable fails`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let oldServer = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let newServer = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9091))
    var servers = [oldServer, newServer]
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in servers.removeFirst() })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let endpoint = try await appState.startProxy()
    try await manager.autoEnableSystemProxy(host: endpoint.host, port: endpoint.port).get()
    client.failure = .init(operation: .startWatchingProcess)

    try await appState.restartProxyWithCurrentConfiguration()

    #expect(appState.isProxyRunning)
    #expect(coordinator.effectiveEndpoint?.port == 9091)
    #expect(manager.operationState == .disabled)
    expectNoDifference(client.states, original)
  }

  @Test
  @MainActor
  func `proxy lifecycle gate keeps stop behind system proxy enable`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(
      proxyServerFactory: { _, _, _, _, _ in server }
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)

    client.suspendNextWebProxySet()
    let start = Task { try await appState.startProxy(enableSystemProxy: true) }
    await Self.waitUntil { manager.operationState == .enabling }
    let stop = Task { try await appState.stopProxy(disableSystemProxy: true) }
    await Task.yield()

    #expect(server.stopCount == 0)
    client.resumeWebProxySet()
    _ = try await start.value
    try await stop.value

    #expect(server.stopCount == 1)
    #expect(manager.operationState == .disabled)
  }

  @Test
  @MainActor
  func `proxy start stops listener and throws when system proxy enable fails`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    client.failure = .init(operation: .startWatchingProcess)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)

    await #expect(throws: SystemProxyFailure.self) {
      try await appState.startProxy(enableSystemProxy: true)
    }

    #expect(server.stopCount == 1)
    #expect(!appState.isProxyRunning)
    #expect(manager.operationState == .disabled)
  }

  @Test
  @MainActor
  func `proxy start keeps listener alive when system proxy recovery fails`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    client.failures = [
      .init(operation: .setSecureWebProxy, service: "Wi-Fi"),
      .init(operation: .restoreProxyConfiguration, service: "Wi-Fi"),
      .init(operation: .restoreProxyConfiguration, service: "Wi-Fi"),
    ]
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)

    await #expect(throws: SystemProxyFailure.self) {
      try await appState.startProxy(enableSystemProxy: true)
    }

    #expect(server.stopCount == 0)
    #expect(appState.isProxyRunning)
    #expect(manager.requiresRecovery)
  }

  @Test
  @MainActor
  func `proxy start preserves running state when listener teardown fails`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    client.failure = .init(operation: .startWatchingProcess)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(
      boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090),
      stopError: CARotationTestError.restart,
    )
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)

    await #expect(throws: ProxyCoordinatorError.self) {
      try await appState.startProxy(enableSystemProxy: true)
    }

    #expect(server.stopCount == 1)
    #expect(appState.isProxyRunning)
    #expect(coordinator.effectiveEndpoint?.port == 9090)
  }

  @Test
  @MainActor
  func `explicit stop keeps listener alive when system proxy cleanup fails`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let endpoint = try await appState.startProxy()
    try await manager.autoEnableSystemProxy(host: endpoint.host, port: endpoint.port).get()
    client.failure = .init(operation: .restoreProxyConfiguration, service: "Wi-Fi")

    await #expect(throws: SystemProxyFailure.self) {
      try await appState.stopProxy(disableSystemProxy: true)
    }

    #expect(server.stopCount == 0)
    #expect(appState.isProxyRunning)
    #expect(manager.requiresRecovery)
  }

  @Test
  @MainActor
  func `local-only listener stops while another process owns the system proxy`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    var foreignRecord = Self.ownershipRecord(for: original)
    foreignRecord.appPID = getpid()
    foreignRecord.appLaunchTime = 123
    let manager = SystemProxyManager(
      clientFactory: { FakeSystemProxyClient(states: original) },
      ownershipStore: InMemorySystemProxyOwnershipStore(record: foreignRecord),
      initialHelperStatus: .installed,
      appPID: Int32.max,
      processLaunchTime: { $0 == getpid() ? 123 : nil },
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    _ = try await appState.startProxy()

    try await appState.stopProxy(disableSystemProxy: true)

    #expect(server.stopCount == 1)
    #expect(!appState.isProxyRunning)
    expectNoDifference(manager.lastFailure?.stage, .liveOwner)
  }

  @Test
  @MainActor
  func `proxy start fails when runtime access is unavailable`() async {
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(
      canStartProxy: { false },
      coordinator: coordinator,
    )

    await #expect(throws: ProxyRuntimeAccessError.self) {
      try await appState.startProxy()
    }
    #expect(server.startCount == 0)
    #expect(!appState.isProxyRunning)
  }

  @Test
  @MainActor
  func `proxy start cleans up when runtime access disappears while starting`() async {
    let allowsProxyRuntime = Mutex(true)
    let server = FakeProxyServer(
      boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090),
      suspendsStart: true,
    )
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(
      canStartProxy: { allowsProxyRuntime.withLock { $0 } },
      coordinator: coordinator,
    )

    let start = Task { try await appState.startProxy() }
    await Self.waitUntil { server.startCount == 1 }
    allowsProxyRuntime.withLock { $0 = false }
    server.resumeStart()

    await #expect(throws: ProxyRuntimeAccessError.self) {
      try await start.value
    }
    #expect(server.stopCount == 1)
    #expect(!appState.isProxyRunning)
  }

  @Test
  @MainActor
  func `capture resumes before system proxy begins routing traffic`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(
      proxyServerFactory: { _, _, _, _, _ in server }
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    coordinator.trafficStore.setPaused(true)

    client.suspendNextWebProxySet()
    let start = Task {
      try await appState.startProxy(
        enableSystemProxy: true,
        resumesCapture: true,
      )
    }
    await Self.waitUntil { manager.operationState == .enabling }

    #expect(coordinator.trafficStore.isPaused == false)

    client.resumeWebProxySet()
    _ = try await start.value
  }

  @Test
  @MainActor
  func `proxy lifecycle gate skips a cancelled waiter`() async throws {
    let gate = ProxyLifecycleGate()
    let blocker = HelperPreparationGate()
    var waiterExecuted = false
    let holder = Task {
      try await gate.withLock { await blocker.prepare() }
    }
    await Self.waitUntil { blocker.calls == 1 }
    let waiter = Task {
      try await gate.withLock { waiterExecuted = true }
    }
    await Task.yield()
    waiter.cancel()
    blocker.resume()
    try await holder.value

    do {
      try await waiter.value
      Issue.record("Expected the cancelled lifecycle waiter to throw")
    } catch is CancellationError {
    }
    #expect(!waiterExecuted)
  }

  @Test
  @MainActor
  func `network endpoint refresh waits for the initial system proxy enable`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 9090))
    let localIPAddress = MutableIPAddress("192.168.20.2")
    var servers = [server]
    let coordinator = ProxyCoordinator(
      advertisedHostProvider: { _ in localIPAddress.value },
      proxyServerFactory: { _, _, _, _, _ in servers.removeFirst() },
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let initialEndpoint = try await appState.startProxy()

    client.suspendNextWebProxySet()
    let initialEnable = Task {
      await manager.autoEnableSystemProxy(host: initialEndpoint.host, port: initialEndpoint.port)
    }
    await Self.waitUntil { manager.operationState == .enabling }
    localIPAddress.value = "10.0.0.4"
    appState.networkMonitor.pathDidChange?()
    client.resumeWebProxySet()
    try await initialEnable.value.get()
    await Self.waitUntil { manager.operationState == .enabled(host: "10.0.0.4", port: 9090) }

    #expect(client.states.values.allSatisfy { $0.web.host == "10.0.0.4" })
    #expect(client.states.values.allSatisfy { $0.secureWeb.host == "10.0.0.4" })
  }

  @Test
  @MainActor
  func `network endpoint refresh retries the latest address after a failed rebind`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 9090))
    let localIPAddress = MutableIPAddress("192.168.20.2")
    var servers = [server]
    let coordinator = ProxyCoordinator(
      advertisedHostProvider: { _ in localIPAddress.value },
      proxyServerFactory: { _, _, _, _, _ in servers.removeFirst() },
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let initialEndpoint = try await appState.startProxy()
    try await manager.autoEnableSystemProxy(
      host: initialEndpoint.host,
      port: initialEndpoint.port,
    ).get()

    client.suspendNextWatcherStart()
    client.failure = .init(operation: .startWatchingProcess)
    localIPAddress.value = "10.0.0.2"
    appState.networkMonitor.pathDidChange?()
    await Self.waitUntil { manager.operationState == .enabling }
    localIPAddress.value = "10.0.0.3"
    appState.networkMonitor.pathDidChange?()
    client.resumeWatcherStart()
    await Self.waitUntil { manager.operationState == .enabled(host: "10.0.0.3", port: 9090) }

    #expect(manager.operationState == .enabled(host: "10.0.0.3", port: 9090))
    #expect(manager.lastFailure == nil)
    #expect(client.states.values.allSatisfy { $0.web.host == "10.0.0.3" })
    #expect(client.states.values.allSatisfy { $0.secureWeb.host == "10.0.0.3" })
  }

  @Test
  @MainActor
  func `network endpoint refresh survives a callback after a failed rebind`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 9090))
    let localIPAddress = MutableIPAddress("192.168.20.2")
    var servers = [server]
    let coordinator = ProxyCoordinator(
      advertisedHostProvider: { _ in localIPAddress.value },
      proxyServerFactory: { _, _, _, _, _ in servers.removeFirst() },
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let initialEndpoint = try await appState.startProxy()
    try await manager.autoEnableSystemProxy(
      host: initialEndpoint.host,
      port: initialEndpoint.port,
    ).get()

    client.failure = .init(operation: .startWatchingProcess)
    localIPAddress.value = "10.0.0.2"
    appState.networkMonitor.pathDidChange?()
    await Self.waitUntil { manager.operationState == .disabled }

    #expect(manager.wantsSystemProxyEnabled)
    localIPAddress.value = "10.0.0.3"
    appState.networkMonitor.pathDidChange?()
    await Self.waitUntil { manager.operationState == .enabled(host: "10.0.0.3", port: 9090) }

    #expect(client.states.values.allSatisfy { $0.web.host == "10.0.0.3" })
    #expect(client.states.values.allSatisfy { $0.secureWeb.host == "10.0.0.3" })
  }

  @Test
  @MainActor
  func `network endpoint rebind holds the lifecycle gate ahead of CA stop`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 9090))
    let localIPAddress = MutableIPAddress("192.168.20.2")
    var servers = [server]
    let coordinator = ProxyCoordinator(
      advertisedHostProvider: { _ in localIPAddress.value },
      proxyServerFactory: { _, _, _, _, _ in servers.removeFirst() },
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    try await appState.startProxy()
    try await appState.enableSystemProxy().get()

    client.suspendNextWatcherStart()
    localIPAddress.value = "10.0.0.8"
    appState.networkMonitor.pathDidChange?()
    await Self.waitUntil { manager.operationState == .enabling }
    let rotationStop = Task { try await appState.stopProxyForCARotation() }
    await Task.yield()

    #expect(server.stopCount == 0)
    client.resumeWatcherStart()
    try await rotationStop.value

    #expect(server.stopCount == 1)
    #expect(manager.operationState == .enabled(host: "10.0.0.8", port: 9090))
  }

  @Test
  @MainActor
  func `explicit proxy stop clears enable intent after a clean enable failure`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    client.failure = .init(operation: .startWatchingProcess)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(
      proxyServerFactory: { _, _, _, _, _ in server }
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    try await appState.startProxy()

    #expect(await (appState.enableSystemProxy()).failure != nil)
    #expect(manager.operationState == .disabled)
    #expect(manager.shouldPreserveEnablement)
    #expect(manager.shouldAttemptCleanup == false)

    try await appState.stopProxy(disableSystemProxy: true)

    #expect(manager.wantsSystemProxyEnabled == false)
    #expect(manager.shouldPreserveEnablement == false)
    #expect(server.stopCount == 1)
  }

  @Test
  @MainActor
  func `wake refresh cannot restore intent after an explicit disable`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(
      boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090),
      suspendsStart: true,
    )
    let coordinator = ProxyCoordinator(
      proxyServerFactory: { _, _, _, _, _ in server }
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let start = Task { try await appState.startProxy() }
    await Self.waitUntil { server.startCount == 1 }
    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()

    let wakeRefresh = Task { await manager.refreshEndpointAfterWake?() }
    await Task.yield()
    try await manager.disableSystemProxy().get()
    server.resumeStart()
    _ = try await start.value
    await wakeRefresh.value

    #expect(manager.operationState == .disabled)
    #expect(manager.wantsSystemProxyEnabled == false)
    expectNoDifference(client.states, original)
  }

  @Test
  @MainActor
  func `wake refresh resolves the latest advertised endpoint`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 9090))
    let localIPAddress = MutableIPAddress("192.168.20.2")
    let coordinator = ProxyCoordinator(
      advertisedHostProvider: { _ in localIPAddress.value },
      proxyServerFactory: { _, _, _, _, _ in server },
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let initialEndpoint = try await appState.startProxy()
    try await manager.autoEnableSystemProxy(host: initialEndpoint.host, port: initialEndpoint.port).get()

    localIPAddress.value = "10.0.0.9"
    await manager.refreshEndpointAfterWake?()

    #expect(manager.operationState == .enabled(host: "10.0.0.9", port: 9090))
    #expect(client.states.values.allSatisfy { $0.web.host == "10.0.0.9" })
    #expect(client.states.values.allSatisfy { $0.secureWeb.host == "10.0.0.9" })
  }

  @Test
  @MainActor
  func `CA rotation decision carries pending enable intent to the restarted listener`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    client.failure = .init(operation: .startWatchingProcess)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let oldServer = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let freshServer = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9091))
    var servers = [oldServer, freshServer]
    let coordinator = ProxyCoordinator(
      proxyServerFactory: { _, _, _, _, _ in servers.removeFirst() }
    )
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    try await appState.startProxy()
    #expect(await (appState.enableSystemProxy()).failure != nil)

    let shouldReconfigure = appState.shouldReconfigureSystemProxyAfterCARotation
    try await appState.stopProxyForCARotation()
    let restartedEndpoint = try await appState.startProxy()
    try await appState.reconfigureSystemProxyAfterRestart(
      wasEnabled: shouldReconfigure,
      endpoint: restartedEndpoint,
    )

    #expect(shouldReconfigure)
    #expect(manager.operationState == .enabled(host: "127.0.0.1", port: 9091))
    #expect(client.states.values.allSatisfy { $0.web.port == 9091 && $0.secureWeb.port == 9091 })
  }

  @Test
  @MainActor
  func `CA restart reconfiguration cannot revive canceled helper intent`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    client.failure = .init(operation: .startWatchingProcess)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let appState = AppState(systemProxyManager: manager)
    #expect(await (manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)).failure != nil)
    let staleRotationDecision = manager.shouldPreserveEnablement

    manager.cancelEnableIntent()
    try await appState.reconfigureSystemProxyAfterRestart(
      wasEnabled: staleRotationDecision,
      endpoint: ProxyEndpoint(host: "127.0.0.1", port: 9091),
    )

    #expect(staleRotationDecision)
    #expect(manager.operationState == .disabled)
    #expect(manager.wantsSystemProxyEnabled == false)
    expectNoDifference(client.states, original)
  }

  @Test
  @MainActor
  func `CA restart failure reports a failed system proxy cleanup`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )
    let appState = AppState(systemProxyManager: manager)
    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()
    client.failures = [
      .init(operation: .networkServices, service: nil),
      .init(operation: .restoreProxyConfiguration, service: "Wi-Fi"),
    ]

    let error = await appState.resolveCARotationRestartFailure(
      CARotationTestError.restart,
      wasSystemProxyEnabled: true,
    )

    guard case let .proxyRestartCleanupFailed(_, cleanup) = error else {
      Issue.record("Expected the cleanup failure to be preserved")
      return
    }
    #expect(cleanup is SystemProxyFailure)
    #expect(manager.operationState == .recoveryRequired)
  }

  @Test
  func `watcher failure rolls back the complete transaction`() throws {
    let initial = Self.serviceStates(["Wi-Fi", "USB 10/100/1000 LAN"])
    let client = FakeSystemProxyClient(states: initial)
    client.failure = .init(operation: .startWatchingProcess)
    let ownershipStore = InMemorySystemProxyOwnershipStore()

    let result = SystemProxyTransaction.enable(
      client: client,
      ownershipStore: ownershipStore,
      host: "172.16.1.3",
      port: 9090,
      bypassDomains: ["localhost"],
      appPID: 42,
    )

    let failure = try #require(result.failure)
    #expect(failure.stage == .startProcessWatcher)
    expectNoDifference(client.states, initial)
    #expect(ownershipStore.record == nil)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  func `rollback failure keeps crash watcher and ownership armed`() throws {
    let initial = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: initial)
    client.failures = [
      .init(operation: .setBypassDomains, service: "Wi-Fi"),
      .init(operation: .restoreProxyConfiguration, service: "Wi-Fi"),
    ]
    let ownershipStore = InMemorySystemProxyOwnershipStore()

    let result = Self.enable(client: client, ownershipStore: ownershipStore)

    let failure = try #require(result.failure)
    #expect(failure.stage == .setBypassDomains)
    #expect(failure.requiresRecovery)
    #expect(failure.recoveryFailures.count == 1)
    #expect(client.isWatchingProcess)
    #expect(ownershipStore.record != nil)
  }

  @Test
  func `durable LAN ownership restores settings after relaunch`() throws {
    let original = Self.serviceStates(["Wi-Fi", "iPhone USB"])
    let record = SystemProxyOwnershipRecord(
      host: "192.168.55.41",
      port: 9090,
      appPID: 99,
      services: original.values.sorted { $0.service < $1.service }.map(\.snapshot),
      ownedBypassDomains: ["localhost", "apple.com"],
    )
    let lensState = Dictionary(uniqueKeysWithValues: original.map { service, _ in
      (service, FakeSystemProxyClient.ServiceState(
        service: service,
        web: .init(isEnabled: true, host: record.host, port: record.port),
        secureWeb: .init(isEnabled: true, host: record.host, port: record.port),
        bypassDomains: ["localhost", "apple.com"],
      ))
    })
    let client = FakeSystemProxyClient(states: lensState, isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    let result = SystemProxyTransaction.recoverOwnedProxy(
      client: client,
      ownershipStore: ownershipStore,
    )

    #expect(try result.get())
    expectNoDifference(client.states, original)
    #expect(ownershipStore.record == nil)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  func `recovery preserves proxy settings changed after Lens lost ownership`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let current = [
      "Wi-Fi": FakeSystemProxyClient.ServiceState(
        service: "Wi-Fi",
        web: .init(isEnabled: true, host: "new-proxy.example.com", port: 8181),
        secureWeb: .init(isEnabled: false, host: "new-secure.example.com", port: 8443),
        bypassDomains: ["new.example.com"],
      )
    ]
    let client = FakeSystemProxyClient(states: current, isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    #expect(try SystemProxyTransaction.recoverOwnedProxy(client: client, ownershipStore: ownershipStore).get())
    expectNoDifference(client.states, current)
    #expect(ownershipStore.record == nil)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  func `recovery restores endpoints disabled by the crash watcher`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let disabledLensState = try [
      "Wi-Fi": FakeSystemProxyClient.ServiceState(
        service: "Wi-Fi",
        web: .init(isEnabled: false, host: record.host, port: record.port),
        secureWeb: .init(isEnabled: false, host: record.host, port: record.port),
        bypassDomains: #require(record.ownedBypassDomains),
      )
    ]
    let client = FakeSystemProxyClient(states: disabledLensState)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    #expect(try SystemProxyTransaction.recoverOwnedProxy(client: client, ownershipStore: ownershipStore).get())
    expectNoDifference(client.states, original)
    #expect(ownershipStore.record == nil)
  }

  @Test
  func `recovery restores an independently owned bypass list`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let externalWeb = SystemProxyEndpointSnapshot(isEnabled: true, host: "proxy.example.com", port: 8181)
    let externalSecure = SystemProxyEndpointSnapshot(isEnabled: false, host: "secure.example.com", port: 8443)
    let current = try [
      "Wi-Fi": FakeSystemProxyClient.ServiceState(
        service: "Wi-Fi",
        web: externalWeb,
        secureWeb: externalSecure,
        bypassDomains: #require(record.ownedBypassDomains),
      )
    ]
    let client = FakeSystemProxyClient(states: current)

    #expect(try SystemProxyTransaction.recoverOwnedProxy(
      client: client,
      ownershipStore: InMemorySystemProxyOwnershipStore(record: record),
    ).get())
    #expect(client.states["Wi-Fi"]?.web == externalWeb)
    #expect(client.states["Wi-Fi"]?.secureWeb == externalSecure)
    #expect(client.states["Wi-Fi"]?.bypassDomains == original["Wi-Fi"]?.bypassDomains)
  }

  @Test
  func `recovery restores only endpoint settings still owned by Lens`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let externalWeb = SystemProxyEndpointSnapshot(
      isEnabled: true,
      host: "new-proxy.example.com",
      port: 8181,
      isAuthenticated: true,
    )
    let current = [
      "Wi-Fi": FakeSystemProxyClient.ServiceState(
        service: "Wi-Fi",
        web: externalWeb,
        secureWeb: .init(isEnabled: true, host: record.host, port: record.port),
        bypassDomains: ["localhost"],
      )
    ]
    let client = FakeSystemProxyClient(states: current, isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    #expect(try SystemProxyTransaction.recoverOwnedProxy(client: client, ownershipStore: ownershipStore).get())
    #expect(client.states["Wi-Fi"]?.web == externalWeb)
    #expect(client.states["Wi-Fi"]?.secureWeb == original["Wi-Fi"]?.secureWeb)
    #expect(client.states["Wi-Fi"]?.bypassDomains == ["localhost"])
    #expect(ownershipStore.record == nil)
  }

  @Test
  func `recovery disables Lens endpoints on a renamed service`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let renamed = FakeSystemProxyClient.ServiceState(
      service: "Office Wi-Fi",
      web: .init(isEnabled: true, host: record.host, port: record.port),
      secureWeb: .init(isEnabled: true, host: record.host, port: record.port),
      bypassDomains: ["localhost"],
    )
    let client = FakeSystemProxyClient(states: [renamed.service: renamed], isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    #expect(try SystemProxyTransaction.recoverOwnedProxy(client: client, ownershipStore: ownershipStore).get())
    #expect(client.states[renamed.service]?.web.isEnabled == false)
    #expect(client.states[renamed.service]?.secureWeb.isEnabled == false)
    #expect(client.states[renamed.service]?.web.host == record.host)
    #expect(ownershipStore.record == nil)
  }

  @Test
  func `renamed service retains ownership until its bypass domains can be restored`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let renamed = try FakeSystemProxyClient.ServiceState(
      service: "Office Wi-Fi",
      web: .init(isEnabled: true, host: record.host, port: record.port),
      secureWeb: .init(isEnabled: true, host: record.host, port: record.port),
      bypassDomains: #require(record.ownedBypassDomains),
    )
    let client = FakeSystemProxyClient(states: [renamed.service: renamed], isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    let result = SystemProxyTransaction.recoverOwnedProxy(client: client, ownershipStore: ownershipStore)

    #expect(result.failure?.recoveryFailures.first?.operation == "restoreProxyBypassDomains")
    #expect(client.states[renamed.service]?.web.isEnabled == false)
    #expect(client.states[renamed.service]?.secureWeb.isEnabled == false)
    #expect(client.states[renamed.service]?.bypassDomains == record.ownedBypassDomains)
    #expect(ownershipStore.record == record)
    #expect(client.isWatchingProcess)
  }

  @Test
  func `marker-only shutdown cleanup preserves proxies Lens does not own`() throws {
    let initial = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: initial, isWatchingProcess: false)

    let result = SystemProxyTransaction.recoverOwnedProxy(
      client: client,
      ownershipStore: InMemorySystemProxyOwnershipStore(),
    )

    #expect(try result.get() == false)
    expectNoDifference(client.states, initial)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  @MainActor
  func `durable ownership requests cleanup before startup recovery updates state`() {
    let record = Self.ownershipRecord(for: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { FakeSystemProxyClient(states: [:]) },
      ownershipStore: InMemorySystemProxyOwnershipStore(record: record),
      initialHelperStatus: .installed,
    )

    #expect(manager.operationState == .disabled)
    #expect(manager.shouldAttemptCleanup)
  }

  @Test
  func `empty disabled endpoints are restored atomically`() throws {
    let original = [
      "Wi-Fi": FakeSystemProxyClient.ServiceState(
        service: "Wi-Fi",
        web: .init(isEnabled: false, host: "", port: 0),
        secureWeb: .init(isEnabled: false, host: "", port: 0),
        bypassDomains: [],
      )
    ]
    let record = Self.ownershipRecord(for: original)
    let current = [
      "Wi-Fi": FakeSystemProxyClient.ServiceState(
        service: "Wi-Fi",
        web: .init(isEnabled: true, host: record.host, port: record.port),
        secureWeb: .init(isEnabled: true, host: record.host, port: record.port),
        bypassDomains: ["localhost", "apple.com"],
      )
    ]
    let client = FakeSystemProxyClient(states: current, isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    let result = SystemProxyTransaction.recoverOwnedProxy(
      client: client,
      ownershipStore: ownershipStore,
    )

    #expect(try result.get())
    expectNoDifference(client.states, original)
    #expect(ownershipStore.record == nil)
  }

  @Test
  func `disabled remembered endpoint is restored atomically`() throws {
    let original = [
      "Wi-Fi": FakeSystemProxyClient.ServiceState(
        service: "Wi-Fi",
        web: .init(isEnabled: false, host: "corporate.example.com", port: 8080),
        secureWeb: .init(isEnabled: true, host: "secure.example.com", port: 8443),
        bypassDomains: [],
      )
    ]
    let record = Self.ownershipRecord(for: original)
    let current = [
      "Wi-Fi": FakeSystemProxyClient.ServiceState(
        service: "Wi-Fi",
        web: .init(isEnabled: true, host: record.host, port: record.port),
        secureWeb: .init(isEnabled: true, host: record.host, port: record.port),
        bypassDomains: [],
      )
    ]
    let client = FakeSystemProxyClient(states: current, isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    let result = SystemProxyTransaction.recoverOwnedProxy(
      client: client,
      ownershipStore: ownershipStore,
    )

    #expect(try result.get())
    expectNoDifference(client.states, original)
    #expect(ownershipStore.record == nil)
  }

  @Test
  func `restore skips services that are no longer present`() throws {
    let original = Self.serviceStates(["Wi-Fi", "USB Ethernet"])
    let record = Self.ownershipRecord(for: original)
    let current = try ["Wi-Fi": #require(original["Wi-Fi"])]
    let client = FakeSystemProxyClient(states: current, isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    let result = SystemProxyTransaction.recoverOwnedProxy(
      client: client,
      ownershipStore: ownershipStore,
    )

    #expect(try result.get())
    expectNoDifference(client.states, current)
    #expect(ownershipStore.record == nil)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  @MainActor
  func `helper uninstall preparation cancels enable intent and skips XPC when Lens owns no proxy`() async throws {
    let manager = SystemProxyManager(
      clientFactory: { throw SystemProxyClientCallError(message: "Unavailable") },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )

    #expect(await (manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)).failure != nil)
    #expect(manager.wantsSystemProxyEnabled)
    try manager.restoreOwnedProxyBeforeHelperUninstall()
    #expect(manager.wantsSystemProxyEnabled == false)
  }

  @Test
  @MainActor
  func `responsive registered helper reconciles stale approval and detects lost health`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    var registrationCount = 0
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .requiresApproval,
      manualHelperPlistExists: { false },
      registerHelperService: { _ in registrationCount += 1 },
    )

    await manager.refreshHelperStatusDetectingManualLoad()
    manager.refreshHelperStatus()
    expectNoDifference(manager.helperStatus, .installed)
    #expect(manager.isHelperAvailable)
    try await manager.prepareHelper()
    expectNoDifference(registrationCount, 0)
    expectNoDifference(client.states, original)

    client.failure = .init(operation: .healthCheck)
    await manager.refreshHelperStatusDetectingManualLoad()
    expectNoDifference(manager.helperStatus, .requiresApproval)
    #expect(!manager.isHelperAvailable)

    client.failure = nil
    try await manager.prepareHelper()
    expectNoDifference(manager.helperStatus, .installed)
    expectNoDifference(registrationCount, 0)
  }

  @Test
  @MainActor
  func `unreachable registered helper still requires approval`() async {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    client.failure = .init(operation: .healthCheck)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .requiresApproval,
      manualHelperPlistExists: { false },
    )

    await manager.refreshHelperStatusDetectingManualLoad()
    expectNoDifference(manager.helperStatus, .requiresApproval)
    #expect(!manager.isHelperAvailable)
  }

  @Test
  @MainActor
  func `a late helper probe cannot revive an uninstalled helper`() async throws {
    let factory = BlockingClientFactory(client: FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"])))
    let manager = SystemProxyManager(
      clientFactory: { factory.makeClient() },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .requiresApproval,
      manualHelperPlistExists: { false },
      unregisterHelperService: {
      },
    )
    let refresh = Task { await manager.refreshHelperStatusDetectingManualLoad() }
    await factory.waitUntilBlocked()
    try manager.uninstallHelper()
    factory.resume()
    await refresh.value

    expectNoDifference(manager.helperStatus, .notInstalled)
    #expect(!manager.isHelperAvailable)
  }

  @Test
  @MainActor
  func `registered helper lock contention preserves last verified health`() async throws {
    let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent("lens-approval-\(UUID().uuidString).lock")
    defer { try? FileManager.default.removeItem(at: lockURL) }
    let operationLock = SystemProxyCrossProcessLock(fileURL: lockURL)
    let manager = SystemProxyManager(
      clientFactory: { FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"])) },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .requiresApproval,
      manualHelperPlistExists: { false },
      registerHelperService: { _ in Issue.record("Lock contention must not cause registration") },
      operationTimeout: 0.05,
      operationLock: operationLock,
    )
    try await manager.prepareHelper()
    let acquired = try operationLock.acquire(while: { true })
    let lease = try #require(acquired)
    defer { lease.release() }

    await manager.refreshHelperStatusDetectingManualLoad()
    expectNoDifference(manager.helperStatus, .installed)
    #expect(manager.isHelperAvailable)
    do {
      try await manager.prepareHelper()
      Issue.record("A busy helper must defer preparation")
    } catch let failure as SystemProxyFailure {
      expectNoDifference(failure.stage, .waitForHelper)
    }
  }

  #if DEBUG
  @Test(arguments: [nil, 122, 123] as [TimeInterval?])
  @MainActor
  func `initial helper failure preserves recovery only for stale foreign ownership`(
    recordedLaunchTime: TimeInterval?
  ) async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    var record = Self.ownershipRecord(for: original)
    record.appPID = 9002
    record.appLaunchTime = recordedLaunchTime
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)
    let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent("lens-foreign-probe-\(UUID().uuidString).lock")
    defer { try? FileManager.default.removeItem(at: lockURL) }
    let operationLock = SystemProxyCrossProcessLock(fileURL: lockURL)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .notInstalled,
      helperPreparation: { _ in
        #expect(recordedLaunchTime == 122, "A live foreign owner must not trigger listener cleanup")
        throw SystemProxyClientCallError(message: "Helper unavailable")
      },
      manualHelperPlistExists: { true },
      operationTimeout: 0.05,
      operationLock: operationLock,
      appPID: 9001,
      appLaunchTime: 456,
      processLaunchTime: { $0 == 9002 ? 123 : nil },
    )
    let acquired = try operationLock.acquire(while: { true })
    let lease = try #require(acquired)
    defer { lease.release() }
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)

    await #expect(throws: SystemProxyFailure.self) {
      try await appState.startProxy(enableSystemProxy: true)
    }

    let needsRecovery = recordedLaunchTime == 122
    expectNoDifference(manager.requiresRecovery, needsRecovery)
    expectNoDifference(appState.isProxyRunning, needsRecovery)
    expectNoDifference(server.stopCount, needsRecovery ? 0 : 1)
    #expect(!manager.isSystemProxyEnabled)
    expectNoDifference(client.states, original)
    expectNoDifference(ownershipStore.record, record)
  }

  @Test(arguments: [SystemProxyManager.HelperStatus.notInstalled, .requiresApproval])
  @MainActor
  func `helper preparation rechecks cached manual daemon health and detects its replacement`(
    initialStatus: SystemProxyManager.HelperStatus
  ) async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    var registrationCount = 0
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: initialStatus,
      manualHelperPlistExists: { true },
      registerHelperService: { _ in
        registrationCount += 1
        throw SystemProxyClientCallError(message: "Registration unavailable")
      },
    )
    try await manager.prepareHelper()
    #expect(manager.isHelperAvailable)

    client.failure = .init(operation: .healthCheck)
    _ = try? await manager.prepareHelper()
    expectNoDifference(manager.helperStatus, initialStatus)
    #expect(!manager.isHelperAvailable)
    expectNoDifference(registrationCount, 1)

    client.failure = nil
    try await manager.prepareHelper()
    expectNoDifference(manager.helperStatus, .installed)
    #expect(manager.isHelperAvailable)
    expectNoDifference(registrationCount, 1)
    expectNoDifference(client.states, original)
  }

  @Test
  @MainActor
  func `helper preparation detects removal of a cached manual helper plist`() async throws {
    let plistExists = Mutex(true)
    let manager = SystemProxyManager(
      clientFactory: { FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"])) },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .notInstalled,
      manualHelperPlistExists: { plistExists.withLock { $0 } },
      registerHelperService: { _ in throw SystemProxyClientCallError(message: "Registration unavailable") },
    )
    try await manager.prepareHelper()
    plistExists.withLock { $0 = false }

    await #expect(throws: SystemProxyClientCallError.self) {
      try await manager.prepareHelper()
    }

    expectNoDifference(manager.helperStatus, .notInstalled)
    #expect(!manager.isHelperAvailable)
  }

  @Test(arguments: [SystemProxyManager.HelperStatus.notInstalled, .requiresApproval])
  @MainActor
  func `manual helper discovery uses health checks and clears stale availability`(
    initialStatus: SystemProxyManager.HelperStatus
  ) async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: initialStatus,
      manualHelperPlistExists: { true },
    )

    try await manager.prepareHelper()
    manager.refreshHelperStatus()
    expectNoDifference(manager.helperStatus, .installed)
    #expect(manager.isHelperAvailable)

    client.failure = .init(operation: .healthCheck)
    await manager.refreshHelperStatusDetectingManualLoad()
    expectNoDifference(manager.helperStatus, initialStatus)
    #expect(!manager.isHelperAvailable)
  }

  @Test
  @MainActor
  func `missing manual helper plist skips the XPC probe`() async {
    let manager = SystemProxyManager(
      clientFactory: {
        Issue.record("A missing helper plist must not initiate an XPC connection")
        throw SystemProxyClientCallError(message: "Unexpected connection")
      },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .notInstalled,
      manualHelperPlistExists: { false },
    )

    await manager.refreshHelperStatusDetectingManualLoad()
    expectNoDifference(manager.helperStatus, .notInstalled)
    #expect(!manager.isHelperAvailable)
  }

  @Test(arguments: [SystemProxyManager.HelperStatus.notInstalled, .requiresApproval])
  @MainActor
  func `manual helper uninstall restores settings and unregisters before removal guidance`(
    initialStatus: SystemProxyManager.HelperStatus
  ) async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    var unregisterCount = 0
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: initialStatus,
      manualHelperPlistExists: { true },
      unregisterHelperService: {
        expectNoDifference(client.states, original)
        #expect(ownershipStore.record == nil)
        #expect(!client.isWatchingProcess)
        unregisterCount += 1
      },
    )
    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()

    do {
      try manager.uninstallHelper()
      Issue.record("Manual removal must be delegated to the user after cleanup")
    } catch let error as SystemProxyClientCallError {
      #expect(error.localizedDescription.contains("launchctl bootout"))
      #expect(error.localizedDescription.contains("&& sudo rm"))
      #expect(error.localizedDescription.contains("/Library/LaunchDaemons/com.whitehyun.Lens.HelperTool.plist"))
      #expect(error.localizedDescription.contains("/Library/PrivilegedHelperTools/LensHelper"))
    }

    expectNoDifference(client.states, original)
    expectNoDifference(manager.operationState, .disabled)
    #expect(ownershipStore.record == nil)
    #expect(!client.isWatchingProcess)
    #expect(!manager.isSystemProxyEnabled)
    #expect(!manager.wantsSystemProxyEnabled)
    #expect(manager.isHelperAvailable)
    expectNoDifference(unregisterCount, initialStatus == .notInstalled ? 0 : 1)
  }

  @Test(arguments: [SystemProxyManager.HelperStatus.notInstalled, .requiresApproval])
  @MainActor
  func `manual helper uninstall with failed restoration never offers removal guidance`(
    initialStatus: SystemProxyManager.HelperStatus
  ) async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: initialStatus,
      manualHelperPlistExists: { true },
      unregisterHelperService: { Issue.record("Failed restoration must preserve the helper registration") },
    )
    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()
    client.failure = .init(operation: .restoreProxyConfiguration, service: "Wi-Fi")

    #expect(throws: SystemProxyFailure.self) { try manager.uninstallHelper() }
    expectNoDifference(manager.operationState, .recoveryRequired)
    #expect(ownershipStore.record != nil)
    #expect(manager.isSystemProxyEnabled)
    #expect(!manager.wantsSystemProxyEnabled)
  }

  @Test
  @MainActor
  func `manual helper uninstall with failed unregister never offers removal guidance`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .requiresApproval,
      manualHelperPlistExists: { true },
      unregisterHelperService: { throw SystemProxyClientCallError(message: "Unregister failed") },
    )
    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()

    do {
      try manager.uninstallHelper()
      Issue.record("A failed unregister must be reported")
    } catch let error as SystemProxyClientCallError {
      expectNoDifference(error.localizedDescription, "Unregister failed")
    }

    expectNoDifference(client.states, original)
    expectNoDifference(manager.operationState, .disabled)
    #expect(ownershipStore.record == nil)
    #expect(manager.isHelperAvailable)
  }

  @Test(arguments: [false, true])
  @MainActor
  func `failed initial helper discovery preserves ownership and the recovery listener`(
    recoverAtStartup: Bool
  ) async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let record = try Self.enable(client: client, ownershipStore: ownershipStore).get()
    let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent("lens-recovery-\(UUID().uuidString).lock")
    defer { try? FileManager.default.removeItem(at: lockURL) }
    let operationLock = SystemProxyCrossProcessLock(fileURL: lockURL)
    let helperUnavailable = Mutex(true)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .notInstalled,
      helperPreparation: { _ in
        if helperUnavailable.withLock({ $0 }) {
          throw SystemProxyClientCallError(message: "Helper unavailable")
        }
      },
      manualHelperPlistExists: { true },
      operationTimeout: 0.05,
      operationLock: operationLock,
    )
    if recoverAtStartup {
      #expect(await manager.checkAndCleanOrphanedProxy(expectedPort: 9090) == false)
      #expect(manager.requiresRecovery)
    }
    #expect(!manager.isSystemProxyEnabled)
    let acquired = try operationLock.acquire(while: { true })
    let lease = try #require(acquired)
    defer { lease.release() }
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)

    await #expect(throws: SystemProxyFailure.self) {
      try await appState.startProxy(enableSystemProxy: true)
    }

    #expect(manager.requiresRecovery)
    #expect(appState.isProxyRunning)
    expectNoDifference(server.stopCount, 0)
    expectNoDifference(ownershipStore.record, record)

    lease.release()
    helperUnavailable.withLock { $0 = false }
    try await appState.stopProxy(disableSystemProxy: true)
    expectNoDifference(client.states, original)
    expectNoDifference(manager.operationState, .disabled)
    expectNoDifference(server.stopCount, 1)
  }

  @Test(arguments: [false, true])
  @MainActor
  func `failed start overlapping startup recovery retains only actual ownership`(
    hasOwnership: Bool
  ) async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let record = hasOwnership ? try Self.enable(client: client, ownershipStore: ownershipStore).get() : nil
    let routedStates = client.states
    let preparation = HelperPreparationGate()
    defer { preparation.resume() }
    let helperUnavailable = Mutex(true)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .notInstalled,
      helperPreparation: { _ in
        if helperUnavailable.withLock({ $0 }) {
          await preparation.prepare()
          throw SystemProxyClientCallError(message: "Helper unavailable")
        }
      },
      manualHelperPlistExists: { false },
      registerHelperService: { _ in
        throw SystemProxyClientCallError(message: "Registration unavailable")
      },
      operationTimeout: 0.5,
    )
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let coordinator = ProxyCoordinator(proxyServerFactory: { _, _, _, _, _ in server })
    let appState = AppState(coordinator: coordinator, systemProxyManager: manager)
    let startup = Task { await manager.checkAndCleanOrphanedProxy(expectedPort: 9090) }
    await Self.waitUntil { preparation.calls == 1 }
    expectNoDifference(manager.operationState, .recovering)

    await #expect(throws: SystemProxyFailure.self) {
      try await appState.startProxy(enableSystemProxy: true)
    }

    expectNoDifference(manager.operationState, hasOwnership ? .recoveryRequired : .disabled)
    expectNoDifference(appState.isProxyRunning, hasOwnership)
    expectNoDifference(server.stopCount, hasOwnership ? 0 : 1)
    expectNoDifference(ownershipStore.record, record)
    expectNoDifference(client.states, routedStates)

    preparation.resume()
    #expect(await startup.value == false)
    expectNoDifference(manager.operationState, hasOwnership ? .recoveryRequired : .disabled)
    expectNoDifference(appState.isProxyRunning, hasOwnership)

    helperUnavailable.withLock { $0 = false }
    try await appState.stopProxy(disableSystemProxy: true)
    expectNoDifference(manager.operationState, .disabled)
    expectNoDifference(client.states, original)
    #expect(ownershipStore.record == nil)
  }

  @Test(arguments: [false, true])
  @MainActor
  func `cancelled initial helper preparation preserves durable or unreadable ownership`(
    unreadable: Bool
  ) async {
    let ownershipStore = InMemorySystemProxyOwnershipStore(
      record: unreadable ? nil : Self.ownershipRecord(for: Self.serviceStates(["Wi-Fi"]))
    )
    if unreadable {
      ownershipStore.failFutureLoads()
    }
    let manager = SystemProxyManager(
      clientFactory: {
        Issue.record("Cancelled preparation must not contact the helper")
        throw SystemProxyClientCallError(message: "Unexpected connection")
      },
      ownershipStore: ownershipStore,
      initialHelperStatus: .notInstalled,
      manualHelperPlistExists: { false },
    )
    let enable = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)
    }

    #expect(await enable.value.failure?.stage == .installHelper)
    expectNoDifference(manager.operationState, .recoveryRequired)
    #expect(!manager.isSystemProxyEnabled)
    #expect(!manager.wantsSystemProxyEnabled)
  }

  @Test
  @MainActor
  func `disable supersedes an enable suspended in manual helper discovery`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let factoryGate = BlockingClientFactory(client: client)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { factoryGate.makeClient() },
      ownershipStore: ownershipStore,
      initialHelperStatus: .notInstalled,
      manualHelperPlistExists: { true },
    )

    let enable = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    await factoryGate.waitUntilBlocked()
    let disable = Task { await manager.disableSystemProxy() }
    await Self.waitUntil { manager.operationState == .disabling }
    factoryGate.resume()

    try await enable.value.get()
    try await disable.value.get()
    expectNoDifference(client.states, original)
    expectNoDifference(manager.operationState, .disabled)
    #expect(ownershipStore.record == nil)
    #expect(!manager.isSystemProxyEnabled)
    #expect(!manager.wantsSystemProxyEnabled)
  }

  @Test
  @MainActor
  func `cancelling manual helper discovery never enables the system proxy`() async {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let factoryGate = BlockingClientFactory(client: client)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { factoryGate.makeClient() },
      ownershipStore: ownershipStore,
      initialHelperStatus: .notInstalled,
      manualHelperPlistExists: { true },
    )

    let enable = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    await factoryGate.waitUntilBlocked()
    enable.cancel()
    factoryGate.resume()

    #expect(await enable.value.failure?.stage == .installHelper)
    expectNoDifference(client.states, original)
    expectNoDifference(manager.operationState, .disabled)
    #expect(manager.isHelperAvailable)
    #expect(ownershipStore.record == nil)
    #expect(!manager.isSystemProxyEnabled)
    #expect(!manager.wantsSystemProxyEnabled)
  }

  @Test
  @MainActor
  func `queued manual helper refresh preserves availability during a healthy transaction`() async throws {
    let client = FakeSystemProxyClient(
      states: Self.serviceStates(["Ethernet", "Thunderbolt Bridge", "Wi-Fi"]),
      callDelay: 0.03,
    )
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .notInstalled,
      manualHelperPlistExists: { true },
      operationTimeout: 0.2,
    )
    try await manager.prepareHelper()

    let enable = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    await Self.waitUntil(attempts: 2000) { ownershipStore.record != nil }
    await manager.refreshHelperStatusDetectingManualLoad()
    expectNoDifference(manager.helperStatus, .installed)
    #expect(manager.isHelperAvailable)
    try await enable.value.get()
    expectNoDifference(manager.operationState, .enabled(host: "127.0.0.1", port: 9090))
    await manager.refreshHelperStatusDetectingManualLoad()
    #expect(manager.isHelperAvailable)
  }

  @Test
  @MainActor
  func `manual discovery waiting for the process lock neither clears availability nor registers`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent("lens-probe-\(UUID().uuidString).lock")
    defer { try? FileManager.default.removeItem(at: lockURL) }
    let operationLock = SystemProxyCrossProcessLock(fileURL: lockURL)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .requiresApproval,
      manualHelperPlistExists: { true },
      operationTimeout: 0.05,
      operationLock: operationLock,
    )
    let acquired = try operationLock.acquire(while: { true })
    let lease = try #require(acquired)
    defer { lease.release() }
    do {
      try await manager.prepareHelper()
      Issue.record("An inconclusive probe must not attempt ServiceManagement registration")
    } catch let failure as SystemProxyFailure {
      expectNoDifference(failure.stage, .waitForHelper)
    }
    expectNoDifference(manager.helperStatus, .requiresApproval)
    let initialResult = await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)
    let initialFailure = try #require(initialResult.failure)
    expectNoDifference(initialFailure.stage, .waitForHelper)
    expectNoDifference(manager.lastFailure, initialFailure)
    let initialGuidance = ProxyStartError(from: initialFailure, port: 9090).message
    #expect(initialGuidance.contains("Try again."))
    #expect(!initialGuidance.contains("load_helper.sh"))
    expectNoDifference(manager.helperStatus, .requiresApproval)
    #expect(!manager.isHelperAvailable)
    lease.release()

    try await manager.prepareHelper()
    expectNoDifference(manager.helperStatus, .installed)
    let reacquired = try operationLock.acquire(while: { true })
    let secondLease = try #require(reacquired)
    defer { secondLease.release() }
    await manager.refreshHelperStatusDetectingManualLoad()
    expectNoDifference(manager.helperStatus, .installed)
    #expect(manager.isHelperAvailable)

    let retryResult = await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)
    expectNoDifference(retryResult.failure?.stage, .waitForHelper)
    expectNoDifference(manager.lastFailure, retryResult.failure)
    expectNoDifference(manager.helperStatus, .installed)
    #expect(manager.isHelperAvailable)
    expectNoDifference(manager.operationState, .disabled)
    #expect(!manager.isSystemProxyEnabled)

    secondLease.release()
    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()
    #expect(manager.isHelperAvailable)
    try await manager.disableSystemProxy().get()
  }

  @Test
  @MainActor
  func `a manual helper health check timeout clears stale availability`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .notInstalled,
      manualHelperPlistExists: { true },
      operationTimeout: 0.05,
    )
    try await manager.prepareHelper()
    client.suspendNextHealthCheck()
    await manager.refreshHelperStatusDetectingManualLoad()
    expectNoDifference(manager.helperStatus, .notInstalled)
    #expect(!manager.isHelperAvailable)
    try await manager.prepareHelper()
    #expect(manager.isHelperAvailable)
  }
  #endif

  @Test
  @MainActor
  func `helper uninstall cleanup fails closed when authoritative restore fails`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
    )
    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()
    client.failure = .init(operation: .restoreProxyConfiguration, service: "Wi-Fi")

    #expect(throws: SystemProxyFailure.self) {
      try manager.restoreOwnedProxyBeforeHelperUninstall()
    }
    #expect(manager.operationState == .recoveryRequired)
    #expect(manager.isSystemProxyEnabled)
    #expect(manager.lastFailure?.stage == .restore)
    #expect(ownershipStore.record != nil)
  }

  @Test
  @MainActor
  func `concurrent enables share one helper preparation`() async throws {
    let gate = HelperPreparationGate()
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      helperPreparation: { _ in await gate.prepare() },
    )

    async let first = manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)
    async let second = manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)
    while gate.calls == 0 {
      await Task.yield()
    }
    #expect(gate.calls == 1)
    gate.resume()

    try await first.get()
    try await second.get()
    #expect(gate.calls == 1)
  }

  @Test
  @MainActor
  func `timed out preparation waiter cannot clear a newer retry`() async throws {
    let gate = SequencedHelperPreparationGate()
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      helperPreparation: { _ in await gate.prepare() },
      operationTimeout: 0.5,
    )

    let first = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    try await Task.sleep(for: .milliseconds(100))
    let oldSharedWaiter = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    await Self.waitUntil { gate.calls == 1 }

    #expect(await (first.value).failure?.stage == .installHelper)
    let retry = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    await Self.waitUntil { gate.calls == 2 }
    try await Task.sleep(for: .milliseconds(150))
    #expect(await (oldSharedWaiter.value).failure?.stage == .installHelper)
    gate.resume(call: 1)

    let retryWaiter = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    await Task.yield()
    #expect(gate.calls == 2)
    gate.resume(call: 2)

    try await retry.value.get()
    try await retryWaiter.value.get()
    #expect(gate.calls == 2)
  }

  @Test
  @MainActor
  func `stale enable queued after disable cannot mutate system proxy`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let factoryGate = BlockingClientFactory(client: client)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { factoryGate.makeClient() },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
    )

    let enable = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    await factoryGate.waitUntilBlocked()
    let disable = Task { await manager.disableSystemProxy() }
    for _ in 0 ..< 200 {
      guard manager.operationState != .disabling else { break }
      await Task.yield()
    }
    #expect(manager.operationState == .disabling)
    factoryGate.resume()

    try await enable.value.get()
    try await disable.value.get()
    expectNoDifference(client.states, original)
    #expect(ownershipStore.record == nil)
    #expect(manager.operationState == .disabled)
  }

  @Test
  @MainActor
  func `waiter on an abandoned queue cannot reclaim the helper lease`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let factoryGate = BlockingClientFactory(client: client)
    let manager = SystemProxyManager(
      clientFactory: { factoryGate.makeClient() },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      operationTimeout: 0.08,
    )

    let first = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    await factoryGate.waitUntilBlocked()
    try await Task.sleep(for: .milliseconds(20))
    let staleWaiter = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9091) }

    #expect(await (first.value).failure?.stage == .helperCommunication)
    let retry = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9191) }
    try await retry.value.get()
    factoryGate.resume()

    #expect(await (staleWaiter.value).failure?.stage == .helperCommunication)
    #expect(factoryGate.callCount == 2)
    #expect(client.states["Wi-Fi"]?.web.port == 9191)
    #expect(client.states["Wi-Fi"]?.secureWeb.port == 9191)
  }

  @Test
  @MainActor
  func `helper uninstall fails closed while helper preparation is in progress`() async throws {
    let gate = HelperPreparationGate()
    let manager = SystemProxyManager(
      clientFactory: { FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"])) },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      helperPreparation: { _ in await gate.prepare() },
    )

    let enable = Task { await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090) }
    while gate.calls == 0 {
      await Task.yield()
    }
    #expect(throws: SystemProxyClientCallError.self) { try manager.uninstallHelper() }
    gate.resume()
    try await enable.value.get()
  }

  @Test
  func `legacy orphan cleanup uses selectors supported by the old helper`() throws {
    let endpoint = SystemProxyEndpointSnapshot(isEnabled: true, host: "127.0.0.1", port: 9090)
    let external = SystemProxyEndpointSnapshot(isEnabled: true, host: "proxy.example.com", port: 8080)
    let client = FakeSystemProxyClient(
      states: [
        "Wi-Fi": .init(
          service: "Wi-Fi",
          web: endpoint,
          secureWeb: endpoint,
          bypassDomains: [],
        ),
        "Corporate VPN": .init(
          service: "Corporate VPN",
          web: external,
          secureWeb: external,
          bypassDomains: ["internal.example.com"],
        ),
      ],
      isWatchingProcess: true,
    )

    let result = SystemProxyManager.cleanLegacyOrphan(
      client: client,
      expectedPort: 9090,
      localAddresses: ["127.0.0.1"],
      usingLegacySelectors: true,
    )

    #expect(try result.get())
    #expect(client.legacyProxyReadCount == 4)
    #expect(client.states["Wi-Fi"]?.web.isEnabled == false)
    #expect(client.states["Wi-Fi"]?.secureWeb.isEnabled == false)
    #expect(client.states["Corporate VPN"]?.web == external)
    #expect(client.states["Corporate VPN"]?.secureWeb == external)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  @MainActor
  func `startup does not run legacy cleanup after helper preparation recovered ownership`() async {
    let originalEndpoint = SystemProxyEndpointSnapshot(
      isEnabled: true,
      host: "127.0.0.1",
      port: 9090,
    )
    let original = [
      "Wi-Fi": FakeSystemProxyClient.ServiceState(
        service: "Wi-Fi",
        web: originalEndpoint,
        secureWeb: originalEndpoint,
        bypassDomains: ["localhost"],
      )
    ]
    let record = Self.ownershipRecord(for: original)
    let client = FakeSystemProxyClient(states: original, isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
      helperPreparation: { _ in
        _ = try SystemProxyTransaction.recoverOwnedProxy(
          client: client,
          ownershipStore: ownershipStore,
        ).get()
      },
    )

    #expect(await manager.checkAndCleanOrphanedProxy(expectedPort: 9090))
    expectNoDifference(client.states, original)
    #expect(ownershipStore.record == nil)
  }

  @Test
  func `transactional XPC reads use selectors distinct from legacy helpers`() {
    #expect(NSStringFromSelector(#selector(HelperToolProtocol.beginSystemProxyOperation(token:withReply:)))
      == "beginSystemProxyOperationWithToken:withReply:")
    #expect(NSStringFromSelector(#selector(HelperToolProtocol.ping(withReply:))) == "pingWithReply:")
    #expect(NSStringFromSelector(#selector(HelperToolProtocol.getNetworkServices(withReply:)))
      == "getNetworkServicesWithReply:")
    #expect(NSStringFromSelector(#selector(HelperToolProtocol.getWebProxyState(service:withReply:)))
      != NSStringFromSelector(#selector(HelperToolProtocol.getWebProxyStateV3(service:withReply:))))
    #expect(NSStringFromSelector(#selector(HelperToolProtocol.getSecureWebProxyState(service:withReply:)))
      != NSStringFromSelector(#selector(HelperToolProtocol.getSecureWebProxyStateV3(service:withReply:))))
  }

  @Test
  @MainActor
  func `disable failure becomes a recovery-required manager state`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = SystemProxyOwnershipRecord(
      host: "192.168.10.2",
      port: 9090,
      appPID: 42,
      services: original.values.map(\.snapshot),
    )
    let lensState = Dictionary(uniqueKeysWithValues: original.map { service, state in
      (service, FakeSystemProxyClient.ServiceState(
        service: service,
        web: .init(isEnabled: true, host: record.host, port: record.port),
        secureWeb: .init(isEnabled: true, host: record.host, port: record.port),
        bypassDomains: state.bypassDomains,
      ))
    })
    let client = FakeSystemProxyClient(states: lensState)
    client.failure = .init(operation: .restoreProxyConfiguration, service: "Wi-Fi")
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
    )

    let result = await manager.disableSystemProxy()

    let failure = try #require(result.failure)
    #expect(failure.stage == .restore)
    #expect(manager.operationState == .recoveryRequired)
    #expect(manager.requiresRecovery)
    #expect(manager.shouldAttemptCleanup)
    #expect(manager.lastFailure == failure)
    #expect(ownershipStore.record == record)
  }

  @Test
  @MainActor
  func `failed re-enable preserves active ownership as recovery required`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
    )
    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()
    ownershipStore.failFutureSaves()

    let result = await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)

    #expect(result.failure?.stage == .persistOwnership)
    #expect(manager.isSystemProxyEnabled)
    #expect(manager.operationState == .recoveryRequired)
    #expect(manager.shouldAttemptCleanup)
    #expect(ownershipStore.record != nil)
    #expect(client.isWatchingProcess)
  }

  @Test
  @MainActor
  func `failed ownership read preserves active proxy as recovery required`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
    )
    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()
    ownershipStore.failFutureLoads()

    let result = await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)

    #expect(result.failure?.stage == .persistOwnership)
    #expect(manager.isSystemProxyEnabled)
    #expect(manager.operationState == .recoveryRequired)
    #expect(manager.shouldAttemptCleanup)
    #expect(client.isWatchingProcess)
  }

  @Test
  func `watcher stop failure retains ownership for recovery`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let client = FakeSystemProxyClient(states: original, isWatchingProcess: true)
    client.failure = .init(operation: .stopWatchingProcess)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record)

    let result = SystemProxyTransaction.disable(
      client: client,
      ownershipStore: ownershipStore,
    )

    let failure = try #require(result.failure)
    #expect(failure.stage == .stopProcessWatcher)
    #expect(failure.requiresRecovery)
    #expect(ownershipStore.record == record)
  }

  @Test
  func `ownership clear failure retains the recovery marker`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let record = Self.ownershipRecord(for: original)
    let client = FakeSystemProxyClient(states: original, isWatchingProcess: true)
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: record, failsToClear: true)

    let result = SystemProxyTransaction.disable(
      client: client,
      ownershipStore: ownershipStore,
    )

    let failure = try #require(result.failure)
    #expect(failure.stage == .clearOwnership)
    #expect(failure.requiresRecovery)
    #expect(ownershipStore.record == record)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  func `a consumed ownership marker makes queued cleanup a no-op`() throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: Self.ownershipRecord(for: original))
    let client = FakeSystemProxyClient(states: original, isWatchingProcess: true)

    try SystemProxyTransaction.disable(
      client: client,
      ownershipStore: ownershipStore,
    ).get()
    try SystemProxyTransaction.disable(
      client: client,
      ownershipStore: ownershipStore,
    ).get()

    expectNoDifference(client.states, original)
    #expect(ownershipStore.record == nil)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  @MainActor
  func `client connection failure is structured`() async throws {
    let manager = SystemProxyManager(
      clientFactory: { throw SystemProxyClientCallError(message: "Unavailable") },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
    )

    let result = await manager.disableSystemProxy()

    let failure = try #require(result.failure)
    #expect(failure.stage == .connect)
    #expect(manager.operationState == .recoveryRequired)
    #expect(manager.lastFailure == failure)
  }

  @Test
  @MainActor
  func `unresponsive helper times out invalidates and does not block retry`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    client.suspendNextHealthCheck()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      operationTimeout: 0.05,
    )

    let first = await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)

    #expect(first.failure?.stage == .helperCommunication)
    #expect(manager.operationState == .disabled)
    #expect(!manager.isSystemProxyEnabled)
    #expect(client.invalidationCount >= 1)

    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()
    #expect(manager.operationState == .enabled(host: "127.0.0.1", port: 9090))
  }

  @Test
  @MainActor
  func `multi-service enable refreshes the timeout after each helper command`() async throws {
    let client = FakeSystemProxyClient(
      states: Self.serviceStates(["Ethernet", "Thunderbolt Bridge", "Wi-Fi"]),
      callDelay: 0.03,
    )
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      operationTimeout: 0.2,
    )

    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()

    #expect(manager.operationState == .enabled(host: "127.0.0.1", port: 9090))
    #expect(client.invalidationCount == 1)
  }

  @Test
  @MainActor
  func `timed out mutation cannot continue the superseded transaction`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
      operationTimeout: 0.05,
    )

    client.suspendNextWebProxySet()
    let timedOutEnable = Task {
      await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)
    }
    await Self.waitUntil { ownershipStore.record != nil }
    let first = await timedOutEnable.value

    #expect(first.failure?.stage == .helperCommunication)
    let retry = Task {
      await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9191)
    }
    try await Task.sleep(for: .milliseconds(5))
    #expect(client.states["Wi-Fi"]?.web.port != 9191)
    client.resumeWebProxySet()
    try await retry.value.get()

    #expect(client.states["Wi-Fi"]?.web.port == 9191)
    #expect(client.states["Wi-Fi"]?.secureWeb.port == 9191)
    #expect(client.states["Wi-Fi"]?.bypassDomains != original["Wi-Fi"]?.bypassDomains)
  }

  @Test
  @MainActor
  func `timed out ownership save cannot overwrite a newer retry`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
      operationTimeout: 0.05,
    )

    ownershipStore.suspendNextSave()
    let timedOutEnable = Task {
      await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)
    }
    await Self.waitUntil { ownershipStore.saveCallCount == 1 }

    #expect(await (timedOutEnable.value).failure?.stage == .helperCommunication)
    let retry = Task {
      await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9191)
    }
    try await Task.sleep(for: .milliseconds(5))
    #expect(ownershipStore.saveCallCount == 1)
    ownershipStore.resumeSave()

    try await retry.value.get()
    #expect(ownershipStore.record?.host == "127.0.0.1")
    #expect(ownershipStore.record?.port == 9191)
  }

  @Test
  @MainActor
  func `timed out ownership clear cannot delete a newer retry`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
      operationTimeout: 0.05,
    )

    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()
    ownershipStore.suspendNextClear()
    let timedOutDisable = Task { await manager.disableSystemProxy() }
    await Self.waitUntil { ownershipStore.clearCallCount == 1 }

    #expect(await (timedOutDisable.value).failure?.stage == .helperCommunication)
    let retry = Task {
      await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9191)
    }
    try await Task.sleep(for: .milliseconds(5))
    #expect(ownershipStore.saveCallCount == 1)
    ownershipStore.resumeClear()

    try await retry.value.get()
    #expect(ownershipStore.record?.host == "127.0.0.1")
    #expect(ownershipStore.record?.port == 9191)
  }

  @Test
  @MainActor
  func `duplicate managers serialize helper lease with durable ownership`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    let lockURL = FileManager.default.temporaryDirectory
      .appending(path: "LensSystemProxyLockTests-\(getpid())-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: lockURL) }
    let firstManager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
      operationTimeout: 0.05,
      operationLock: SystemProxyCrossProcessLock(fileURL: lockURL),
    )
    let secondManager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
      operationTimeout: 0.5,
      operationLock: SystemProxyCrossProcessLock(fileURL: lockURL),
    )

    client.suspendNextWebProxySet()
    let timedOutEnable = Task {
      await firstManager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)
    }
    await Self.waitUntil { ownershipStore.saveCallCount == 1 }
    #expect(await (timedOutEnable.value).failure?.stage == .helperCommunication)

    let retry = Task {
      await secondManager.autoEnableSystemProxy(host: "127.0.0.1", port: 9191)
    }
    try await Task.sleep(for: .milliseconds(10))
    #expect(ownershipStore.saveCallCount == 1)
    client.resumeWebProxySet()

    try await retry.value.get()
    #expect(ownershipStore.record?.port == 9191)
    #expect(client.states["Wi-Fi"]?.web.port == 9191)
    #expect(client.states["Wi-Fi"]?.secureWeb.port == 9191)
  }

  @Test
  @MainActor
  func `a live foreign owner cannot be enabled recovered or disabled`() async {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    var liveRecord = Self.ownershipRecord(for: original)
    liveRecord.appPID = getpid()
    liveRecord.appLaunchTime = 123
    let ownershipStore = InMemorySystemProxyOwnershipStore(record: liveRecord)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
      appPID: Int32.max,
      processLaunchTime: { $0 == getpid() ? 123 : nil },
    )

    let enable = await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9191)
    #expect(enable.failure?.stage == .liveOwner)
    #expect(manager.operationState == .disabled)
    #expect(!manager.isSystemProxyEnabled)

    #expect(await manager.checkAndCleanOrphanedProxy(expectedPort: 9191) == false)
    #expect(manager.operationState == .disabled)
    let disable = await manager.disableSystemProxy()
    #expect(disable.failure?.stage == .liveOwner)
    #expect(manager.operationState == .disabled)

    expectNoDifference(client.states, original)
    expectNoDifference(ownershipStore.record, liveRecord)
  }

  @Test
  @MainActor
  func `a reused owner PID with a different launch is recovered`() async throws {
    let original = Self.serviceStates(["Wi-Fi"])
    let client = FakeSystemProxyClient(states: original)
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    _ = try SystemProxyTransaction.enable(
      client: client,
      ownershipStore: ownershipStore,
      host: "127.0.0.1",
      port: 9090,
      bypassDomains: [],
      appPID: getpid(),
      appLaunchTime: 122,
    ).get()
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
      appPID: Int32.max,
      processLaunchTime: { $0 == getpid() ? 123 : nil },
    )

    #expect(await manager.checkAndCleanOrphanedProxy(expectedPort: 9090))
    expectNoDifference(client.states, original)
    #expect(ownershipStore.record == nil)
  }

  @Test
  @MainActor
  func `helper preparation preserves a live owner failure`() async {
    let manager = SystemProxyManager(
      clientFactory: { FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"])) },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      helperPreparation: { _ in
        throw SystemProxyFailure(stage: .liveOwner, message: "Another Lens process is active")
      },
    )

    let result = await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)
    #expect(result.failure?.stage == .liveOwner)
    #expect(manager.operationState == .disabled)
    #expect(!manager.isSystemProxyEnabled)
  }

  @Test
  @MainActor
  func `helper refresh falls back to a tokenless pre-token helper`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let ownershipStore = InMemorySystemProxyOwnershipStore()
    _ = try Self.enable(client: client, ownershipStore: ownershipStore).get()
    client.failure = .init(operation: .healthCheck)
    let manager = SystemProxyManager(
      clientFactory: { client },
      ownershipStore: ownershipStore,
      initialHelperStatus: .installed,
      operationTimeout: 0.5,
    )

    #expect(try await manager.restoreSystemProxyBeforeHelperRefresh().get())
    #expect(ownershipStore.record == nil)
    #expect(client.isWatchingProcess == false)
  }

  @Test
  @MainActor
  func `helper refresh cleanup does not block the main actor`() async throws {
    let client = FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"]))
    let factoryGate = BlockingClientFactory(client: client)
    let manager = SystemProxyManager(
      clientFactory: { factoryGate.makeClient() },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      operationTimeout: 0.5,
    )

    let cleanup = Task { await manager.restoreSystemProxyBeforeHelperRefresh() }
    await factoryGate.waitUntilBlocked()
    var mainActorAdvanced = false
    Task { @MainActor in mainActorAdvanced = true }
    await Task.yield()
    #expect(mainActorAdvanced)

    factoryGate.resume()
    _ = try await cleanup.value.get()
  }

  @Test
  @MainActor
  func `helper preparation timeout returns a retryable disabled state`() async {
    let preparation = HelperPreparationGate()
    let manager = SystemProxyManager(
      clientFactory: { FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"])) },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      helperPreparation: { _ in await preparation.prepare() },
      operationTimeout: 0.05,
    )

    let result = await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090)

    #expect(result.failure?.stage == .installHelper)
    #expect(manager.operationState == .disabled)
    #expect(!manager.isSystemProxyEnabled)
    preparation.resume()
  }

  @Test
  @MainActor
  func `helper preparation refreshes its timeout while bounded steps complete`() async throws {
    let manager = SystemProxyManager(
      clientFactory: { FakeSystemProxyClient(states: Self.serviceStates(["Wi-Fi"])) },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .installed,
      helperPreparation: { reportProgress in
        for _ in 0 ..< 4 {
          try await Task.sleep(for: .milliseconds(30))
          reportProgress()
        }
      },
      operationTimeout: 0.05,
    )

    try await manager.autoEnableSystemProxy(host: "127.0.0.1", port: 9090).get()

    #expect(manager.operationState == .enabled(host: "127.0.0.1", port: 9090))
  }

  @Test
  @MainActor
  func `unavailable helper without ownership does not require recovery`() async {
    let manager = SystemProxyManager(
      clientFactory: { throw SystemProxyClientCallError(message: "Unavailable") },
      ownershipStore: InMemorySystemProxyOwnershipStore(),
      initialHelperStatus: .notInstalled,
    )

    let recovered = await manager.checkAndCleanOrphanedProxy(expectedPort: 9090)

    #expect(recovered == false)
    #expect(manager.operationState == .disabled)
    #expect(manager.requiresRecovery == false)
    #expect(manager.lastFailure == nil)
  }

  @Test
  func `file ownership store round trips atomically`() throws {
    let directory = FileManager.default.temporaryDirectory
      .appending(path: "LensSystemProxyTransactionTests-\(getpid())", directoryHint: .isDirectory)
    try? FileManager.default.removeItem(at: directory)
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = FileSystemProxyOwnershipStore(
      fileURL: directory.appending(path: "ownership.json", directoryHint: .notDirectory)
    )
    let record = SystemProxyOwnershipRecord(
      host: "192.168.0.8",
      port: 9090,
      appPID: 42,
      services: Self.serviceStates(["Wi-Fi"]).values.map(\.snapshot),
    )

    try store.save(record)
    try expectNoDifference(store.load(), record)
    try store.clear()
    #expect(try store.load() == nil)
  }

  private static func serviceStates(
    _ services: [String]
  ) -> [String: FakeSystemProxyClient.ServiceState] {
    Dictionary(uniqueKeysWithValues: services.enumerated().map { index, service in
      (service, FakeSystemProxyClient.ServiceState(
        service: service,
        web: .init(
          isEnabled: index.isMultiple(of: 2),
          host: "old-web-\(index).example.com",
          port: 8000 + index,
        ),
        secureWeb: .init(
          isEnabled: !index.isMultiple(of: 2),
          host: "old-secure-\(index).example.com",
          port: 8400 + index,
        ),
        bypassDomains: ["old-\(index).example.com"],
      ))
    })
  }

  private static func enable(
    client: FakeSystemProxyClient,
    ownershipStore: InMemorySystemProxyOwnershipStore,
  ) -> Result<SystemProxyOwnershipRecord, SystemProxyFailure> {
    SystemProxyTransaction.enable(
      client: client,
      ownershipStore: ownershipStore,
      host: "192.168.20.7",
      port: 9090,
      bypassDomains: ["localhost", "apple.com"],
      appPID: 42,
    )
  }

  private static func ownershipRecord(
    for states: [String: FakeSystemProxyClient.ServiceState]
  ) -> SystemProxyOwnershipRecord {
    SystemProxyOwnershipRecord(
      host: "192.168.20.7",
      port: 9090,
      appPID: 42,
      services: states.values.sorted { $0.service < $1.service }.map(\.snapshot),
      ownedBypassDomains: ["localhost", "apple.com"],
    )
  }

  @MainActor
  private static func waitUntil(attempts: Int = 200, _ predicate: @escaping @MainActor () -> Bool) async {
    for _ in 0 ..< attempts {
      if predicate() {
        return
      }
      try? await Task.sleep(for: .milliseconds(1))
    }
    Issue.record("Timed out waiting for an asynchronous test condition")
  }
}

private enum CARotationTestError: Error {
  case restart
}

@MainActor
private final class SequencedHelperPreparationGate {
  private var continuations: [Int: CheckedContinuation<Void, Never>] = [:]
  private(set) var calls = 0

  func prepare() async {
    calls += 1
    let call = calls
    await withCheckedContinuation { continuations[call] = $0 }
  }

  func resume(call: Int) {
    continuations.removeValue(forKey: call)?.resume()
  }
}

extension Result {
  fileprivate var failure: Failure? {
    guard case let .failure(error) = self else { return nil }
    return error
  }
}

// swiftlint:disable:next no_unchecked_sendable
final class InMemorySystemProxyOwnershipStore: SystemProxyOwnershipStoring, @unchecked Sendable {
  private let lock: NSLock = .init()
  private var storedRecord: SystemProxyOwnershipRecord?
  private var failsToLoad = false
  private var failsToSave: Bool
  private let failsToClear: Bool
  private var suspendsNextSave = false
  private var suspendsNextClear = false
  private var storedSaveCallCount = 0
  private var storedClearCallCount = 0
  private let saveGate: DispatchSemaphore = .init(value: 0)
  private let clearGate: DispatchSemaphore = .init(value: 0)

  init(
    record: SystemProxyOwnershipRecord? = nil,
    failsToSave: Bool = false,
    failsToClear: Bool = false,
  ) {
    storedRecord = record
    self.failsToSave = failsToSave
    self.failsToClear = failsToClear
  }

  var record: SystemProxyOwnershipRecord? {
    lock.withLock { storedRecord }
  }

  var saveCallCount: Int {
    lock.withLock { storedSaveCallCount }
  }

  var clearCallCount: Int {
    lock.withLock { storedClearCallCount }
  }

  func failFutureSaves() {
    lock.withLock { failsToSave = true }
  }

  func failFutureLoads() {
    lock.withLock { failsToLoad = true }
  }

  func load() throws -> SystemProxyOwnershipRecord? {
    if lock.withLock({ failsToLoad }) {
      throw SystemProxyClientCallError(message: "Injected ownership load failure")
    }
    return record
  }

  func save(_ record: SystemProxyOwnershipRecord) throws {
    let (fails, suspends) = lock.withLock {
      storedSaveCallCount += 1
      let value = suspendsNextSave
      suspendsNextSave = false
      return (failsToSave, value)
    }
    if fails {
      throw SystemProxyClientCallError(message: "Injected ownership save failure")
    }
    if suspends {
      saveGate.wait()
    }
    lock.withLock { storedRecord = record }
  }

  func clear() throws {
    let suspends = lock.withLock {
      storedClearCallCount += 1
      let value = suspendsNextClear
      suspendsNextClear = false
      return value
    }
    if failsToClear {
      throw SystemProxyClientCallError(message: "Injected ownership clear failure")
    }
    if suspends {
      clearGate.wait()
    }
    lock.withLock { storedRecord = nil }
  }

  func suspendNextSave() {
    lock.withLock { suspendsNextSave = true }
  }

  func resumeSave() {
    saveGate.signal()
  }

  func suspendNextClear() {
    lock.withLock { suspendsNextClear = true }
  }

  func resumeClear() {
    clearGate.signal()
  }
}

// swiftlint:disable:next no_unchecked_sendable
private final class BlockingClientFactory: @unchecked Sendable {
  private let client: any SystemProxyClient
  private let lock: NSLock = .init()
  private let blocked: DispatchSemaphore = .init(value: 0)
  private let resumeGate: DispatchSemaphore = .init(value: 0)
  private var shouldBlock = true
  private var storedCallCount = 0

  init(client: any SystemProxyClient) {
    self.client = client
  }

  func makeClient() -> any SystemProxyClient {
    let blocks = lock.withLock {
      storedCallCount += 1
      defer { shouldBlock = false }
      return shouldBlock
    }
    if blocks {
      blocked.signal()
      resumeGate.wait()
    }
    return client
  }

  var callCount: Int {
    lock.withLock { storedCallCount }
  }

  func waitUntilBlocked() async {
    await withCheckedContinuation { continuation in
      DispatchQueue.global().async {
        self.blocked.wait()
        continuation.resume()
      }
    }
  }

  func resume() {
    resumeGate.signal()
  }
}

// swiftlint:disable:next no_unchecked_sendable
final class FakeSystemProxyClient: SystemProxyClient, @unchecked Sendable {
  nonisolated struct ServiceState: Equatable {
    var service: String
    var web: SystemProxyEndpointSnapshot
    var secureWeb: SystemProxyEndpointSnapshot
    var bypassDomains: [String]

    var snapshot: SystemProxyServiceSnapshot {
      SystemProxyServiceSnapshot(
        service: service,
        web: web,
        secureWeb: secureWeb,
        bypassDomains: bypassDomains,
      )
    }
  }

  nonisolated enum Operation: Equatable {
    case healthCheck
    case networkServices
    case networkServicesLegacy
    case webProxyState
    case secureWebProxyState
    case bypassDomains
    case restoreProxyConfiguration
    case setWebProxy
    case setSecureWebProxy
    case setWebProxyState
    case setSecureWebProxyState
    case setBypassDomains
    case startWatchingProcess
    case stopWatchingProcess
  }

  nonisolated struct InjectedFailure: Equatable {
    var operation: Operation
    var service: String?

    init(operation: Operation, service: String? = nil) {
      self.operation = operation
      self.service = service
    }
  }

  private let lock: NSLock = .init()
  private var storedStates: [String: ServiceState]
  private var storedIsWatchingProcess: Bool
  private var storedLegacyProxyReadCount = 0
  private var injectedFailures: [InjectedFailure] = []
  private var suspendsNextHealthCheck = false
  private var suspendsNextWebProxySet = false
  private var suspendsNextWatcherStart = false
  private var isHealthCheckSuspended = false
  private var storedInvalidationCount = 0
  private var helperOperationGeneration: UInt = 0
  private let helperOperationThreadKey = "FakeSystemProxyClient.operation.\(UUID().uuidString)"
  private let helperMutationQueue: DispatchQueue = .init(label: "FakeSystemProxyClient.helper-mutations")
  private let healthCheckGate: DispatchSemaphore = .init(value: 0)
  private let webProxySetGate: DispatchSemaphore = .init(value: 0)
  private let watcherStartGate: DispatchSemaphore = .init(value: 0)
  private let callDelay: TimeInterval

  init(
    states: [String: ServiceState],
    isWatchingProcess: Bool = false,
    callDelay: TimeInterval = 0,
  ) {
    storedStates = states
    storedIsWatchingProcess = isWatchingProcess
    self.callDelay = callDelay
  }

  var states: [String: ServiceState] {
    lock.withLock { storedStates }
  }

  var isWatchingProcess: Bool {
    lock.withLock { storedIsWatchingProcess }
  }

  var legacyProxyReadCount: Int {
    lock.withLock { storedLegacyProxyReadCount }
  }

  var invalidationCount: Int {
    lock.withLock { storedInvalidationCount }
  }

  var failure: InjectedFailure? {
    get { lock.withLock { injectedFailures.first } }
    set {
      lock.withLock { injectedFailures = newValue.map { [$0] } ?? [] }
    }
  }

  var failures: [InjectedFailure] {
    get { lock.withLock { injectedFailures } }
    set { lock.withLock { injectedFailures = newValue } }
  }

  func healthCheck() throws {
    delayCallIfNeeded()
    let (generation, shouldSuspend) = lock.withLock {
      helperOperationGeneration &+= 1
      let value = suspendsNextHealthCheck
      suspendsNextHealthCheck = false
      return (helperOperationGeneration, value)
    }
    Thread.current.threadDictionary[helperOperationThreadKey] = generation
    if shouldSuspend {
      lock.withLock { isHealthCheckSuspended = true }
      healthCheckGate.wait()
      lock.withLock { isHealthCheckSuspended = false }
    }
    try lock.withLock {
      try failIfNeeded(.healthCheck, service: nil)
    }
  }

  func networkServices(usingLegacySelector: Bool) throws -> [String] {
    delayCallIfNeeded()
    if usingLegacySelector {
      return try lock.withLock {
        try failIfNeeded(.networkServicesLegacy, service: nil)
        return storedStates.keys.sorted()
      }
    }
    return try lock.withLock {
      try failIfNeeded(.networkServices, service: nil)
      return storedStates.keys.sorted()
    }
  }

  func webProxyState(for service: String, usingLegacySelector: Bool) throws -> SystemProxyEndpointSnapshot {
    delayCallIfNeeded()
    return try lock.withLock {
      if usingLegacySelector {
        storedLegacyProxyReadCount += 1
      }
      try failIfNeeded(.webProxyState, service: service)
      return try stateWithoutLock(for: service).web
    }
  }

  func secureWebProxyState(for service: String, usingLegacySelector: Bool) throws -> SystemProxyEndpointSnapshot {
    delayCallIfNeeded()
    return try lock.withLock {
      if usingLegacySelector {
        storedLegacyProxyReadCount += 1
      }
      try failIfNeeded(.secureWebProxyState, service: service)
      return try stateWithoutLock(for: service).secureWeb
    }
  }

  func restoreProxyConfiguration(_ snapshot: SystemProxyServiceSnapshot) throws {
    delayCallIfNeeded()
    try helperMutationQueue.sync {
      try lock.withLock {
        try requireCurrentHelperOperation()
        try failIfNeeded(.restoreProxyConfiguration, service: snapshot.service)
        storedStates[snapshot.service] = ServiceState(
          service: snapshot.service,
          web: snapshot.web,
          secureWeb: snapshot.secureWeb,
          bypassDomains: snapshot.bypassDomains,
        )
      }
    }
  }

  func proxyBypassDomains(for service: String) throws -> [String] {
    delayCallIfNeeded()
    return try lock.withLock {
      try failIfNeeded(.bypassDomains, service: service)
      return try stateWithoutLock(for: service).bypassDomains
    }
  }

  func setWebProxy(service: String, host: String, port: Int) throws {
    delayCallIfNeeded()
    try helperMutationQueue.sync {
      let shouldSuspend = lock.withLock {
        let value = suspendsNextWebProxySet
        suspendsNextWebProxySet = false
        return value
      }
      if shouldSuspend {
        webProxySetGate.wait()
      }
      try mutateOnHelperQueue(.setWebProxy, service: service) {
        $0.web.host = host
        $0.web.port = port
        $0.web.isEnabled = true
      }
    }
  }

  func setSecureWebProxy(service: String, host: String, port: Int) throws {
    delayCallIfNeeded()
    try mutate(.setSecureWebProxy, service: service) {
      $0.secureWeb.host = host
      $0.secureWeb.port = port
      $0.secureWeb.isEnabled = true
    }
  }

  func setWebProxyState(service: String, enabled: Bool) throws {
    delayCallIfNeeded()
    try mutate(.setWebProxyState, service: service) { $0.web.isEnabled = enabled }
  }

  func setSecureWebProxyState(service: String, enabled: Bool) throws {
    delayCallIfNeeded()
    try mutate(.setSecureWebProxyState, service: service) { $0.secureWeb.isEnabled = enabled }
  }

  func setProxyBypassDomains(service: String, domains: [String]) throws {
    delayCallIfNeeded()
    try mutate(.setBypassDomains, service: service) { $0.bypassDomains = domains }
  }

  func startWatchingProcess(pid _: Int32, proxyHost: String, proxyPort: Int) throws {
    delayCallIfNeeded()
    try helperMutationQueue.sync {
      let shouldSuspend = lock.withLock {
        let value = suspendsNextWatcherStart
        suspendsNextWatcherStart = false
        return value
      }
      if shouldSuspend {
        watcherStartGate.wait()
      }
      try lock.withLock {
        try requireCurrentHelperOperation()
        try failIfNeeded(.startWatchingProcess, service: nil)
        guard !proxyHost.isEmpty, proxyPort > 0 else {
          throw SystemProxyClientCallError(message: "Invalid proxy endpoint")
        }
        storedIsWatchingProcess = true
      }
    }
  }

  func stopWatchingProcess() throws {
    delayCallIfNeeded()
    try helperMutationQueue.sync {
      try lock.withLock {
        try requireCurrentHelperOperation()
        try failIfNeeded(.stopWatchingProcess, service: nil)
        storedIsWatchingProcess = false
      }
    }
  }

  func invalidate() {
    let shouldResumeHealthCheck = lock.withLock {
      storedInvalidationCount += 1
      return isHealthCheckSuspended
    }
    if shouldResumeHealthCheck {
      healthCheckGate.signal()
    }
  }

  func suspendNextHealthCheck() {
    lock.withLock { suspendsNextHealthCheck = true }
  }

  func suspendNextWebProxySet() {
    lock.withLock { suspendsNextWebProxySet = true }
  }

  func resumeWebProxySet() {
    webProxySetGate.signal()
  }

  func suspendNextWatcherStart() {
    lock.withLock { suspendsNextWatcherStart = true }
  }

  func resumeWatcherStart() {
    watcherStartGate.signal()
  }

  private func delayCallIfNeeded() {
    guard callDelay > 0 else { return }
    Thread.sleep(forTimeInterval: callDelay)
  }

  private func stateWithoutLock(for service: String) throws -> ServiceState {
    guard let state = storedStates[service] else {
      throw SystemProxyClientCallError(message: "Unknown service: \(service)")
    }
    return state
  }

  private func mutate(
    _ operation: Operation,
    service: String,
    _ update: (inout ServiceState) -> Void,
  ) throws {
    try helperMutationQueue.sync {
      try mutateOnHelperQueue(operation, service: service, update)
    }
  }

  private func mutateOnHelperQueue(
    _ operation: Operation,
    service: String,
    _ update: (inout ServiceState) -> Void,
  ) throws {
    try lock.withLock {
      try requireCurrentHelperOperation()
      try failIfNeeded(operation, service: service)
      guard var state = storedStates[service] else {
        throw SystemProxyClientCallError(message: "Unknown service: \(service)")
      }
      update(&state)
      storedStates[service] = state
    }
  }

  private func failIfNeeded(_ operation: Operation, service: String?) throws {
    guard
      let nextFailure = injectedFailures.first,
      nextFailure.operation == operation,
      nextFailure.service == service
    else { return }

    injectedFailures.removeFirst()
    throw SystemProxyClientCallError(message: "Injected \(operation) failure")
  }

  private func requireCurrentHelperOperation() throws {
    guard let generation = Thread.current.threadDictionary[helperOperationThreadKey] as? UInt else {
      return
    }
    guard generation == helperOperationGeneration else {
      throw SystemProxyClientCallError(message: "Superseded helper operation")
    }
  }
}
