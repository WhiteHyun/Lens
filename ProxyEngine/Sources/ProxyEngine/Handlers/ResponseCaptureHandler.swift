import Foundation
import Logging
import NIOCore
import NIOHTTP1

// swiftlint:disable:next no_unchecked_sendable
final class ResponseCaptureHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPClientResponsePart
  typealias InboundOut = HTTPClientResponsePart

  private let trafficStore: TrafficStore
  private let maxBodyCaptureSize: Int
  private let logger: Logger

  private let transactionIdProvider: () -> UUID?

  private let transactionTracker: TransactionTracker?

  private var statusCode: Int?
  private var statusMessage: String?
  private var headers: [(String, String)] = []
  private var bodyBuffer: Data = .init()
  private var firstByteTime: Date?
  private var transactionId: UUID?
  private var currentResponseCompletesRequest = true
  private var lastPublishedSize = 0
  private var lastPublishTime: Date = .distantPast

  init(
    trafficStore: TrafficStore,
    transactionIdProvider: @escaping () -> UUID?,
    transactionTracker: TransactionTracker? = nil,
    maxBodyCaptureSize: Int = 10_485_760,
    logger: Logger,
  ) {
    self.trafficStore = trafficStore
    self.transactionIdProvider = transactionIdProvider
    self.transactionTracker = transactionTracker
    self.maxBodyCaptureSize = max(0, maxBodyCaptureSize)
    self.logger = logger
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let part = unwrapInboundIn(data)

    switch part {
    case let .head(head):
      transactionId = transactionTracker?.peekAwaitingResponse() ?? transactionIdProvider()
      currentResponseCompletesRequest = head.status.code >= 200 || head.status == .switchingProtocols
      firstByteTime = Date()
      statusCode = Int(head.status.code)
      statusMessage = head.status.reasonPhrase
      headers = head.headers.map { ($0.name, $0.value) }
      bodyBuffer = Data()

      if head.status.code >= 200 {
        publishResponse(isComplete: false)
      }

      if head.status.code == 101 {
        let isWebSocketUpgrade = head.headers.contains(where: {
          $0.name.lowercased() == "upgrade" && $0.value.lowercased() == "websocket"
        })
        if isWebSocketUpgrade {
          transactionTracker?.webSocketUpgradeDetected = true
        }
      }

    case var .body(buffer):
      if let bytes = buffer.readBytes(length: min(buffer.readableBytes, max(0, maxBodyCaptureSize - bodyBuffer.count))) {
        bodyBuffer.append(contentsOf: bytes)
      }

    case .end:
      if currentResponseCompletesRequest {
        publishResponse(isComplete: true)
      }

      if currentResponseCompletesRequest {
        transactionTracker?.dequeueAwaitingResponse()
      }

      resetState()
    }

    context.fireChannelRead(data)
  }

  func channelReadComplete(context: ChannelHandlerContext) {
    if
      currentResponseCompletesRequest, bodyBuffer.count != lastPublishedSize,
      lastPublishedSize == 0 || Date().timeIntervalSince(lastPublishTime) >= 0.1 {
      publishResponse(isComplete: false)
    }
    context.fireChannelReadComplete()
  }

  private func publishResponse(isComplete: Bool) {
    guard let transactionId, let statusCode, let statusMessage else { return }
    trafficStore.recordResponse(
      transactionId: transactionId,
      statusCode: statusCode,
      statusMessage: statusMessage,
      headers: headers,
      body: bodyBuffer.isEmpty ? nil : bodyBuffer,
      firstByteTime: firstByteTime,
      isComplete: isComplete,
    )
    lastPublishedSize = bodyBuffer.count
    lastPublishTime = Date()
  }

  private func resetState() {
    statusCode = nil
    statusMessage = nil
    headers = []
    bodyBuffer = Data()
    firstByteTime = nil
    transactionId = nil
    currentResponseCompletesRequest = true
    lastPublishedSize = 0
    lastPublishTime = .distantPast
  }
}
