import Foundation
import LensCoreKit
import NIOCore
import NIOPosix
import ProxyEngine
import Testing
@testable import Lens

@MainActor
struct ProxyCoordinatorTests {
  @Test
  func `going unattended sends on what a person's breakpoint held and stops pausing for it`() async throws {
    let coordinator = ProxyCoordinator()
    let rule = BreakpointRule(name: "Pause orders", matchPattern: "*/orders")
    coordinator.setRules(breakpoints: [rule])
    coordinator.setBreakpointsArmed(true)
    let engine = coordinator.breakpointEngine
    let id = UUID()
    let held = engine.publishInterception(
      interceptionId: id,
      transactionId: UUID(),
      phase: .request,
      rule: rule,
      method: "POST",
      url: "https://api.example.com/v1/orders",
      headers: [],
      body: Data("original".utf8),
      eventLoop: MultiThreadedEventLoopGroup.singleton.next(),
    )
    for _ in 0 ..< 50 where !engine.activeInterceptions.contains(where: { $0.id == id }) {
      await Task.yield()
    }

    coordinator.isAttended = false

    #expect(try await held.get().body == Data("original".utf8))
    #expect(engine.activeInterceptions.isEmpty)
    #expect(engine.matchingRule(fullURL: "https://api.example.com/v1/orders", method: "POST", phase: .request) == nil)

    coordinator.isAttended = true
    #expect(
      engine.matchingRule(fullURL: "https://api.example.com/v1/orders", method: "POST", phase: .request)?.id == rule.id
    )
  }

  @Test
  func `successful start publishes the advertised bound endpoint`() async throws {
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 9091))
    let coordinator = Self.makeCoordinator(servers: [server], localIPAddress: "192.168.20.4")

    let endpoint = try await coordinator.startProxy()

    #expect(endpoint == ProxyEndpoint(host: "192.168.20.4", port: 9091))
    #expect(coordinator.boundEndpoint == ProxyEndpoint(host: "0.0.0.0", port: 9091))
    #expect(coordinator.effectiveEndpoint == endpoint)
    #expect(server.startCount == 1)
  }

  @Test
  func `IPv6 wildcard uses an IPv6 advertised host and preserves its scope`() async throws {
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "::", port: 9091))
    let coordinator = Self.makeCoordinator(
      servers: [server],
      localIPAddress: "192.168.20.4",
      localIPv6Address: "fe80::1%en0",
    )

    let endpoint = try await coordinator.startProxy()

    #expect(endpoint == ProxyEndpoint(host: "fe80::1%en0", port: 9091))
    #expect(endpoint.urlAuthority == "[fe80::1%25en0]:9091")
  }

  @Test
  func `network refresh replaces a stale wildcard advertisement`() async throws {
    let server = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 9091))
    let localIPAddress = MutableIPAddress("192.168.20.4")
    var remainingServers = [server]
    let coordinator = ProxyCoordinator(
      advertisedHostProvider: { _ in localIPAddress.value },
      proxyServerFactory: { _, _, _, _, _ in remainingServers.removeFirst() },
    )
    try await coordinator.startProxy()

    localIPAddress.value = "10.0.0.8"
    let refreshed = coordinator.refreshAdvertisedEndpoint()

    #expect(refreshed == ProxyEndpoint(host: "10.0.0.8", port: 9091))
    #expect(coordinator.effectiveEndpoint == refreshed)
  }

  @Test
  func `concurrent starts share one listener`() async throws {
    let server = FakeProxyServer(
      boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090),
      suspendsStart: true,
    )
    let coordinator = Self.makeCoordinator(servers: [server])

    let first = Task { try await coordinator.startProxy() }
    await Self.waitUntil { server.startCount == 1 }
    let second = Task { try await coordinator.startProxy() }
    await Task.yield()
    server.resumeStart()

    let firstEndpoint = try await first.value
    let secondEndpoint = try await second.value
    #expect(firstEndpoint == secondEndpoint)
    #expect(server.startCount == 1)
  }

  @Test
  func `explicit stop then start replaces the listener endpoint`() async throws {
    let first = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    let second = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9092))
    let coordinator = Self.makeCoordinator(servers: [first, second])

    try await coordinator.startProxy()
    try await coordinator.stopProxy()
    let replacement = try await coordinator.startProxy()

    #expect(first.stopCount == 1)
    #expect(second.startCount == 1)
    #expect(replacement == ProxyEndpoint(host: "127.0.0.1", port: 9092))
    #expect(coordinator.effectiveEndpoint == replacement)
  }

  @Test
  func `stop keeps the endpoint until listener cleanup succeeds`() async throws {
    let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 9090)
    let server = FakeProxyServer(boundEndpoint: endpoint, suspendsStop: true)
    let coordinator = Self.makeCoordinator(servers: [server])
    try await coordinator.startProxy()

    let stop = Task { try await coordinator.stopProxy() }
    await Self.waitUntil { server.stopCount == 1 }
    #expect(coordinator.effectiveEndpoint == endpoint)

    server.resumeStop()
    try await stop.value
    #expect(coordinator.effectiveEndpoint == nil)
    #expect(coordinator.boundEndpoint == nil)
  }

  @Test
  func `stop failure retains listener ownership for a retry`() async throws {
    let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 9090)
    let server = FakeProxyServer(boundEndpoint: endpoint, stopError: FakeProxyServerError.stop)
    let coordinator = Self.makeCoordinator(servers: [server])
    try await coordinator.startProxy()

    do {
      try await coordinator.stopProxy()
      Issue.record("Expected the listener cleanup to fail")
    } catch {
      guard case ProxyCoordinatorError.stopFailed = error else {
        Issue.record("Unexpected error: \(error)")
        return
      }
    }

    #expect(coordinator.effectiveEndpoint == endpoint)
    server.stopError = nil
    try await coordinator.stopProxy()
    #expect(server.stopCount == 2)
    #expect(coordinator.effectiveEndpoint == nil)
  }

  @Test
  func `stop during a suspended start leaves no listener published or orphaned`() async throws {
    let server = FakeProxyServer(
      boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090),
      suspendsStart: true,
    )
    let coordinator = Self.makeCoordinator(servers: [server])

    let start = Task { try await coordinator.startProxy() }
    await Self.waitUntil { server.startCount == 1 }
    let stop = Task { try await coordinator.stopProxy() }
    await Task.yield()
    server.resumeStart()

    do {
      _ = try await start.value
      Issue.record("Expected the superseded start to be cancelled")
    } catch is CancellationError {
    }
    try await stop.value

    #expect(server.stopCount == 1)
    #expect(coordinator.boundEndpoint == nil)
    #expect(coordinator.effectiveEndpoint == nil)
  }

  @Test
  func `CA rotation waits for a pending start before creating a fresh listener`() async throws {
    let oldServer = FakeProxyServer(
      boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090),
      suspendsStart: true,
    )
    let freshServer = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9091))
    let coordinator = Self.makeCoordinator(servers: [oldServer, freshServer])
    let appState = AppState(coordinator: coordinator)

    let pendingStart = Task { try await appState.startProxy() }
    await Self.waitUntil { oldServer.startCount == 1 }
    let rotationStop = Task { try await appState.stopProxyForCARotation() }
    await Task.yield()
    oldServer.resumeStart()

    let oldEndpoint = try await pendingStart.value
    try await rotationStop.value
    let endpoint = try await appState.startProxy()

    #expect(oldEndpoint == ProxyEndpoint(host: "127.0.0.1", port: 9090))
    #expect(oldServer.stopCount == 1)
    #expect(freshServer.startCount == 1)
    #expect(endpoint == ProxyEndpoint(host: "127.0.0.1", port: 9091))
  }

  @Test
  func `failed start cleans up without publishing an endpoint`() async {
    let server = FakeProxyServer(
      boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9092),
      startError: FakeProxyServerError.start,
    )
    let coordinator = Self.makeCoordinator(servers: [server])

    do {
      try await coordinator.startProxy()
      Issue.record("Expected the listener to fail")
    } catch {
      #expect(error is FakeProxyServerError)
    }

    #expect(server.stopCount == 1)
    #expect(coordinator.effectiveEndpoint == nil)
  }

  @Test
  func `failed startup cleanup is retried before creating another listener`() async throws {
    let first = FakeProxyServer(
      boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090),
      startError: FakeProxyServerError.start,
      stopError: FakeProxyServerError.stop,
    )
    let second = FakeProxyServer(boundEndpoint: ProxyEndpoint(host: "127.0.0.1", port: 9092))
    let coordinator = Self.makeCoordinator(servers: [first, second])

    do {
      try await coordinator.startProxy()
      Issue.record("Expected startup cleanup to fail")
    } catch {
      guard case ProxyCoordinatorError.cleanupFailed = error else {
        Issue.record("Unexpected error: \(error)")
        return
      }
    }
    #expect(coordinator.effectiveEndpoint == nil)

    first.stopError = nil
    let endpoint = try await coordinator.startProxy()

    #expect(first.stopCount == 2)
    #expect(second.startCount == 1)
    #expect(endpoint == ProxyEndpoint(host: "127.0.0.1", port: 9092))
  }

  @Test
  func `start without a bound endpoint fails and cleans up the server`() async {
    let server = FakeProxyServer(boundEndpoint: nil)
    let coordinator = Self.makeCoordinator(servers: [server])

    do {
      try await coordinator.startProxy()
      Issue.record("Expected a missing endpoint failure")
    } catch {
      guard case ProxyCoordinatorError.missingBoundEndpoint = error else {
        Issue.record("Unexpected error: \(error)")
        return
      }
    }

    #expect(server.stopCount == 1)
    #expect(coordinator.effectiveEndpoint == nil)
  }

  private static func makeCoordinator(
    servers: [FakeProxyServer],
    localIPAddress: String = "127.0.0.1",
    localIPv6Address: String = "::1",
  ) -> ProxyCoordinator {
    var remainingServers = servers
    return ProxyCoordinator(
      advertisedHostProvider: { wildcardHost in
        wildcardHost.contains(":") ? localIPv6Address : localIPAddress
      },
      proxyServerFactory: { _, _, _, _, _ in
        remainingServers.removeFirst()
      },
    )
  }

  private static func waitUntil(_ predicate: @escaping @MainActor () -> Bool) async {
    for _ in 0 ..< 1000 {
      if predicate() {
        return
      }
      await Task.yield()
    }
    Issue.record("Timed out waiting for an asynchronous test condition")
  }
}

@MainActor
final class FakeProxyServer: ProxyServerControlling {
  let boundEndpoint: ProxyEndpoint?
  let certificateStore: CertificateStore? = nil
  let certificateAuthority: CertificateAuthority? = nil
  let certificateExporter: CertificateExporter? = nil

  var stopError: (any Error)?
  private let startError: (any Error)?
  private var suspendsStart: Bool
  private var suspendsStop: Bool
  private var startContinuation: CheckedContinuation<Void, Never>?
  private var stopContinuation: CheckedContinuation<Void, Never>?
  private(set) var startCount = 0
  private(set) var stopCount = 0

  init(
    boundEndpoint: ProxyEndpoint?,
    startError: (any Error)? = nil,
    stopError: (any Error)? = nil,
    suspendsStart: Bool = false,
    suspendsStop: Bool = false,
  ) {
    self.boundEndpoint = boundEndpoint
    self.startError = startError
    self.stopError = stopError
    self.suspendsStart = suspendsStart
    self.suspendsStop = suspendsStop
  }

  func start() async throws {
    startCount += 1
    if suspendsStart {
      await withCheckedContinuation { continuation in
        startContinuation = continuation
      }
    }
    if let startError {
      throw startError
    }
  }

  func stop() async throws {
    stopCount += 1
    if suspendsStop {
      await withCheckedContinuation { continuation in
        stopContinuation = continuation
      }
    }
    if let stopError {
      throw stopError
    }
  }

  func resumeStart() {
    suspendsStart = false
    startContinuation?.resume()
    startContinuation = nil
  }

  func resumeStop() {
    suspendsStop = false
    stopContinuation?.resume()
    stopContinuation = nil
  }
}

private enum FakeProxyServerError: Error {
  case start
  case stop
}

@MainActor
final class MutableIPAddress {
  var value: String

  init(_ value: String) {
    self.value = value
  }
}
