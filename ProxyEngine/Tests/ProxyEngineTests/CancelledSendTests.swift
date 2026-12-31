import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import Testing
@testable import ProxyEngine

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct CancelledSendTests {
  @Test(arguments: [false, true])
  func `a cancelled request closes the connection to the server`(tls: Bool) async throws {
    let wire = try await Wire(tls: tls)
    let sending = Task { try await wire.send() }
    _ = try await wire.request()

    sending.cancel()
    await #expect(throws: (any Error).self) { try await sending.value }
    try await wire.connectionClosed()
    try await wire.close()
  }

  @Test(arguments: [false, true])
  func `a request cancelled at a breakpoint leaves the queue and never reaches the server`(tls: Bool) async throws {
    let wire = try await Wire(tls: tls)
    wire.hold(.request)
    let sending = Task { try await wire.send() }
    await wire.waitUntil { wire.breakpoint.activeInterceptions.count == 1 }

    sending.cancel()
    await #expect(throws: (any Error).self) { try await sending.value }
    await wire.waitUntil { wire.breakpoint.activeInterceptions.isEmpty }
    wire.breakpoint.isArmed = false
    let next = Task { try await wire.send(path: "/next") }
    let request = try await wire.request()
    #expect(request.uri == "/next")
    try await request.answer()
    try await next.value
    try await wire.close()
  }

  @Test
  func `a request cancelled while its response is held leaves the queue too`() async throws {
    let wire = try await Wire(tls: false)
    wire.hold(.response)
    let sending = Task { try await wire.send() }
    try await wire.request().answer()
    await wire.waitUntil { wire.breakpoint.activeInterceptions.count == 1 }

    sending.cancel()
    await #expect(throws: (any Error).self) { try await sending.value }
    await wire.waitUntil { wire.breakpoint.activeInterceptions.isEmpty }
    try await wire.close()
  }

  @Test(arguments: [false, true])
  func `a request that takes too long goes on, and its late answer is captured`(tls: Bool) async throws {
    let wire = try await Wire(tls: tls)
    let id = UUID()
    await #expect(throws: URLError(.timedOut)) {
      try await wire.send(as: id, timeLimit: .milliseconds(50))
    }
    let request = try await wire.request()
    await wire.waitUntil { wire.traffic.transaction(byId: id) != nil }
    #expect(wire.traffic.transaction(byId: id)?.connectionState != .failed)

    try await request.answer()
    await wire.waitUntil { wire.traffic.transaction(byId: id)?.connectionState == .completed }
    #expect(wire.traffic.transaction(byId: id)?.statusCode == 200)
    try await wire.connectionClosed()
    try await wire.close()
  }

  @Test
  func `a request held at a breakpoint for too long stays in the queue`() async throws {
    let wire = try await Wire(tls: false)
    wire.hold(.request)
    await #expect(throws: URLError(.timedOut)) { try await wire.send(timeLimit: .milliseconds(50)) }
    await wire.waitUntil { wire.breakpoint.activeInterceptions.count == 1 }

    let held = try #require(wire.breakpoint.activeInterceptions.first)
    wire.breakpoint.resumeOriginal(interceptionId: held.id)
    #expect(try await wire.request().uri == "/orders")
    try await wire.close()
  }

  @Test(arguments: [false, true])
  func `a response that has begun ends with the wait for it`(tls: Bool) async throws {
    let wire = try await Wire(tls: tls)
    let id = UUID()
    let sending = Task { try await wire.send(as: id, timeLimit: .milliseconds(500)) }
    try await wire.request().begin()

    await #expect(throws: URLError(.timedOut)) { try await sending.value }
    try await wire.connectionClosed()
    #expect(wire.traffic.transaction(byId: id)?.statusCode == 200)
    await wire.waitUntil { wire.traffic.transaction(byId: id)?.connectionState == .failed }
    #expect(wire.traffic.transaction(byId: id)?.failureReason == .unknown)
    try await wire.close()
  }

  @Test
  func `a response that begins after the wait gets as long again`() async throws {
    let wire = try await Wire(tls: false)
    await #expect(throws: URLError(.timedOut)) { try await wire.send(timeLimit: .milliseconds(50)) }

    try await wire.request().begin()
    try await wire.connectionClosed()
    try await wire.close()
  }

  @Test
  func `another client that has only stopped sending still gets its answer`() async throws {
    let wire = try await Wire(tls: false)
    let client = try await wire.sendFromAnotherClient()
    let request = try await wire.request()
    try await client.channel.close(mode: .output).get()
    try await request.answer()
    #expect(try await client.reply.get().hasPrefix("HTTP/1.1 200 OK"))
    try await wire.close()
  }

  @Test
  func `another client that hangs up ends its row`() async throws {
    let wire = try await Wire(tls: false)
    let client = try await wire.sendFromAnotherClient()
    let request = try await wire.request()
    try await client.channel.close().get()
    try? await request.begin()
    await wire.waitUntil {
      request.goOn()
      return wire.traffic.transactions.first?.connectionState == .failed
    }
    #expect(wire.traffic.transactions.first?.failureReason == .clientClosed)
    try await wire.connectionClosed()
    try await wire.close()
  }

  @Test
  func `stopping the proxy ends a row, and neither side is said to have done it`() async throws {
    let wire = try await Wire(tls: false)
    _ = try await wire.sendFromAnotherClient()
    _ = try await wire.request()
    try await wire.stopProxy()
    await wire.waitUntil { wire.traffic.transactions.first?.connectionState == .failed }
    #expect(wire.traffic.transactions.first?.failureReason == .unknown)
    try await wire.close()
  }
}

@MainActor
private final class Wire {
  let traffic: TrafficStore = .init()
  let breakpoint: BreakpointEngine = .init()

  private let group: MultiThreadedEventLoopGroup = .init(numberOfThreads: 1)
  private let directory: URL
  private let origin: Channel
  private let proxy: ProxyServer
  private let certificate: Data
  private let scheme: String
  private let requests: AsyncStream<OriginRequest>
  private let closings: AsyncStream<Void>

  init(tls: Bool) async throws {
    scheme = tls ? "https" : "http"
    directory = FileManager.default.temporaryDirectory.appendingPathComponent("lens-cancel-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let authority = try CertificateAuthority(storageDirectory: directory)
    certificate = try authority.caCertificateDER
    let store = CertificateStore(certificateAuthority: authority)
    let (leaf, key) = try await store.certificateForHost("localhost")
    let root = try await store.caCertificateNIOSSL()
    let originContext = try NIOSSLContext(configuration: .makeServerConfiguration(
      certificateChain: [.certificate(leaf), .certificate(root)],
      privateKey: .privateKey(key),
    ))
    var trust = TLSConfiguration.makeClientConfiguration()
    trust.trustRoots = .certificates([root])

    let (requests, received) = AsyncStream.makeStream(of: OriginRequest.self)
    let (closings, closed) = AsyncStream.makeStream(of: Void.self)
    self.requests = requests
    self.closings = closings
    origin = try await ServerBootstrap(group: group).childChannelInitializer { channel in
      channel.eventLoop.makeCompletedFuture {
        if tls {
          try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: originContext))
        }
        try channel.pipeline.syncOperations.addHandlers([
          HTTPResponseEncoder(),
          ByteToMessageHandler(HTTPRequestDecoder()),
          OriginHandler(received: received, closed: closed),
        ])
      }
    }.bind(host: "127.0.0.1", port: 0).get()
    proxy = try ProxyServer(
      configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1", inspectedHosts: ["localhost"]),
      trafficStore: traffic,
      breakpointEngine: breakpoint,
      mapLocalEngine: MapLocalEngine(),
      rewriteEngine: RewriteEngine(),
      certificateAuthority: authority,
      upstreamTLSContext: NIOSSLContext(configuration: trust),
    )
    try await proxy.start()
  }

  enum Side {
    case request
    case response
  }

  func hold(_ side: Side) {
    breakpoint.rules = [BreakpointRule(
      name: "Hold",
      matchPattern: "*",
      interceptRequest: side == .request,
      interceptResponse: side == .response,
    )]
    breakpoint.isArmed = true
  }

  func send(path: String = "/orders", as id: UUID = UUID(), timeLimit: Duration = .seconds(300)) async throws {
    let port = try #require(origin.localAddress?.port)
    try await ProxyRequestClient.send(
      url: #require(URL(string: "\(scheme)://localhost:\(port)\(path)")),
      method: "GET",
      headers: [],
      body: nil,
      proxy: #require(proxy.boundEndpoint),
      certificateDER: certificate,
      transactionID: id,
      timeLimit: timeLimit,
    )
  }

  func sendFromAnotherClient() async throws -> (channel: Channel, reply: EventLoopFuture<String>) {
    let endpoint = try #require(proxy.boundEndpoint)
    let port = try #require(origin.localAddress?.port)
    let reply = group.next().makePromise(of: String.self)
    let channel = try await ClientBootstrap(group: group)
      .channelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
      .channelInitializer { channel in
        channel.eventLoop.makeCompletedFuture {
          try channel.pipeline.syncOperations.addHandler(FirstReply(reply: reply))
        }
      }
      .connect(host: "127.0.0.1", port: endpoint.port).get()
    let request = "GET http://localhost:\(port)/orders HTTP/1.1\r\nHost: localhost:\(port)\r\n\r\n"
    try await channel.writeAndFlush(ByteBuffer(string: request)).get()
    return (channel, reply.futureResult)
  }

  func request() async throws -> OriginRequest {
    var requests = requests.makeAsyncIterator()
    return try #require(await requests.next())
  }

  func connectionClosed() async throws {
    var closings = closings.makeAsyncIterator()
    try #require(await closings.next())
  }

  func waitUntil(_ condition: () -> Bool) async {
    while !condition(), !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  func stopProxy() async throws {
    try await proxy.stop()
  }

  func close() async throws {
    try await proxy.stop()
    try await origin.close().get()
    try await group.shutdownGracefully()
    try FileManager.default.removeItem(at: directory)
  }
}

private struct OriginRequest: Sendable {
  let uri: String
  let channel: Channel

  func answer() async throws {
    let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Length": "0"])
    channel.write(HTTPServerResponsePart.head(head), promise: nil)
    try await channel.writeAndFlush(HTTPServerResponsePart.end(nil)).get()
  }

  func begin() async throws {
    let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Transfer-Encoding": "chunked"])
    channel.write(HTTPServerResponsePart.head(head), promise: nil)
    try await channel.writeAndFlush(Self.part).get()
  }

  func goOn() {
    channel.writeAndFlush(Self.part, promise: nil)
  }

  private static let part: HTTPServerResponsePart = .body(.byteBuffer(ByteBuffer(string: "data: 1\n\n")))
}

private final class OriginHandler: ChannelInboundHandler {
  typealias InboundIn = HTTPServerRequestPart
  private let received: AsyncStream<OriginRequest>.Continuation
  private let closed: AsyncStream<Void>.Continuation
  private var uri = ""

  init(received: AsyncStream<OriginRequest>.Continuation, closed: AsyncStream<Void>.Continuation) {
    self.received = received
    self.closed = closed
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case let .head(head): uri = head.uri
    case .body: break
    case .end: received.yield(OriginRequest(uri: uri, channel: context.channel))
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    closed.yield()
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error _: Error) {
    context.close(promise: nil)
  }
}

private final class FirstReply: ChannelInboundHandler {
  typealias InboundIn = ByteBuffer
  private let reply: EventLoopPromise<String>

  init(reply: EventLoopPromise<String>) {
    self.reply = reply
  }

  func channelRead(context _: ChannelHandlerContext, data: NIOAny) {
    reply.succeed(String(buffer: unwrapInboundIn(data)))
  }

  func channelInactive(context: ChannelHandlerContext) {
    reply.fail(ChannelError.eof)
    context.fireChannelInactive()
  }
}
