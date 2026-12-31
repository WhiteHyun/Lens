import Foundation
import NIOCore
import NIOEmbedded
import NIOWebSocket
import Testing
@testable import ProxyEngine

// swiftlint:disable force_cast

struct WebSocketRelayHandlerTests {
  private func makeTextFrame(_ text: String, masked: Bool = false) -> WebSocketFrame {
    var buffer = ByteBufferAllocator().buffer(capacity: text.utf8.count)
    buffer.writeString(text)
    let maskKey: WebSocketMaskingKey? = masked ? .random() : nil
    return WebSocketFrame(fin: true, opcode: .text, maskKey: maskKey, data: buffer)
  }

  @Test
  func `frame relayed to partner channel`() throws {
    let partnerChannel = EmbeddedChannel()

    let handler = WebSocketRelayHandler(
      partnerChannel: partnerChannel,
      directionToPartner: .toClient,
      logger: .init(label: "test"),
    )
    let sourceChannel = EmbeddedChannel(handler: handler)

    let frame = makeTextFrame("hello")
    try sourceChannel.writeInbound(frame)

    let relayed = try partnerChannel.readOutbound(as: WebSocketFrame.self)
    #expect(relayed != nil)
    #expect(relayed?.opcode == .text)

    var data = try #require(relayed?.unmaskedData)
    let text = data.readString(length: data.readableBytes)
    #expect(text == "hello")

    try sourceChannel.finish(acceptAlreadyClosed: true)
    try partnerChannel.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `to server direction adds mask key`() throws {
    let partnerChannel = EmbeddedChannel()

    let handler = WebSocketRelayHandler(
      partnerChannel: partnerChannel,
      directionToPartner: .toServer,
      logger: .init(label: "test"),
    )
    let sourceChannel = EmbeddedChannel(handler: handler)

    let frame = makeTextFrame("masked")
    try sourceChannel.writeInbound(frame)

    let relayed = try partnerChannel.readOutbound(as: WebSocketFrame.self)
    #expect(relayed != nil)
    #expect(relayed?.maskKey != nil)

    try sourceChannel.finish(acceptAlreadyClosed: true)
    try partnerChannel.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `to client direction has no mask key`() throws {
    let partnerChannel = EmbeddedChannel()

    let handler = WebSocketRelayHandler(
      partnerChannel: partnerChannel,
      directionToPartner: .toClient,
      logger: .init(label: "test"),
    )
    let sourceChannel = EmbeddedChannel(handler: handler)

    let frame = makeTextFrame("unmasked", masked: true)
    try sourceChannel.writeInbound(frame)

    let relayed = try partnerChannel.readOutbound(as: WebSocketFrame.self)
    #expect(relayed != nil)
    #expect(relayed?.maskKey == nil)

    try sourceChannel.finish(acceptAlreadyClosed: true)
    try partnerChannel.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `channel inactive closes partner`() throws {
    let partnerChannel = EmbeddedChannel()

    let handler = WebSocketRelayHandler(
      partnerChannel: partnerChannel,
      directionToPartner: .toClient,
      logger: .init(label: "test"),
    )
    let sourceChannel = EmbeddedChannel(handler: handler)

    sourceChannel.pipeline.fireChannelInactive()

    (partnerChannel.eventLoop as! EmbeddedEventLoop).run()

    #expect(throws: Never.self) { try partnerChannel.closeFuture.wait() }

    try sourceChannel.finish(acceptAlreadyClosed: true)
    try partnerChannel.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `error caught closes partner`() throws {
    let partnerChannel = EmbeddedChannel()

    let handler = WebSocketRelayHandler(
      partnerChannel: partnerChannel,
      directionToPartner: .toServer,
      logger: .init(label: "test"),
    )
    let sourceChannel = EmbeddedChannel(handler: handler)

    struct TestError: Error {
    }
    sourceChannel.pipeline.fireErrorCaught(TestError())

    (partnerChannel.eventLoop as! EmbeddedEventLoop).run()
    (sourceChannel.eventLoop as! EmbeddedEventLoop).run()

    #expect(throws: Never.self) { try partnerChannel.closeFuture.wait() }

    try sourceChannel.finish(acceptAlreadyClosed: true)
    try partnerChannel.finish(acceptAlreadyClosed: true)
  }
}
