import CloudKit
import Foundation
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensSync
import SyncClient
import Synchronization
import Testing
@testable import LensCoreKit
@testable import ProxyEngine

@MainActor
final class FakeListener: ProxyServerControlling {
  let port: Int
  let failure: (any Error)?
  var boundEndpoint: ProxyEndpoint?
  let certificateAuthority: CertificateAuthority? = nil
  private(set) var inspectedHosts: [String]?
  private let startGate: AsyncStream<Void>?

  init(port: Int, failure: (any Error)?, startGate: AsyncStream<Void>? = nil) {
    self.port = port
    self.failure = failure
    self.startGate = startGate
  }

  func start() async throws {
    if let startGate {
      for await _ in startGate {
      }
    }
    if let failure {
      throw failure
    }
    boundEndpoint = ProxyEndpoint(host: "127.0.0.1", port: port)
  }

  func stop() async throws {
    boundEndpoint = nil
  }

  func updateInspectedHosts(_ hosts: [String]) {
    inspectedHosts = hosts
  }
}

@MainActor
struct CoreSocketTests {
  private struct NoCapture: TrafficSnapshotProvider {
    func snapshot() async -> TrafficSnapshot {
      TrafficSnapshot(
        status: LensStatus(
          appVersion: "test",
          isProxyRunning: false,
          proxyEndpoint: nil,
          isCapturePaused: false,
          isRecording: false,
          captureLimitBytes: 0,
        ),
        redaction: RedactionPolicy(isEnabled: true, extraHeaderNames: []),
        transactions: [],
      )
    }

    func version() async -> Int {
      0
    }
  }

  private let path = NSTemporaryDirectory() + "core-\(UUID().uuidString.prefix(8)).sock"

  private func serve(_ core: ProxyCoordinator, appSignature: PeerSignature? = PeerSignature(requirement: "always"))
    throws -> MCPSocketServer {
    let server = MCPSocketServer(
      path: path,
      appVersion: "test",
      toolbox: MCPToolbox(snapshots: NoCapture()),
      appSignature: appSignature,
      appSession: CoreAppSession.handler(core: core),
    )
    try server.start()
    return server
  }

  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0 ..< 400 where !condition() {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  @Test
  func `commands reach the core and its capture streams back with bodies`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    let id = UUID()
    try core.trafficStore.recordNewRequest(
      id: id,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      headers: [("Content-Type", "application/json")],
      body: Data([0x7B, 0x0A, 0x00, 0x7D]),
      isHTTPS: true,
      requestSentTime: .now,
    )

    let mirror = TrafficStore()
    let feed = Task {
      for await batch in remote.trafficBatches() {
        mirror.apply(batch)
      }
    }
    defer { feed.cancel() }
    await waitUntil { mirror.transaction(byId: id) != nil }
    let row = try #require(mirror.transaction(byId: id))
    #expect(row.requestHeaders.first?.0 == "Content-Type")
    #expect(!row.bodiesLoaded)

    let bodies = try #require(await remote.bodies(for: id))
    #expect(bodies.requestBody == Data([0x7B, 0x0A, 0x00, 0x7D]))
    #expect(mirror.attachBodies(bodies, to: id))

    remote.setHighlightColor(.orange, forTransaction: id)
    remote.setBreakpointsArmed(true)
    await waitUntil { mirror.transaction(byId: id)?.highlightColor == .orange && core.breakpointEngine.isArmed }
    #expect(core.breakpointEngine.isArmed)
    #expect(mirror.transaction(byId: id)?.highlightColor == .orange)

    #expect(await remote.clearTraffic(nil, removal: UUID())?.requests == 1)
    await waitUntil { mirror.transactions.isEmpty }
    #expect(core.trafficStore.transactions.isEmpty)
  }

  private func capture(_ paths: [String], in core: ProxyCoordinator) async throws -> [UUID] {
    var ids = [UUID]()
    for path in paths {
      let id = UUID()
      ids.append(id)
      try core.trafficStore.recordNewRequest(
        id: id,
        method: "GET",
        url: #require(URL(string: "https://api.example.com/\(path)")),
        host: "api.example.com",
        headers: [],
        body: Data(path.utf8),
        isHTTPS: true,
        requestSentTime: .now,
      )
    }
    await waitUntil { ids.allSatisfy { core.trafficStore.transaction(byId: $0) != nil } }
    return ids
  }

  @Test
  func `what is cleared and deleted over the socket comes back over it`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }
    let mirror = TrafficStore()
    let feed = Task {
      for await batch in remote.trafficBatches() {
        mirror.apply(batch)
      }
    }
    defer { feed.cancel() }

    let old = try await capture(["1", "2", "3"], in: core)
    let clear = UUID()
    #expect(await remote.clearTraffic(nil, removal: clear) == TrafficRemovalResult(requests: 3, restorable: [clear]))
    let new = try await capture(["4", "5"], in: core)
    let delete = UUID()
    #expect(await remote.deleteTransactions([new[0]], removal: delete)
      == TrafficRemovalResult(requests: 1, restorable: [clear, delete]))
    await waitUntil { mirror.transactions.map(\.id) == [new[1]] }

    #expect(await remote.restoreTraffic(delete))
    #expect(await remote.restoreTraffic(clear))
    #expect(await !remote.restoreTraffic(clear))
    await waitUntil { mirror.transactions.count == 5 }
    #expect(mirror.transactions.map(\.id) == old + new)
    #expect(mirror.transactions.map(\.sequenceNumber) == [1, 2, 3, 4, 5])
    #expect(await remote.bodies(for: old[1])?.requestBody == Data("2".utf8))

    let device = UUID()
    #expect(await remote.clearTraffic([old[0]], removal: device)
      == TrafficRemovalResult(requests: 1, restorable: [device]))
    #expect(core.trafficStore.transactions.map(\.id) == Array(old.dropFirst()) + new)
  }

  @Test
  func `a clear and its undo reach the core in the order the app made them`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }
    let ids = try await capture(["1", "2"], in: core)

    let removal = UUID()
    let clear = Task.immediate { await remote.clearTraffic(nil, removal: removal) }
    let restore = Task.immediate { await remote.restoreTraffic(removal) }
    #expect(await clear.value?.restorable == [removal])
    #expect(await restore.value)
    #expect(core.trafficStore.transactions.map(\.id) == ids)
  }

  @Test
  func `the core lets go of cleared and deleted requests when the app leaves`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    let ids = try await capture(["cleared", "deleted", "kept"], in: core)
    weak var cleared = core.trafficStore.transaction(byId: ids[0])
    weak var deleted = core.trafficStore.transaction(byId: ids[1])
    let clear = UUID()
    let delete = UUID()
    _ = await remote.clearTraffic([ids[0]], removal: clear)
    _ = await remote.deleteTransactions([ids[1]], removal: delete)
    #expect(cleared != nil)
    #expect(deleted != nil)

    remote.disconnect()
    await waitUntil { cleared == nil && deleted == nil }
    #expect(cleared == nil)
    #expect(deleted == nil)
    #expect(!core.restoreTraffic(clear))
    #expect(!core.restoreTraffic(delete))
    #expect(core.trafficStore.transactions.map(\.id) == [ids[2]])
  }

  @Test
  func `the core answers search conditions for the rows the app asks about`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    let ids = [UUID(), UUID()]
    for (index, id) in ids.enumerated() {
      try core.trafficStore.recordNewRequest(
        id: id,
        method: "POST",
        url: #require(URL(string: "https://api.example.com/orders/\(index)")),
        host: "api.example.com",
        headers: [("Content-Type", "application/json")],
        body: Data(#"{"order":\#(index)}"#.utf8),
        isHTTPS: true,
        requestSentTime: .now,
      )
      await waitUntil { core.trafficStore.transaction(byId: id) != nil }
      core.trafficStore.recordResponse(
        transactionId: id,
        statusCode: 200,
        statusMessage: "OK",
        headers: [("Content-Type", "application/json")],
        body: Data((index == 0 ? #"{"error_code":"E42"}"# : #"{"ok":true}"#).utf8),
      )
    }
    await waitUntil { ids.allSatisfy { core.trafficStore.transaction(byId: $0)?.responseBody != nil } }

    let conditions = FilterQueryLanguage.parse("resp-body~error_code req-header:content-type url=~/orders/1$ body!~order")
      .searchConditions
    #expect(conditions.count == 4)
    let matches = try #require(await remote.searchMatches(conditions, in: [ids[1], UUID(), ids[0]]))

    #expect(matches == [
      TrafficSearchMatch(id: ids[1], answers: [.notMet, .met, .met, .notMet]),
      TrafficSearchMatch(id: ids[0], answers: [.met, .met, .notMet, .notMet]),
    ])
  }

  @Test
  func `a comparison the core could not finish crosses the socket as unfinished`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    let id = UUID()
    try core.trafficStore.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/feed")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    await waitUntil { core.trafficStore.transaction(byId: id) != nil }
    core.trafficStore.recordResponse(
      transactionId: id,
      statusCode: 200,
      statusMessage: "OK",
      headers: [("Content-Type", "text/plain")],
      body: Data((String(repeating: "z", count: 40) + "!").utf8),
    )
    await waitUntil { core.trafficStore.transaction(byId: id)?.responseBody != nil }

    let conditions = FilterQueryLanguage.parse("resp-body!=~(z+)+$ resp-body~zzz").searchConditions
    let matches = try #require(await remote.searchMatches(conditions, in: [id]))

    #expect(matches == [TrafficSearchMatch(id: id, answers: [.unfinished, .met])])
  }

  @Test
  func `devices that ask to use the proxy stream to the app, which answers`() async throws {
    let core = ProxyCoordinator(clientAccess: ClientAccess(allowedHardware: ["one", "two"]))
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    var mirrored: ProxyDevices?
    let feed = Task {
      for await devices in remote.proxyDevices() {
        mirrored = devices
      }
    }
    defer { feed.cancel() }
    var saved: Set<String>?
    core.keepProxyDevices(in: ProxyDeviceStore(load: { ["one"] }, save: { saved = $0 }))
    await waitUntil { mirrored?.allowedCount == 1 }
    #expect(mirrored == ProxyDevices(allowedCount: 1))

    #expect(!core.clientAccess.admits(address: "192.0.2.12", headers: []))
    await waitUntil { mirrored?.waiting.isEmpty == false }
    #expect(mirrored == ProxyDevices(waiting: [ProxyDevice(address: "192.0.2.12")], allowedCount: 1))
    remote.answerProxyDevice("192.0.2.12", allows: true)
    await waitUntil { mirrored?.allowedCount == 2 }
    #expect(mirrored == ProxyDevices(allowedCount: 2))
    #expect(saved == ["one"])

    remote.forgetProxyDevices()
    await waitUntil { mirrored?.allowedCount == 0 }
    #expect(mirrored == ProxyDevices())
    #expect(saved == [])
  }

  @Test
  func `Map Local match counts stream to the app, which can start them over`() async throws {
    let core = ProxyCoordinator()
    let once = MapLocalRule(
      name: "Once",
      matchPattern: "*/login",
      responseSource: .inlineBody,
      responseBody: "{}",
      matchLimit: 1,
    )
    core.setRules(mapLocal: [once])
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    var mirrored: [UUID: MapLocalMatchCount]?
    let feed = Task {
      for await counts in remote.mapLocalMatchCounts() {
        mirrored = counts
      }
    }
    defer { feed.cancel() }
    await waitUntil { mirrored != nil }
    #expect(mirrored == [:])

    #expect(core.mapLocalEngine.claimMatchingRule(fullURL: "https://example.com/login", method: "POST") != nil)
    await waitUntil { mirrored?[once.id] != nil }
    #expect(mirrored == [once.id: MapLocalMatchCount(used: 1, limit: 1)])
    #expect(await remote.currentMapLocalMatchCounts() == [once.id: MapLocalMatchCount(used: 1, limit: 1)])

    remote.resetMapLocalMatchCounts([once.id])
    await waitUntil { mirrored?.isEmpty == true }
    #expect(core.mapLocalEngine.matchesLeft(for: once) == 1)
  }

  @Test
  func `the queue streams the armed switch and a repeat reports the core's answer`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    let mirror = BreakpointEngine()
    let feed = Task {
      for await snapshot in remote.breakpointQueue() {
        mirror.applyMirror(snapshot)
      }
    }
    defer { feed.cancel() }
    core.setBreakpointsArmed(true)
    await waitUntil { mirror.isArmed }
    #expect(mirror.isArmed)
    core.setBreakpointsArmed(false)
    #expect(await remote.currentBreakpointQueue().isArmed == false)

    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "",
      method: "GET",
      urlString: "https://api.example.com/items",
    )
    let failure = await remote.sendRequest(request, appliesRules: true, transactionID: UUID())
    #expect(failure == ProxyCoordinatorError.proxyNotRunning.errorDescription)
  }

  @Test
  func `an app the core doesn't recognize is turned away`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core, appSignature: .lens(bundleID: "com.whitehyun.Lens", teamID: "2ZQR76M3UH"))
    defer { server.stop() }

    await #expect(throws: RemoteCoreClient.ConnectError.self) {
      _ = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    }
  }

  @Test
  func `an app from another build doesn't drive this core`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }

    await #expect(throws: RemoteCoreClient.ConnectError.incompatible) {
      _ = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test", revision: CoreProtocol.revision + 1)
    }
  }

  @Test
  func `the app hears when the core goes away`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    var lost = false
    remote.onDisconnect = { lost = true }
    let feed = Task {
      for await _ in remote.trafficBatches() {
      }
    }
    server.stop()
    await waitUntil { lost }
    #expect(lost)
    await feed.value
    #expect(await remote.bodies(for: UUID()) == nil)
    #expect(await remote.searchMatches(FilterQueryLanguage.parse("resp-body~a").searchConditions, in: [UUID()]) == nil)
  }

  @Test
  func `dropping the client closes its connection`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }
    var remote: RemoteCoreClient? = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    weak let dropped = remote
    remote = nil
    #expect(dropped == nil)
    let next = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    next.disconnect()
  }

  @Test
  func `recording events and the full capture carry the bodies`() async throws {
    let core = ProxyCoordinator()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    let recording = remote.recordingEvents()
    _ = await remote.fullCapture()
    let id = UUID()
    let body = Data([0x00, 0x0A, 0x7B])
    try core.trafficStore.recordNewRequest(
      id: id,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/upload")),
      host: "api.example.com",
      headers: [("Content-Type", "application/octet-stream")],
      body: body,
      isHTTPS: true,
      requestSentTime: .now,
    )
    await waitUntil { core.trafficStore.transaction(byId: id) != nil }

    await recording.finish()
    var received = [RecordingEvent]()
    for await event in recording.events {
      received.append(event)
    }
    #expect(received.count == 1)
    guard case let .request(row, requestBody) = received.first else {
      Issue.record("Expected the request event")
      return
    }
    #expect(row.id == id)
    #expect(requestBody == body)

    let capture = await remote.fullCapture()
    #expect(capture.map(\.row.id) == [id])
    #expect(capture.first?.requestBody == body)
    let copy = try HttpTransaction(copying: #require(capture.first))
    #expect(copy.requestBody == body)
    #expect(copy.method == "POST")
  }

  @Test
  func `the capture comes a page of bodies at a time`() async throws {
    let core = ProxyCoordinator()
    var ids = [UUID]()
    for path in ["a", "b", "c"] {
      let id = UUID()
      ids.append(id)
      try core.trafficStore.recordNewRequest(
        id: id,
        method: "PUT",
        url: #require(URL(string: "https://api.example.com/\(path)")),
        host: "api.example.com",
        headers: [],
        body: Data("1234".utf8),
        isHTTPS: true,
        requestSentTime: .now,
      )
    }
    await waitUntil { core.trafficStore.transactions.count == 3 }

    let first = core.capturePage(after: nil, byteBudget: 5)
    #expect(first.bodies.map(\.row.id) == Array(ids.prefix(2)))
    let next = try #require(first.next)
    let second = core.capturePage(after: next, byteBudget: 5)
    #expect(second.bodies.map(\.row.id) == [ids[2]])
    #expect(second.next == nil)

    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }
    #expect(await remote.fullCapture().map(\.row.id) == ids)
  }

  @Test
  func `cleared requests that come back between two pages repeat nothing`() async throws {
    let core = ProxyCoordinator()
    _ = try await capture(["a", "b", "c"], in: core)
    let clear = UUID()
    _ = core.clearTraffic(nil, removal: clear)
    let ids = try await capture(["d", "e", "f"], in: core)

    let first = core.capturePage(after: nil, byteBudget: 1)
    #expect(first.bodies.map(\.row.id) == [ids[0]])
    #expect(core.restoreTraffic(clear))
    let second = core.capturePage(after: first.next, byteBudget: 1)
    #expect(second.bodies.map(\.row.id) == [ids[1]])

    _ = core.deleteTransactions([ids[1]], removal: UUID())
    let third = core.capturePage(after: second.next, byteBudget: 1)
    #expect(third.bodies.map(\.row.id) == [ids[2]])
    #expect(third.next == nil)
  }

  @Test
  func `the probe watch sees matching requests while capture is paused`() async throws {
    let core = ProxyCoordinator()
    core.setCapturePaused(true)
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    let started = Date()
    let probe = try #require(URL(string: "https://probe.example.com/lens/abc"))
    let rows = try remote.watchProbe(CaptureProbeMatcher(
      startedAt: started,
      httpURL: #require(URL(string: "http://probe.example.com/lens/abc")),
      httpsURL: probe,
      requiresRemoteClient: true,
      endpointHost: "192.168.1.42",
    ))
    _ = await remote.fullCapture()
    for (url, client) in [(probe, "127.0.0.1"), (probe, "192.168.1.80")] {
      core.trafficStore.recordNewRequest(
        id: UUID(),
        method: "GET",
        url: url,
        host: "probe.example.com",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: started.addingTimeInterval(1),
        clientAddress: client,
      )
    }

    var iterator = rows.makeAsyncIterator()
    let row = await iterator.next()
    #expect(row?.clientAddress == "192.168.1.80")
    #expect(core.trafficStore.transactions.isEmpty)
  }

  @Test
  func `a new probe watch replaces the last and a stopped one leaves the store`() async throws {
    let core = ProxyCoordinator()
    let matcher = try CaptureProbeMatcher(
      startedAt: .distantPast,
      httpURL: #require(URL(string: "http://probe.example.com/lens/abc")),
      httpsURL: #require(URL(string: "https://probe.example.com/lens/abc")),
      requiresRemoteClient: false,
      endpointHost: "127.0.0.1",
    )
    let first = core.watchProbe(matcher)
    let second = core.watchProbe(matcher)
    for await _ in first {
    }
    #expect(core.trafficStore.verificationObserver != nil)

    let consumer = Task {
      for await _ in second {
      }
    }
    try await Task.sleep(for: .milliseconds(20))
    consumer.cancel()
    await waitUntil { core.trafficStore.verificationObserver == nil }
    #expect(core.trafficStore.verificationObserver == nil)
  }

  private struct PortTaken: Error, CustomStringConvertible {
    var description: String {
      "bind(descriptor:ptr:bytes:): Address already in use (errno: 48) EADDRINUSE"
    }
  }

  private func proxyCore(failing failure: (any Error)? = nil) -> ProxyCoordinator {
    ProxyCoordinator(proxyServerFactory: { configuration, _, _, _, _ in
      FakeListener(port: configuration.port, failure: failure)
    })
  }

  @Test
  func `the app starts and stops the core's proxy and follows its listener`() async throws {
    let core = proxyCore()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }
    #expect(!remote.proxyListener.isRunning)

    var configuration = ProxyConfiguration()
    configuration.port = 9123
    let endpoint = try await remote.startProxy(with: configuration)
    #expect(endpoint == ProxyEndpoint(host: "127.0.0.1", port: 9123))
    #expect(remote.proxyListener.bound == endpoint)
    #expect(remote.proxyListener.configuration?.port == 9123)

    try await remote.stopProxy()
    #expect(!remote.proxyListener.isRunning)

    try await core.startProxy()
    await waitUntil { remote.proxyListener.isRunning }
    #expect(remote.proxyListener.bound?.port == 9123)
  }

  @Test
  func `an app that connects sees a proxy that already runs`() async throws {
    let core = proxyCore()
    try await core.startProxy()
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }
    #expect(remote.proxyListener == core.proxyListener)
  }

  @Test
  func `a refresh keeps the address and the listener stops with the core`() async throws {
    let core = proxyCore()
    let server = try serve(core)
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }
    let endpoint = try await remote.startProxy(with: ProxyConfiguration())

    #expect(remote.refreshAdvertisedEndpoint() == endpoint)
    await waitUntil {
      core.proxyListener.generation == remote.proxyListener.generation && remote.proxyListener.advertised == endpoint
    }
    #expect(remote.proxyListener == core.proxyListener)

    server.stop()
    await waitUntil { !remote.proxyListener.isRunning }
    #expect(!remote.proxyListener.isRunning)
  }

  @Test
  func `a failed start carries the core's error`() async throws {
    let core = proxyCore(failing: PortTaken())
    let server = try serve(core)
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    do {
      _ = try await remote.startProxy(with: ProxyConfiguration())
      Issue.record("The start should fail")
    } catch {
      #expect("\(error)".contains("EADDRINUSE"))
      #expect((error as? CoreFailure)?.isExplained == false)
    }
    #expect(!remote.proxyListener.isRunning)
  }

  @Test
  func `the certificate's fingerprint and PEM come from its DER bytes`() {
    let certificate = ProxyCertificate(der: Data("abc".utf8))
    #expect(certificate.sha256Fingerprint == "BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD")
    #expect(certificate.pem == "-----BEGIN CERTIFICATE-----\nYWJj\n-----END CERTIFICATE-----\n")
  }
}

@MainActor
struct CoreHostTests {
  private let path = NSTemporaryDirectory() + "host-\(UUID().uuidString.prefix(8)).sock"

  @Test
  func `the host serves the app and quits once idle`() async throws {
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      idleTimeout: .milliseconds(300),
    )
    var quit = false
    host.onIdle = { quit = true }
    try host.start()
    defer { host.stop() }

    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    remote.setBreakpointsArmed(true)
    for _ in 0 ..< 200 where !host.coordinator.breakpointEngine.isArmed {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(host.coordinator.breakpointEngine.isArmed)

    try await Task.sleep(for: .milliseconds(700))
    #expect(!quit)

    remote.disconnect()
    for _ in 0 ..< 300 where !quit {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(quit)
  }

  @Test
  func `agents' calls only the app answers go to the connected app`() async throws {
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
    )
    try host.start()
    defer { host.stop() }

    #expect(await host.toolbox.call("list_rules", arguments: [:]).requiresApp)

    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    remote.serveToolCalls { call in
      ToolResult(texts: ["the app ran \(call.tool) for \(call.client?.name ?? "nobody")"])
    }
    _ = await remote.currentBreakpointQueue()

    let result = await host.toolbox.call(
      "list_rules",
      arguments: [:],
      client: ClientIdentity(name: "claude-code", version: "2"),
    )
    #expect(result.texts == ["the app ran list_rules for claude-code"])
    remote.recordingStateChanged(true)
    _ = await remote.currentBreakpointQueue()
    let status = try await JSONValue.decode(#require(host.toolbox.call("get_status", arguments: [:]).texts.first))
    #expect(status["capture"]?["recording"] == true)

    remote.serveToolCalls { _ in
      try? await Task.sleep(for: .seconds(30))
      return ToolResult(texts: ["too late"])
    }
    async let unanswered = host.toolbox.call("create_rule", arguments: [:])
    try await Task.sleep(for: .milliseconds(50))
    remote.disconnect()
    let lost = await unanswered
    #expect(lost.isError && !lost.requiresApp)

    for _ in 0 ..< 200 where await !(host.toolbox.call("list_rules", arguments: [:]).requiresApp) {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await host.toolbox.call("list_rules", arguments: [:]).requiresApp)
  }

  @Test
  func `with no app the core runs the live tools itself and people's breakpoints pass through`() async throws {
    let coordinator = ProxyCoordinator(proxyServerFactory: { configuration, _, _, _, _ in
      FakeListener(port: configuration.port, failure: nil)
    })
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      coordinator: coordinator,
    )
    try host.start()
    defer { host.stop() }

    let started = await host.toolbox.call("start_proxy", arguments: [:])
    #expect(!started.isError, "\(started.texts)")
    #expect(coordinator.boundEndpoint != nil)
    #expect(host.activity.entries.first?.action == "Start the proxy")
    #expect(await host.toolbox.call("delete_rule", arguments: ["id": .string(UUID().uuidString)]).requiresApp)
    #expect(await host.toolbox.call("set_system_proxy", arguments: ["enabled": true]).requiresApp)

    let rule = BreakpointRule(name: "Checkout", matchPattern: "*/checkout")
    coordinator.setRules(breakpoints: [rule])
    coordinator.setBreakpointsArmed(true)
    #expect(coordinator.breakpointEngine.matchingRule(
      fullURL: "https://shop.example.com/checkout",
      method: "GET",
      phase: .request,
    ) == nil)
    let status = try await JSONValue.decode(#require(host.toolbox.call("get_status", arguments: [:]).texts.first))
    #expect(status["breakpoints"]?["note"] != nil)

    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    #expect(coordinator.breakpointEngine.matchingRule(
      fullURL: "https://shop.example.com/checkout",
      method: "GET",
      phase: .request,
    )?.id == rule.id)
    #expect(await host.toolbox.call("stop_proxy", arguments: [:]).requiresApp)
    #expect(coordinator.boundEndpoint != nil)
    remote.disconnect()
    for _ in 0 ..< 200 where coordinator.isAttended {
      try await Task.sleep(for: .milliseconds(5))
    }

    let stopped = await host.toolbox.call("stop_proxy", arguments: [:])
    #expect(!stopped.isError, "\(stopped.texts)")
    #expect(coordinator.boundEndpoint == nil)
  }

  @Test
  func `the core replays for an agent once it can ask, and the app sees what it did`() async throws {
    let suite = "lens.corehost.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let canAsk = Mutex(false)
    var asked = [MCPNetworkApproval.Prompt]()
    let coordinator = ProxyCoordinator(proxyServerFactory: { configuration, _, _, _, _ in
      FakeListener(port: configuration.port, failure: nil)
    })
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      switches: MCPSwitches(isEnabled: { true }, allowsControl: { true }, offersFullTools: { true }),
      approvalDefaults: defaults,
      approvalPresenter: MCPNetworkApproval.Presenter(
        present: { prompt, respond in
          asked.append(prompt)
          respond(.deny)
        },
        dismiss: {
        },
      ),
      canAskForApproval: { canAsk.withLock { $0 } },
      coordinator: coordinator,
    )
    try host.start()
    defer { host.stop() }
    let id = UUID()
    try coordinator.trafficStore.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/items")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    for _ in 0 ..< 200 where coordinator.trafficStore.transaction(byId: id) == nil {
      try await Task.sleep(for: .milliseconds(5))
    }
    _ = await host.toolbox.call("start_proxy", arguments: [:])
    let arguments: JSONValue = ["id": .string(id.uuidString)]

    #expect(await host.toolbox.call("replay_transaction", arguments: arguments).requiresApp)
    #expect(asked.isEmpty)

    canAsk.withLock { $0 = true }
    let refused = await host.toolbox.call("replay_transaction", arguments: arguments)
    #expect(refused.isError && !refused.requiresApp)
    #expect(refused.texts.first?.contains("denied") == true)
    #expect(asked.map(\.request?.host) == ["api.example.com"])
    #expect(await host.toolbox.call("send_request", arguments: ["request_id": .string(UUID().uuidString)]).requiresApp)

    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }
    var iterator = remote.mcpActivity().makeAsyncIterator()
    let entries = try #require(await iterator.next())
    #expect(entries.first?.action.hasPrefix("Replay GET https://api.example.com/items") == true)
    #expect(entries.first?.failure?.contains("denied") == true)
    #expect(entries.contains { $0.action == "Start the proxy" })
  }

  @Test
  func `the app follows and drives iCloud sync the core runs`() async throws {
    let commands = Mutex([String]())
    let (states, feed) = AsyncStream.makeStream(of: SpacesSync.self)
    let listeners = Mutex(0)
    let sync = SyncClient(
      states: {
        listeners.withLock { $0 += 1 }
        return AsyncStream { continuation in
          let task = Task {
            for await state in states {
              continuation.yield(state)
            }
          }
          continuation.onTermination = { _ in
            task.cancel()
            listeners.withLock { $0 -= 1 }
          }
        }
      },
      setEnabled: { enabled in
        commands.withLock { $0.append("setEnabled \(enabled)") }
        return enabled
      },
      syncNow: {
        commands.withLock { $0.append("syncNow") }
        return true
      },
      fetchRemoteChanges: {
        commands.withLock { $0.append("fetchRemoteChanges") }
        return true
      },
      refreshAccountStatus: { commands.withLock { $0.append("refreshAccountStatus") } },
      refreshSharing: {
        commands.withLock { $0.append("refreshSharing") }
        return true
      },
      dismissAccountChange: { commands.withLock { $0.append("dismissAccountChange") } },
      dismissError: { commands.withLock { $0.append("dismissError") } },
    )
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      sync: sync,
    )
    try host.start()
    defer { host.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    let client = try #require(await remote.syncClient())
    var following: AsyncStream<SpacesSync>? = await client.states()
    var iterator = try #require(following).makeAsyncIterator()
    let failed = SpacesSync(
      accountStatus: .failed("No network"),
      isEnabled: true,
      lastSyncActivityDate: Date(timeIntervalSince1970: 1_700_000_000),
      accountChange: .switchedAccounts,
      hasSharedSpaces: true,
    )
    feed.yield(failed)
    #expect(await iterator.next() == failed)
    #expect(listeners.withLock { $0 } == 1)

    following = nil
    iterator = AsyncStream<SpacesSync> { $0.finish() }.makeAsyncIterator()
    for _ in 0 ..< 200 where listeners.withLock({ $0 }) > 0 {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(listeners.withLock { $0 } == 0)

    #expect(await client.setEnabled(true))
    #expect(await !client.setEnabled(false))
    #expect(await client.syncNow())
    #expect(await client.fetchRemoteChanges())
    await client.refreshAccountStatus()
    #expect(await client.refreshSharing())
    client.dismissAccountChange()
    client.dismissError()
    for _ in 0 ..< 200 where commands.withLock({ $0.count }) < 8 {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(commands.withLock { $0 } == [
      "setEnabled true",
      "setEnabled false",
      "syncNow",
      "fetchRemoteChanges",
      "refreshAccountStatus",
      "refreshSharing",
      "dismissAccountChange",
      "dismissError",
    ])
  }

  @Test
  func `the core's engine runs while an app follows its sync, and stops when the app leaves`() async throws {
    let followed = Mutex([Bool]())
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      syncFollowed: { value in followed.withLock { $0.append(value) } },
    )
    try host.start()
    defer { host.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")

    await remote.setSyncFollowed(true)
    #expect(followed.withLock { $0 } == [false, true])

    remote.disconnect()
    for _ in 0 ..< 200 where followed.withLock({ $0.count }) < 3 {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(followed.withLock { $0 } == [false, true, false])
  }

  @Test
  func `a core that doesn't run sync says so, and the app keeps its own`() async throws {
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
    )
    try host.start()
    defer { host.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    #expect(await remote.syncClient() == nil)
  }

  @Test
  func `the app does a Space's sharing work through the core, shares included`() async throws {
    let record = SpaceRecord(from: Space(id: UUID(), name: "Team"))
    let projection = SpaceAccessProjection(
      isDefault: false,
      hasLocalProvenance: true,
      hasMetadata: true,
      ownerIsCurrentUser: true,
      hasShare: true,
      isPrivateShare: true,
      participantPermission: .readWrite,
      participantCount: 2,
      hasNonOwnerParticipant: true,
    )
    let root = CKRecord(recordType: SpaceRecord.tableName, recordID: CKRecord.ID(recordName: record.id.uuidString))
    let share = CKShare(rootRecord: root)
    share[CKShare.SystemFieldKey.title] = "Team"
    var calls = [String]()
    let sharing = SpaceSharingClient(
      spaceIDs: { [record.id] },
      context: { $0 == record.id ? SpaceSharingContext(record: record, projection: projection) : nil },
      prepareForSharing: { calls.append("prepare") },
      createShare: {
        calls.append("create \($0.name)")
        return share
      },
      existingShare: { $0 == record.id ? share : nil },
      acceptShare: { _ in calls.append("accept") },
      stopSharing: {
        calls.append("stop \($0.name)")
        throw CoreUnavailable()
      },
      refreshAfterSharing: { calls.append("refresh") },
    )
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      sharing: sharing,
    )
    try host.start()
    defer { host.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    let client = try #require(await remote.sharingClient())
    #expect(try await client.spaceIDs() == [record.id])
    let context = try #require(try await client.context(record.id))
    #expect(context.record == record)
    #expect(context.projection == projection)
    #expect(try await client.context(UUID()) == nil)
    try await client.prepareForSharing()

    let created = try await client.createShare(record)
    #expect(created.recordID == share.recordID)
    #expect(created[CKShare.SystemFieldKey.title] as? String == "Team")
    #expect(try await client.existingShare(record.id)?.recordID == share.recordID)
    #expect(try await client.existingShare(UUID()) == nil)

    await #expect(throws: CoreFailure.self) {
      try await client.stopSharing(record)
    }
    try await client.refreshAfterSharing()
    #expect(calls == ["prepare", "create Team", "stop Team", "refresh"])
  }

  @Test
  func `a core that doesn't share Spaces says so`() async throws {
    let host = CoreHost(
      socketPath: path,
      databasePath: nil,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
    )
    try host.start()
    defer { host.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    #expect(await remote.sharingClient() == nil)
  }

  @Test
  func `a second core doesn't take the socket from one already serving`() throws {
    let first = CoreHost(socketPath: path, databasePath: nil, appVersion: "test", appSignature: nil)
    try first.start()
    defer { first.stop() }
    let second = CoreHost(socketPath: path, databasePath: nil, appVersion: "test", appSignature: nil)
    #expect(throws: CoreHost.StartError.alreadyServing) { try second.start() }
  }
}

@MainActor
struct CoreSearchBenchmarkTests {
  private let path = NSTemporaryDirectory() + "core-\(UUID().uuidString.prefix(8)).sock"

  private struct NoCapture: TrafficSnapshotProvider {
    func snapshot() async -> TrafficSnapshot {
      TrafficSnapshot(
        status: LensStatus(
          appVersion: "test",
          isProxyRunning: false,
          proxyEndpoint: nil,
          isCapturePaused: false,
          isRecording: false,
          captureLimitBytes: 0,
        ),
        redaction: RedactionPolicy(isEnabled: true, extraHeaderNames: []),
        transactions: [],
      )
    }

    func version() async -> Int {
      0
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_SEARCH_BENCHMARK"] == "1"))
  func `benchmark a search of ten thousand rows over the core socket`() async throws {
    let rowCount = 10000
    let core = ProxyCoordinator()
    let server = MCPSocketServer(
      path: path,
      appVersion: "test",
      toolbox: MCPToolbox(snapshots: NoCapture()),
      appSignature: PeerSignature(requirement: "always"),
      appSession: CoreAppSession.handler(core: core),
    )
    try server.start()
    defer { server.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    defer { remote.disconnect() }

    var ids = [UUID]()
    for index in 0 ..< rowCount {
      let id = UUID()
      ids.append(id)
      let host = "api\(index % 40).example.com"
      try core.trafficStore.recordNewRequest(
        id: id,
        method: "GET",
        url: #require(URL(string: "https://\(host)/v2/users/\(index)/orders?page=\(index % 7)&sort=created")),
        host: host,
        headers: (0 ..< 14).map { ("X-Header-\($0)", "value-\($0)-\(index)") },
        body: nil,
        isHTTPS: true,
        requestSentTime: .now,
      )
    }
    while core.trafficStore.transactions.count < rowCount {
      try await Task.sleep(for: .milliseconds(5))
    }
    for (index, id) in ids.enumerated() {
      let items = (0 ..< 220).map { #"{"id":\#(index * 1000 + $0),"name":"Item \#($0)","note":"lorem ipsum dolor sit amet"}"# }
      let text = #"{"row":\#(index),"items":["# + items.joined(separator: ",") + "]"
        + (index.isMultiple(of: 97) ? #","marker":"needle-\#(index)""# : "") + "}"
      var headers = [("Content-Type", "application/json"), ("Cache-Control", "no-store"), ("X-Request-Id", "\(index)")]
      var body = Data(text.utf8)
      if index.isMultiple(of: 3) {
        body = try (body as NSData).compressed(using: .zlib) as Data
        headers.append(("Content-Encoding", "deflate"))
      }
      core.trafficStore.recordResponse(
        transactionId: id,
        statusCode: 200,
        statusMessage: "OK",
        headers: headers + (0 ..< 12).map { ("X-Extra-\($0)", "value \($0)") },
        body: body,
      )
    }
    while core.trafficStore.transactions.last?.responseBody == nil {
      try await Task.sleep(for: .milliseconds(5))
    }

    let cases = [
      ("body-contains", "resp-body~needle-"),
      ("body-regex", #"resp-body=~"\"marker\":\\s*\"needle-\\d+\"""#),
      ("header-contains", #"header~"x-request-id: 97""#),
      ("url-regex", #"url=~/v[0-9]+/users/\d*7/orders"#),
      ("url-regex-sloppy", "url=~.*users.*zzz"),
    ]
    let newestFirst = Array(ids.reversed())
    let clock = ContinuousClock()
    func milliseconds(_ duration: Duration) -> Double {
      Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000
    }
    for (name, query) in cases {
      let conditions = FilterQueryLanguage.parse(query).searchConditions
      var totals = [Duration]()
      var slowestQuestion = Duration.zero
      var matched = 0
      for _ in 0 ..< 5 {
        matched = 0
        let start = clock.now
        for chunkStart in stride(from: 0, to: newestFirst.count, by: 500) {
          let chunk = Array(newestFirst[chunkStart ..< min(chunkStart + 500, newestFirst.count)])
          let asked = clock.now
          let matches = try #require(await remote.searchMatches(conditions, in: chunk))
          slowestQuestion = max(slowestQuestion, clock.now - asked)
          matched += matches.count { $0.answers == [.met] }
        }
        totals.append(clock.now - start)
      }
      totals.sort()
      FileHandle.standardError.write(Data(String(
        format: "CORE_SEARCH_BENCHMARK %@ rows=%d matched=%d total_p50_ms=%.1f total_max_ms=%.1f slowest_question_ms=%.1f\n",
        name,
        rowCount,
        matched,
        milliseconds(totals[2]),
        milliseconds(totals[4]),
        milliseconds(slowestQuestion),
      ).utf8))
    }
  }
}
