import Foundation
@preconcurrency import NIOCore
@preconcurrency import NIOHTTP1

enum OutboundHeadRefusal: Error, Equatable {
  case header
  case requestLine
  case statusLine

  init?(writeError error: any Error) {
    if let refusal = error as? Self {
      self = refusal
    } else if (error as? HTTPParserError) == .invalidHeaderToken {
      self = .header
    } else {
      return nil
    }
  }

  var requestRefusalMessage: String {
    switch self {
    case .header, .statusLine:
      "A header has a line break or another character HTTP doesn’t allow, so Lens didn’t send the request."
    case .requestLine:
      "The method or URL has a space, a line break or another character HTTP doesn’t allow, so Lens didn’t send the request."
    }
  }

  static let tokenBytes: Set<UInt8> = .init(
    "!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8
  )
}

extension HTTPRequestHead {
  var hasValidRequestLine: Bool {
    !method.rawValue.isEmpty
      && method.rawValue.utf8.allSatisfy(OutboundHeadRefusal.tokenBytes.contains)
      && !uri.isEmpty
      && uri.utf8.allSatisfy { $0 > 0x20 && $0 != 0x7F }
  }
}

extension HTTPResponseStatus {
  // NIO: the origin's decoder takes any byte but a line break in the reason phrase.
  var hasValidReasonPhrase: Bool {
    !reasonPhrase.utf8.contains { $0 == 0x0A || $0 == 0x0D }
  }
}

final class HTTPStatusLineValidator: ChannelOutboundHandler, RemovableChannelHandler {
  typealias OutboundIn = HTTPServerResponsePart
  typealias OutboundOut = HTTPServerResponsePart

  private var dropping = false

  func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
    guard !dropping else {
      promise?.fail(OutboundHeadRefusal.statusLine)
      return
    }
    if case let .head(head) = unwrapOutboundIn(data), !head.status.hasValidReasonPhrase {
      dropping = true
      promise?.fail(OutboundHeadRefusal.statusLine)
      context.fireErrorCaught(OutboundHeadRefusal.statusLine)
      return
    }
    context.write(data, promise: promise)
  }
}

extension TrafficStore {
  nonisolated func responseHeadWritePromise(
    transactionID: UUID?,
    on eventLoop: EventLoop,
    cascadingTo promise: EventLoopPromise<Void>?,
  ) -> EventLoopPromise<Void> {
    let written = eventLoop.makePromise(of: Void.self)
    written.futureResult.whenFailure { [self] error in
      guard let transactionID, OutboundHeadRefusal(writeError: error) != nil else { return }
      recordFailure(transactionId: transactionID)
    }
    if let promise {
      written.futureResult.cascade(to: promise)
    }
    return written
  }
}
