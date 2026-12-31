import Foundation
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import Network
import os
import Testing
@testable import LensCoreKit
@testable import ProxyEngine

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct CancelledSendTests {
  private static let answer = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}"

  @Test(arguments: ["http", "https"])
  func `the server sees its connection close, and both sides say cancelled`(scheme: String) async throws {
    let server = try await LocalServer()
    let lens = try await RunningCore()
    let id = UUID()
    let sending = Task { await lens.send("\(scheme)://localhost:\(server.port)/orders", as: id) }
    await server.next(.received)
    await waitUntil { lens.mirror.transaction(byId: id) != nil }

    sending.cancel()
    _ = await sending.value
    await server.next(.closed)

    await waitUntil { lens.mirror.transaction(byId: id)?.isCancelled == true }
    for store in [lens.core.trafficStore, lens.mirror] {
      let row = try #require(store.transaction(byId: id))
      #expect(row.isCancelled)
      #expect(row.connectionState == .failed)
      #expect(row.statusCode == nil)
    }
    let answering = try await LocalServer(answer: Self.answer)
    #expect(await lens.send("http://localhost:\(answering.port)/orders") == nil)
    try await lens.stop()
  }

  @Test
  func `a cancel that crosses the answer wins, and a second one changes nothing`() async throws {
    let server = try await LocalServer(answer: Self.answer)
    let lens = try await RunningCore()
    let id = UUID()
    #expect(await lens.send("http://localhost:\(server.port)/orders", as: id) == nil)
    await waitUntil { lens.mirror.transaction(byId: id)?.connectionState == .completed }

    lens.remote.cancelSend(id)
    await waitUntil { lens.mirror.transaction(byId: id)?.isCancelled == true }
    let row = try #require(lens.core.trafficStore.transaction(byId: id))
    #expect(row.isCancelled)
    #expect(row.connectionState == .failed)
    let version = lens.core.trafficStore.updateVersion

    lens.remote.cancelSend(id)
    _ = await lens.remote.bodies(for: id)
    #expect(lens.core.trafficStore.updateVersion == version)
    try await lens.stop()
  }

  @Test(arguments: [BreakpointPhase.request, .response])
  func `a request cancelled at a breakpoint leaves the queue`(phase: BreakpointPhase) async throws {
    let server = try await LocalServer(answer: Self.answer)
    let lens = try await RunningCore()
    let engine = lens.core.breakpointEngine
    engine.rules = [BreakpointRule(
      name: "Hold",
      matchPattern: "*/orders",
      interceptRequest: phase == .request,
      interceptResponse: phase == .response,
    )]
    engine.isArmed = true
    let id = UUID()
    let sending = Task { await lens.send("http://localhost:\(server.port)/orders", as: id) }
    await waitUntil { engine.activeInterceptions.map(\.transactionId) == [id] }

    sending.cancel()
    _ = await sending.value

    await waitUntil { engine.activeInterceptions.isEmpty }
    await waitUntil { lens.mirror.transaction(byId: id)?.isCancelled == true }
    #expect(lens.mirror.transaction(byId: id)?.connectionState == .failed)
    #expect(engine.activeInterceptions.isEmpty)
    try await lens.stop()
  }

  @Test
  func `the app stops waiting by itself, and a late answer finds nobody`() async throws {
    let core = try await MuteCore()
    let id = UUID()
    let sending = Task { await core.send(as: id) }
    let send = try #require(await core.nextRequest())

    sending.cancel()
    _ = await sending.value

    guard case let .cancelSend(cancelled) = await core.nextRequest()?.request else {
      Issue.record("The core wasn't told")
      return
    }
    #expect(cancelled == id)
    core.answer(send, with: .sendResult(nil))
    async let bodies = core.remote.bodies(for: id)
    try core.answer(#require(await core.nextRequest()), with: .bodies(nil))
    #expect(await bodies == nil)
    core.remote.disconnect()
  }

  @Test
  func `a cancel is out in the moment it is made`() async throws {
    let core = try await MuteCore()
    let sending = Task { await core.send(as: UUID()) }
    _ = await core.nextRequest()
    let heard = core.heard.withLock { $0 }

    sending.cancel()
    core.remote.flush()
    let limit = ContinuousClock.now + .seconds(10)
    while core.heard.withLock({ $0 }) == heard, ContinuousClock.now < limit {
      usleep(1000)
    }
    #expect(core.heard.withLock { $0 } == heard + 1)
    _ = await sending.value
    core.remote.disconnect()
  }

  @Test
  func `a request cancelled before its turn never goes out`() async throws {
    let server = try await LocalServer(answer: Self.answer)
    let lens = try await RunningCore()
    let id = UUID()
    let sending = Task { await lens.send("http://localhost:\(server.port)/orders", as: id) }
    sending.cancel()
    _ = await sending.value

    _ = await lens.remote.bodies(for: id)
    #expect(lens.core.trafficStore.transactions.isEmpty)
    try await lens.stop()
  }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async {
  while !condition(), !Task.isCancelled {
    try? await Task.sleep(for: .milliseconds(5))
  }
}

@MainActor
private final class RunningCore {
  let core: ProxyCoordinator
  let remote: RemoteCoreClient
  let mirror: TrafficStore = .init()

  private let server: MCPSocketServer
  private let feed: Task<Void, Never>
  private let directory: URL

  init() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "lens-cancel-\(UUID())")
    let authority = try CertificateAuthority(storageDirectory: directory)
    let core = ProxyCoordinator(
      configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"),
      proxyServerFactory: { configuration, traffic, breakpoint, map, rewrite in
        ProxyServer(
          configuration: configuration,
          trafficStore: traffic,
          breakpointEngine: breakpoint,
          mapLocalEngine: map,
          rewriteEngine: rewrite,
          certificateAuthority: authority,
        )
      },
    )
    try await core.startProxy()
    let path = NSTemporaryDirectory() + "core-\(UUID().uuidString.prefix(8)).sock"
    server = MCPSocketServer(
      path: path,
      appVersion: "test",
      toolbox: MCPToolbox(snapshots: NoTraffic()),
      appSignature: PeerSignature(requirement: "always"),
      appSession: CoreAppSession.handler(core: core),
    )
    try server.start()
    remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    feed = Task { [mirror, batches = remote.trafficBatches()] in
      for await batch in batches {
        mirror.apply(batch)
      }
    }
    self.core = core
    self.directory = directory
  }

  func send(_ url: String, as id: UUID = UUID()) async -> String? {
    let request = RepeatableRequest(id: UUID(), source: .new, name: "Orders", method: "GET", urlString: url)
    return await remote.sendRequest(request, appliesRules: true, transactionID: id)
  }

  func stop() async throws {
    remote.disconnect()
    await feed.value
    server.stop()
    try await core.stopProxy()
    try FileManager.default.removeItem(at: directory)
  }
}

@MainActor
private final class MuteCore {
  let remote: RemoteCoreClient
  let heard: OSAllocatedUnfairLock<Int> = .init(initialState: 0)

  private let server: MCPSocketServer
  private let requests: AsyncStream<CoreEnvelope>
  private let answers: AsyncStream<CoreEnvelope>.Continuation

  init() async throws {
    let path = NSTemporaryDirectory() + "core-\(UUID().uuidString.prefix(8)).sock"
    let (requests, ask) = AsyncStream.makeStream(of: CoreEnvelope.self)
    let (answers, answer) = AsyncStream.makeStream(of: CoreEnvelope.self)
    server = MCPSocketServer(
      path: path,
      appVersion: "test",
      toolbox: MCPToolbox(snapshots: NoTraffic()),
      appSignature: PeerSignature(requirement: "always"),
      appSession: { [heard] incoming, send in
        let (frames, hear) = AsyncStream.makeStream(of: WireFrame.self)
        Task.detached {
          for await frame in incoming {
            heard.withLock { $0 += 1 }
            hear.yield(frame)
          }
        }
        Task { @MainActor in
          for await envelope in answers {
            guard let frame = try? CoreFrameCoder.frame(envelope) else { continue }
            send(frame)
          }
        }
        Task { @MainActor in
          for await frame in frames {
            guard let envelope = try? CoreFrameCoder.envelope(from: frame) else { continue }
            switch envelope.request {
            case .hello:
              let hello = CoreReply.hello(revision: CoreProtocol.revision)
              answer.yield(CoreEnvelope(type: CoreEnvelope.replyType, id: envelope.id, reply: hello))

            case .subscribeProxyListener:
              answer.yield(CoreEnvelope(type: CoreEnvelope.eventType, id: envelope.id, event: .proxyListener(ProxyListener())))

            default:
              ask.yield(envelope)
            }
          }
        }
      },
    )
    try server.start()
    remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    self.requests = requests
    self.answers = answer
  }

  isolated deinit {
    server.stop()
  }

  func send(as id: UUID) async -> String? {
    let request = RepeatableRequest(
      id: UUID(),
      source: .new,
      name: "Orders",
      method: "GET",
      urlString: "http://localhost/orders",
    )
    return await remote.sendRequest(request, appliesRules: true, transactionID: id)
  }

  func nextRequest() async -> CoreEnvelope? {
    for await request in requests {
      return request
    }
    return nil
  }

  func answer(_ request: CoreEnvelope, with reply: CoreReply) {
    answers.yield(CoreEnvelope(type: CoreEnvelope.replyType, id: request.id, reply: reply))
  }
}

@MainActor
private final class LocalServer {
  enum Event {
    case received
    case closed
  }

  let port: UInt16
  private let listener: NWListener
  private let events: AsyncStream<Event>

  init(answer: String? = nil) async throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: parameters)
    let (events, report) = AsyncStream.makeStream(of: Event.self)
    let (states, state) = AsyncStream.makeStream(of: NWListener.State.self)
    listener.stateUpdateHandler = { state.yield($0) }
    listener.newConnectionHandler = { connection in
      connection.start(queue: .global())
      Self.take(connection, answer: answer, report: report)
    }
    listener.start(queue: .global())
    for await state in states where state == .ready {
      break
    }
    port = try #require(listener.port).rawValue
    self.listener = listener
    self.events = events
  }

  isolated deinit {
    listener.cancel()
  }

  func next(_ event: Event) async {
    for await next in events where next == event {
      return
    }
  }

  private nonisolated static func take(
    _ connection: NWConnection,
    answer: String?,
    report: AsyncStream<Event>.Continuation,
  ) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { content, _, isComplete, error in
      if content != nil {
        report.yield(.received)
        if let answer {
          connection.send(content: Data(answer.utf8), completion: .idempotent)
        }
      }
      guard !isComplete, error == nil else {
        report.yield(.closed)
        connection.cancel()
        return
      }
      take(connection, answer: answer, report: report)
    }
  }
}

private struct NoTraffic: TrafficSnapshotProvider {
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
