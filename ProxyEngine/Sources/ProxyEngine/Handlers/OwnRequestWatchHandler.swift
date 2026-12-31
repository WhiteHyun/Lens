import NIOCore
import NIOHTTP1

// NIO: on macOS it learns that a connection closed only while it reads from it.
final class OwnRequestWatchHandler: ChannelInboundHandler, RemovableChannelHandler {
  typealias InboundIn = HTTPServerRequestPart
  typealias InboundOut = HTTPServerRequestPart

  private var isSentByLens = false
  private var isWaitingForResponse = false

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case let .head(head): isSentByLens = head.headers.contains(name: ProxyRequestClient.transactionIDHeader)
    case .body: break
    case .end: isWaitingForResponse = isSentByLens
    }
    context.fireChannelRead(data)
  }

  func channelReadComplete(context: ChannelHandlerContext) {
    context.fireChannelReadComplete()
    if isWaitingForResponse {
      context.read()
    }
  }
}
