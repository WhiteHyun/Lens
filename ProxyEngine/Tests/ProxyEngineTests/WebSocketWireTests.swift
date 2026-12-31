import CryptoKit
import Foundation
import NIOCore
import NIOPosix
import NIOSSL
import Synchronization
import Testing
@testable import ProxyEngine

@MainActor
@Suite(.serialized)
struct WebSocketWireTests {
  @Test(arguments: [false, true])
  func `a WebSocket opens, keeps the origin's first frame and is captured`(tls: Bool) async throws {
    let fixture = try await WebSocketWireFixture(tls: tls)
    do {
      let client = try await fixture.open()

      let opening = try await client.waitFor { WireFrame.headerEnd(in: $0) != nil }
      client.send(WireFrame.make(opcode: 0x1, payload: Array("ping".utf8), masked: true))
      let headerEnd = try #require(WireFrame.headerEnd(in: opening))
      let statusLine = String(decoding: opening.prefix { $0 != 0x0D }, as: UTF8.self)
      #expect(statusLine == "HTTP/1.1 101 Switching Protocols")

      let echoed = try await client.waitFor { WireFrame.texts(in: Array($0[headerEnd...])).count >= 2 }
      #expect(WireFrame.texts(in: Array(echoed[headerEnd...])) == ["hello", "ping"])

      let transaction = try #require(fixture.traffic.transactions.first { $0.isWebSocket })
      for _ in 0 ..< 200 where transaction.webSocketMessages.count < 3 {
        try await Task.sleep(for: .milliseconds(10))
      }
      let messages = transaction.webSocketMessages.map { "\($0.direction) \(String(decoding: $0.payload, as: UTF8.self))" }
      #expect(messages == ["received hello", "sent ping", "received ping"])

      await client.close()
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }
}

@MainActor
private final class WebSocketWireFixture {
  let traffic: TrafficStore = .init()
  let group: MultiThreadedEventLoopGroup = .init(numberOfThreads: 1)
  let directory: URL
  let origin: Channel
  let proxy: ProxyServer
  let tls: Bool
  let clientTLS: NIOSSLContext

  init(tls: Bool) async throws {
    self.tls = tls
    directory = FileManager.default.temporaryDirectory.appendingPathComponent("lens-ws-wire-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let ca = try CertificateAuthority(storageDirectory: directory)
    let store = CertificateStore(certificateAuthority: ca)
    let (cert, key) = try await store.certificateForHost("localhost")
    let root = try await store.caCertificateNIOSSL()
    let originContext = try NIOSSLContext(configuration: .makeServerConfiguration(
      certificateChain: [.certificate(cert), .certificate(root)],
      privateKey: .privateKey(key),
    ))
    var trust = TLSConfiguration.makeClientConfiguration()
    trust.trustRoots = .certificates([root])
    let trustContext = try NIOSSLContext(configuration: trust)
    clientTLS = trustContext
    origin = try await ServerBootstrap(group: group).childChannelInitializer { channel in
      channel.eventLoop.makeCompletedFuture {
        if tls {
          try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: originContext))
        }
        try channel.pipeline.syncOperations.addHandler(WebSocketOriginHandler())
      }
    }.bind(host: "127.0.0.1", port: 0).get()
    proxy = ProxyServer(
      configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1", inspectedHosts: ["localhost"]),
      trafficStore: traffic,
      breakpointEngine: .init(),
      mapLocalEngine: .init(),
      rewriteEngine: .init(),
      certificateAuthority: ca,
      upstreamTLSContext: trustContext,
    )
    try await proxy.start()
  }

  func open() async throws -> WireClient {
    let endpoint = try #require(proxy.boundEndpoint)
    let originPort = try #require(origin.localAddress?.port)
    let client = try await WireClient.connect(group: group, port: endpoint.port)
    let authority = "localhost:\(originPort)"
    let target: String
    if tls {
      client.send(Array("CONNECT \(authority) HTTP/1.1\r\nHost: \(authority)\r\n\r\n".utf8))
      let reply = try await client.waitFor { WireFrame.headerEnd(in: $0) != nil }
      #expect(String(decoding: reply, as: UTF8.self).hasPrefix("HTTP/1.1 200"))
      try await client.startTLS(context: clientTLS, serverHostname: "localhost")
      target = "/ws"
    } else {
      target = "http://\(authority)/ws"
    }
    let key = Data((0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) }).base64EncodedString()
    client.send(Array((
      "GET \(target) HTTP/1.1\r\nHost: \(authority)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
        + "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n"
    ).utf8))
    return client
  }

  func close() async throws {
    try await proxy.stop()
    try await origin.close().get()
    try await group.shutdownGracefully()
    try FileManager.default.removeItem(at: directory)
  }
}

private final class WireClient: Sendable {
  let channel: Channel
  let received: WireBytes

  private init(channel: Channel, received: WireBytes) {
    self.channel = channel
    self.received = received
  }

  static func connect(group: EventLoopGroup, port: Int) async throws -> WireClient {
    let received = WireBytes()
    let channel = try await ClientBootstrap(group: group)
      .channelInitializer { channel in
        channel.eventLoop.makeCompletedFuture { try channel.pipeline.syncOperations.addHandler(received) }
      }
      .connect(host: "127.0.0.1", port: port)
      .get()
    return WireClient(channel: channel, received: received)
  }

  func send(_ bytes: [UInt8]) {
    channel.writeAndFlush(ByteBuffer(bytes: bytes), promise: nil)
  }

  func startTLS(context: NIOSSLContext, serverHostname: String) async throws {
    received.clear()
    try await channel.eventLoop.submit { [channel] in
      let tls = try NIOSSLClientHandler(context: context, serverHostname: serverHostname)
      try channel.pipeline.syncOperations.addHandler(tls, position: .first)
    }.get()
  }

  func waitFor(_ condition: @Sendable ([UInt8]) -> Bool) async throws -> [UInt8] {
    for _ in 0 ..< 500 {
      let bytes = received.snapshot
      if condition(bytes) {
        return bytes
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Timed out; received \(received.snapshot.count) bytes")
    throw CancellationError()
  }

  func close() async {
    try? await channel.close().get()
  }
}

private final class WireBytes: ChannelInboundHandler, Sendable {
  typealias InboundIn = ByteBuffer

  private let bytes: Mutex<[UInt8]> = .init([])

  var snapshot: [UInt8] {
    bytes.withLock { $0 }
  }

  func clear() {
    bytes.withLock { $0.removeAll() }
  }

  func channelRead(context _: ChannelHandlerContext, data: NIOAny) {
    let buffer = unwrapInboundIn(data)
    bytes.withLock { $0.append(contentsOf: buffer.readableBytesView) }
  }
}

private final class WebSocketOriginHandler: ChannelInboundHandler {
  typealias InboundIn = ByteBuffer
  typealias OutboundOut = ByteBuffer

  private var buffer: [UInt8] = []
  private var isUpgraded = false

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    buffer.append(contentsOf: unwrapInboundIn(data).readableBytesView)
    if !isUpgraded {
      guard let end = WireFrame.headerEnd(in: buffer) else { return }
      let head = String(decoding: buffer[..<end], as: UTF8.self)
      buffer.removeFirst(end)
      let key = head.split(separator: "\r\n")
        .first { $0.lowercased().hasPrefix("sec-websocket-key:") }
        .map { $0.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces) } ?? ""
      let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
      var reply = Array((
        "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
          + "Sec-WebSocket-Accept: \(Data(digest).base64EncodedString())\r\n\r\n"
      ).utf8)
      reply += WireFrame.make(opcode: 0x1, payload: Array("hello".utf8), masked: false)
      context.writeAndFlush(wrapOutboundOut(ByteBuffer(bytes: reply)), promise: nil)
      isUpgraded = true
    }
    while let frame = WireFrame.next(in: buffer) {
      buffer.removeFirst(frame.length)
      let echo = WireFrame.make(opcode: frame.opcode, payload: frame.payload, masked: false)
      context.writeAndFlush(wrapOutboundOut(ByteBuffer(bytes: echo)), promise: nil)
    }
  }
}

private enum WireFrame {
  static func make(opcode: UInt8, payload: [UInt8], masked: Bool) -> [UInt8] {
    var frame: [UInt8] = [0x80 | opcode]
    let maskBit: UInt8 = masked ? 0x80 : 0
    if payload.count < 126 {
      frame.append(maskBit | UInt8(payload.count))
    } else {
      frame += [maskBit | 126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
    }
    guard masked else { return frame + payload }
    let mask = (0 ..< 4).map { _ in UInt8.random(in: 0 ... 255) }
    return frame + mask + payload.enumerated().map { $1 ^ mask[$0 % 4] }
  }

  static func next(in bytes: [UInt8]) -> (opcode: UInt8, payload: [UInt8], length: Int)? {
    guard bytes.count >= 2 else { return nil }
    let masked = bytes[1] & 0x80 != 0
    var length = Int(bytes[1] & 0x7F)
    var offset = 2
    if length == 126 {
      guard bytes.count >= 4 else { return nil }
      length = Int(bytes[2]) << 8 | Int(bytes[3])
      offset = 4
    }
    let mask = masked ? Array(bytes.dropFirst(offset).prefix(4)) : []
    offset += mask.count
    guard bytes.count >= offset + length else { return nil }
    let body = Array(bytes[offset ..< offset + length])
    let payload = masked ? body.enumerated().map { $1 ^ mask[$0 % 4] } : body
    return (bytes[0] & 0x0F, payload, offset + length)
  }

  static func texts(in bytes: [UInt8]) -> [String] {
    var rest = bytes
    var texts = [String]()
    while let frame = next(in: rest) {
      rest.removeFirst(frame.length)
      if frame.opcode == 0x1 {
        texts.append(String(decoding: frame.payload, as: UTF8.self))
      }
    }
    return texts
  }

  static func headerEnd(in bytes: [UInt8]) -> Int? {
    guard bytes.count >= 4 else { return nil }
    for index in 0 ... bytes.count - 4 where bytes[index ..< index + 4].elementsEqual([0x0D, 0x0A, 0x0D, 0x0A]) {
      return index + 4
    }
    return nil
  }
}
