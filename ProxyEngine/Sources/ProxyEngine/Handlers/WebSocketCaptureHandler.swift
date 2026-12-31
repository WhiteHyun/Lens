import Foundation
import Logging
@preconcurrency import NIOCore
@preconcurrency import NIOWebSocket

// swiftlint:disable:next no_unchecked_sendable
final class WebSocketCaptureHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = WebSocketFrame
  typealias InboundOut = WebSocketFrame

  private let direction: WebSocketMessage.Direction
  private let transactionId: UUID?
  private let trafficStore: TrafficStore
  private let logger: Logger

  private var fragmentBuffer: Data = .init()
  private var fragmentInitialOpcode: WebSocketMessage.Opcode?

  init(
    direction: WebSocketMessage.Direction,
    transactionId: UUID?,
    trafficStore: TrafficStore,
    logger: Logger,
  ) {
    self.direction = direction
    self.transactionId = transactionId
    self.trafficStore = trafficStore
    self.logger = logger
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let frame = unwrapInboundIn(data)

    guard let transactionId else {
      context.fireChannelRead(data)
      return
    }

    let opcode = mapOpcode(frame.opcode)
    var unmaskedData = frame.unmaskedData
    let bytes = unmaskedData.readBytes(length: unmaskedData.readableBytes) ?? []
    let payload = Data(bytes)

    let message = WebSocketMessage(
      direction: direction,
      opcode: opcode,
      payload: payload,
    )

    trafficStore.recordWebSocketMessage(transactionId: transactionId, message: message)

    logger.trace("WebSocket \(direction.rawValue) \(opcode.rawValue) frame, \(payload.count) bytes")

    // RFC 6455 5.4: control frames can come in the middle of a fragmented message.
    let isControlFrame = opcode == .ping || opcode == .pong || opcode == .close
    if !isControlFrame {
      if !frame.fin {
        if opcode != .continuation {
          fragmentInitialOpcode = opcode
          fragmentBuffer = payload
        } else {
          fragmentBuffer.append(payload)
        }
      } else if fragmentInitialOpcode != nil {
        fragmentBuffer.append(payload)

        let assembled = WebSocketMessage(
          direction: direction,
          opcode: fragmentInitialOpcode!,
          payload: fragmentBuffer,
        )
        trafficStore.recordWebSocketMessage(transactionId: transactionId, message: assembled)

        logger.trace(
          "WebSocket \(direction.rawValue) assembled \(fragmentInitialOpcode!.rawValue) message, \(fragmentBuffer.count) bytes"
        )

        fragmentBuffer = Data()
        fragmentInitialOpcode = nil
      }
    }

    context.fireChannelRead(data)
  }

  private func mapOpcode(_ opcode: WebSocketOpcode) -> WebSocketMessage.Opcode {
    switch opcode {
    case .text: .text
    case .binary: .binary
    case .ping: .ping
    case .pong: .pong
    case .connectionClose: .close
    case .continuation: .continuation
    default: .binary
    }
  }
}

// swiftlint:disable:next no_unchecked_sendable
final class WebSocketRelayHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = WebSocketFrame

  enum RelayDirection {
    case toServer
    case toClient
  }

  private let partnerChannel: Channel
  private let directionToPartner: RelayDirection
  private let logger: Logger

  init(
    partnerChannel: Channel,
    directionToPartner: RelayDirection,
    logger: Logger,
  ) {
    self.partnerChannel = partnerChannel
    self.directionToPartner = directionToPartner
    self.logger = logger
  }

  func channelRead(context _: ChannelHandlerContext, data: NIOAny) {
    let frame = unwrapInboundIn(data)

    let relayedData = frame.unmaskedData
    let maskKey: WebSocketMaskingKey? =
      switch directionToPartner {
      case .toServer:
        WebSocketMaskingKey.random()
      case .toClient:
        nil
      }

    let newFrame = WebSocketFrame(
      fin: frame.fin,
      opcode: frame.opcode,
      maskKey: maskKey,
      data: relayedData,
    )

    partnerChannel.writeAndFlush(newFrame, promise: nil)
  }

  func channelReadComplete(context: ChannelHandlerContext) {
    partnerChannel.flush()
    context.fireChannelReadComplete()
  }

  func channelInactive(context: ChannelHandlerContext) {
    partnerChannel.close(promise: nil)
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: Error) {
    logger.debug("WebSocketRelayHandler error: \(error)")
    partnerChannel.close(promise: nil)
    context.close(promise: nil)
  }
}
