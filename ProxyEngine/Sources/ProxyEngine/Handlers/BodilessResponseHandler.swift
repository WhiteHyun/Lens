import NIOCore
import NIOHTTP1

final class BodilessResponseHandler: ChannelDuplexHandler, RemovableChannelHandler {
  typealias InboundIn = HTTPServerRequestPart
  typealias InboundOut = HTTPServerRequestPart
  typealias OutboundIn = HTTPServerResponsePart
  typealias OutboundOut = HTTPServerResponsePart

  private let transactionTracker: TransactionTracker
  private var methods: CircularBuffer<HTTPMethod> = []
  private var isBodiless = false

  init(transactionTracker: TransactionTracker) {
    self.transactionTracker = transactionTracker
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    if case let .head(head) = unwrapInboundIn(data) {
      methods.append(head.method)
    }
    context.fireChannelRead(data)
  }

  func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
    switch unwrapOutboundIn(data) {
    case let .head(head):
      let status = head.status
      isBodiless = !status.mayHaveResponseBody
      if status.isInterim || (isBodiless && transactionTracker.receivesEventStream) {
        writeLast(data, context: context, promise: promise)
        return
      }
      if methods.popFirst() == .HEAD {
        isBodiless = true
      }
      context.write(data, promise: promise)

    case .body where isBodiless:
      promise?.succeed(())

    case .end where isBodiless:
      context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer()))), promise: promise)

    case .body, .end:
      context.write(data, promise: promise)
    }
  }

  private func writeLast(_ head: NIOAny, context: ChannelHandlerContext, promise: EventLoopPromise<Void>?) {
    transactionTracker.isClosedByLens = true
    let written = context.eventLoop.makePromise(of: Void.self)
    written.futureResult.cascade(to: promise)
    nonisolated(unsafe) let ctx = context
    written.futureResult.whenComplete { _ in
      ctx.close(promise: nil)
    }
    context.writeAndFlush(head, promise: written)
  }
}

extension HTTPResponseStatus {
  var isInterim: Bool {
    (100 ..< 200).contains(code) && self != .switchingProtocols
  }
}
