import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import Testing
@testable import ProxyEngine

@MainActor
@Suite(.serialized)
struct FailureReasonWireTests {
  @Test
  func `nothing listens at the server's port`() async throws {
    let wire = try await RuleWireFixture(tls: false)
    try await closing(wire) {
      let listener = try await ServerBootstrap(group: wire.group).bind(host: "127.0.0.1", port: 0).get()
      let port = try #require(listener.localAddress?.port)
      try await listener.close().get()

      _ = try await wire.exchange("GET http://localhost:\(port)/ HTTP/1.1\r\nHost: localhost:\(port)\r\n\r\n")
      #expect(try await failure(in: wire) == .connectionRefused)
    }
  }

  @Test
  func `the server's certificate comes from an authority nobody trusts`() async throws {
    let wire = try await RuleWireFixture(tls: true, trustsOrigin: false)
    try await closing(wire) {
      let answer = try await wire.request(path: "/")
      #expect(answer.status != 0)
      #expect(try await failure(in: wire) == .certificateNotTrusted)
    }
  }

  @Test(arguments: ["", "HTTP/1.1 200 OK\r\nContent-", "HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nhalf"], [false, true])
  func `the server closes the connection before the whole response came`(sent: String, tls: Bool) async throws {
    let wire = try await RuleWireFixture(tls: tls) { LeavingOrigin(sends: sent) }
    try await closing(wire) {
      let answer = try await wire.request(path: "/")
      #expect(answer.status != 0)
      #expect(try await failure(in: wire) == .serverClosed)
    }
  }

  private func failure(in wire: RuleWireFixture) async throws -> FailureReason? {
    try await wire.lastTransaction { $0.connectionState == .failed }?.failureReason
  }

  private func closing(_ wire: RuleWireFixture, _ body: () async throws -> Void) async throws {
    do {
      try await body()
    } catch {
      try? await wire.close()
      throw error
    }
    try await wire.close()
  }
}

private final class LeavingOrigin: ChannelInboundHandler {
  typealias InboundIn = HTTPServerRequestPart
  private let sends: String

  init(sends: String) {
    self.sends = sends
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    guard case .end = unwrapInboundIn(data) else { return }
    let channel = context.channel
    let encoder = try? context.pipeline.syncOperations.context(handlerType: HTTPResponseEncoder.self)
    let sent = context.eventLoop.makePromise(of: Void.self)
    sent.futureResult.whenComplete { _ in channel.close(promise: nil) }
    encoder?.writeAndFlush(NIOAny(IOData.byteBuffer(ByteBuffer(string: sends))), promise: sent)
  }
}
