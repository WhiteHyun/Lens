import Foundation
import LensCoreKit
import LensFoundation
import ProxyEngine
import Testing

@MainActor
struct ProxyCoordinatorCoreClientTests {
  private func capture(_ store: TrafficStore) async throws -> UUID {
    let id = UUID()
    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/items")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    for _ in 0 ..< 50 where store.transaction(byId: id) == nil {
      await Task.yield()
    }
    return try #require(store.transaction(byId: id)?.id)
  }

  @Test
  func `capture commands change the traffic store`() async throws {
    let core = ProxyCoordinator()
    let client: any CoreClient = core
    let first = try await capture(core.trafficStore)
    let second = try await capture(core.trafficStore)

    client.setHighlightColor(.red, forTransaction: first)
    #expect(core.trafficStore.transaction(byId: first)?.highlightColor == .red)
    client.setHighlightColor(nil, forTransaction: first)
    #expect(core.trafficStore.transaction(byId: first)?.highlightColor == nil)

    let delete = UUID()
    #expect(await client.deleteTransactions([first], removal: delete)
      == TrafficRemovalResult(requests: 1, restorable: [delete]))
    #expect(core.trafficStore.transactions.map(\.id) == [second])
    #expect(await client.restoreTraffic(delete))
    #expect(core.trafficStore.transactions.map(\.id) == [first, second])

    client.setCapturePaused(true)
    #expect(core.trafficStore.isPaused)
    client.setCapturePaused(false)
    #expect(!core.trafficStore.isPaused)

    let clear = UUID()
    #expect(await client.clearTraffic(nil, removal: clear) == TrafficRemovalResult(requests: 2, restorable: [clear]))
    #expect(core.trafficStore.transactions.isEmpty)
    #expect(await client.restoreTraffic(clear))
    #expect(await !client.restoreTraffic(clear))
    #expect(core.trafficStore.transactions.map(\.id) == [first, second])
  }

  @Test
  func `a clear started with Task.immediate is done when the call returns`() async throws {
    let core = ProxyCoordinator()
    let client: any CoreClient = core
    _ = try await capture(core.trafficStore)

    let clear = Task.immediate { await client.clearTraffic(nil, removal: UUID()) }
    #expect(core.trafficStore.transactions.isEmpty)
    #expect(await clear.value?.requests == 1)
  }

  @Test
  func `inspected hosts reach the running listener without a restart`() async throws {
    var listener: FakeListener?
    let core = ProxyCoordinator(proxyServerFactory: { configuration, _, _, _, _ in
      let made = FakeListener(port: configuration.port, failure: nil)
      listener = made
      return made
    })
    let client: any CoreClient = core

    client.setInspectedHosts(["early.test"])
    #expect(core.inspectedHosts == ["early.test"])
    #expect(listener == nil)

    try await core.startProxy()
    #expect(core.proxyListener.configuration?.inspectedHosts == ["early.test"])
    let generation = core.lifecycleGeneration

    client.setInspectedHosts(["api.lens.test"])
    #expect(listener?.inspectedHosts == ["api.lens.test"])
    #expect(core.proxyListener.configuration?.inspectedHosts == ["api.lens.test"])
    #expect(core.lifecycleGeneration == generation)
    try await core.stopProxy()
  }

  @Test
  func `inspected hosts changed while the listener starts reach it`() async throws {
    var listener: FakeListener?
    let gate = AsyncStream<Void>.makeStream()
    let core = ProxyCoordinator(proxyServerFactory: { configuration, _, _, _, _ in
      let made = FakeListener(port: configuration.port, failure: nil, startGate: gate.stream)
      listener = made
      return made
    })
    let client: any CoreClient = core
    client.setInspectedHosts(["early.test"])

    let start = Task { try await core.startProxy() }
    for _ in 0 ..< 50 where listener == nil {
      await Task.yield()
    }
    #expect(listener != nil)
    client.setInspectedHosts(["early.test", "late.test"])
    gate.continuation.finish()
    _ = try await start.value

    #expect(listener?.inspectedHosts == ["early.test", "late.test"])
    #expect(core.inspectedHosts == ["early.test", "late.test"])
    #expect(core.proxyListener.configuration?.inspectedHosts == ["early.test", "late.test"])
    try await core.stopProxy()
  }

  @Test
  func `arming breakpoints reaches the engine`() {
    let core = ProxyCoordinator()
    let client: any CoreClient = core

    client.setBreakpointsArmed(true)
    #expect(core.breakpointEngine.isArmed)
    client.setBreakpointsArmed(false)
    #expect(!core.breakpointEngine.isArmed)
  }
}

@MainActor
struct ProxyCoordinatorTrafficFeedTests {
  @Test
  func `the feed sends the capture, then each change, and bodies on request`() async throws {
    let core = ProxyCoordinator()
    let client: any CoreClient = core
    let mirror = TrafficStore()
    let first = UUID()
    try core.trafficStore.recordNewRequest(
      id: first,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/a")),
      host: "api.example.com",
      headers: [],
      body: Data("payload".utf8),
      isHTTPS: true,
      requestSentTime: .now,
    )
    for _ in 0 ..< 50 where core.trafficStore.transaction(byId: first) == nil {
      await Task.yield()
    }

    let feed = Task {
      for await batch in client.trafficBatches() {
        mirror.apply(batch)
      }
    }
    defer { feed.cancel() }
    for _ in 0 ..< 200 where mirror.transactions.isEmpty {
      await Task.yield()
    }
    #expect(mirror.transactions.map(\.id) == [first])

    client.setHighlightColor(.purple, forTransaction: first)
    client.setCapturePaused(true)
    let deadline = ContinuousClock.now + .seconds(2)
    while !mirror.isPaused, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(mirror.transaction(byId: first)?.highlightColor == .purple)
    #expect(mirror.isPaused)

    let bodies = try #require(await client.bodies(for: first))
    #expect(bodies.requestBody == Data("payload".utf8))
    #expect(mirror.attachBodies(bodies, to: first))
  }
}

@MainActor
struct ProxyCoordinatorBreakpointQueueTests {
  @Test
  func `the queue feed follows the armed switch`() async {
    let core = ProxyCoordinator()
    let client: any CoreClient = core
    let mirror = BreakpointEngine()
    let feed = Task {
      for await snapshot in client.breakpointQueue() {
        mirror.applyMirror(snapshot)
      }
    }
    defer { feed.cancel() }

    client.setBreakpointsArmed(true)
    for _ in 0 ..< 200 where !mirror.isArmed {
      await Task.yield()
    }
    #expect(mirror.isArmed)
    #expect(mirror.activeInterceptions.isEmpty)

    client.setBreakpointsArmed(false)
    for _ in 0 ..< 200 where mirror.isArmed {
      await Task.yield()
    }
    #expect(!mirror.isArmed)
  }
}
