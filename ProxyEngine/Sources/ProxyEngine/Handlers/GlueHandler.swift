import Logging
@preconcurrency import NIOCore

// swiftlint:disable:next no_unchecked_sendable
final class GlueHandler: ChannelDuplexHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = ByteBuffer
  typealias InboundOut = ByteBuffer
  typealias OutboundIn = ByteBuffer
  typealias OutboundOut = ByteBuffer

  private var partner: Channel?
  private let logger: Logger

  init(logger: Logger) {
    self.logger = logger
  }

  static func wire(
    _ channel1: Channel,
    _ channel2: Channel,
    logger: Logger,
  ) -> EventLoopFuture<Void> {
    let glue1 = GlueHandler(logger: logger)
    let glue2 = GlueHandler(logger: logger)
    glue1.partner = channel2
    glue2.partner = channel1

    return channel1.pipeline.addHandler(glue1).and(
      channel2.pipeline.addHandler(glue2)
    ).map { _ in }
  }

  func channelRead(context _: ChannelHandlerContext, data: NIOAny) {
    let buffer = unwrapInboundIn(data)
    partner?.write(buffer, promise: nil)
  }

  func channelReadComplete(context _: ChannelHandlerContext) {
    partner?.flush()
  }

  func channelInactive(context: ChannelHandlerContext) {
    partner?.close(promise: nil)
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: Error) {
    logger.debug("GlueHandler error: \(error)")
    partner?.close(promise: nil)
    context.close(promise: nil)
  }

  func channelWritabilityChanged(context: ChannelHandlerContext) {
    if context.channel.isWritable {
      partner?.read()
    } else {
    }
    context.fireChannelWritabilityChanged()
  }

  func read(context: ChannelHandlerContext) {
    if let partner, !partner.isWritable {
      return
    }
    context.read()
  }
}
