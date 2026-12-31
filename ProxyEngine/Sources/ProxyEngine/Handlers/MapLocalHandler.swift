import Foundation
import Logging
@preconcurrency import NIOCore
@preconcurrency import NIOHTTP1

// swiftlint:disable:next no_unchecked_sendable
final class MapLocalHandler: ChannelDuplexHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPServerRequestPart
  typealias InboundOut = HTTPServerRequestPart
  typealias OutboundIn = HTTPServerResponsePart
  typealias OutboundOut = HTTPServerResponsePart

  private let mapLocalEngine: MapLocalEngine
  private let trafficStore: TrafficStore
  private let targetHost: String
  private let transactionTracker: TransactionTracker?
  private let logger: Logger

  private static let fileIOQueue: DispatchQueue = .init(label: "com.lens.map-local-fileio", qos: .userInitiated)

  private var currentHead: HTTPRequestHead?
  private var bodyBuffer: Data = .init()
  private var isProcessingRule = false

  init(
    mapLocalEngine: MapLocalEngine,
    trafficStore: TrafficStore,
    targetHost: String,
    transactionTracker: TransactionTracker? = nil,
    logger: Logger,
  ) {
    self.mapLocalEngine = mapLocalEngine
    self.trafficStore = trafficStore
    self.targetHost = targetHost
    self.transactionTracker = transactionTracker
    self.logger = logger
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    if transactionTracker?.bypassesRules == true {
      context.fireChannelRead(data)
      return
    }
    let part = unwrapInboundIn(data)

    switch part {
    case let .head(head):
      if isProcessingRule {
        context.fireChannelRead(data)
        return
      }
      currentHead = head
      bodyBuffer = Data()

    case var .body(buffer):
      if currentHead != nil {
        if let bytes = buffer.readBytes(length: buffer.readableBytes) {
          bodyBuffer.append(contentsOf: bytes)
        }
      } else {
        context.fireChannelRead(data)
      }

    case .end:
      guard let head = currentHead else {
        context.fireChannelRead(data)
        return
      }

      let url = head.uri
      let method = head.method.rawValue
      let fullURL = PatternMatcher.constructFullURL(host: targetHost, uri: url)
      let bodyData = bodyBuffer.isEmpty ? nil : bodyBuffer

      let engine = mapLocalEngine
      let sender = transactionTracker?.sender ?? .unknown
      let eventLoop = context.eventLoop
      let capturedTransactionID = transactionTracker?.currentTransactionId

      isProcessingRule = true
      currentHead = nil
      bodyBuffer = Data()

      let promise = eventLoop.makePromise(of: MapLocalRule?.self)
      Task { @MainActor in
        let rule = engine.claimMatchingRule(fullURL: fullURL, method: method, sentBy: sender)
        promise.succeed(rule)
      }

      nonisolated(unsafe) let ctx = context
      promise.futureResult.whenComplete { [weak self] result in
        guard let self else { return }
        isProcessingRule = false
        switch result {
        case let .success(rule):
          if let rule {
            if let transactionID = capturedTransactionID {
              trafficStore.recordAppliedRule(
                transactionID: transactionID,
                rule: AppliedRule(ruleID: rule.id, ruleName: rule.name, kind: .mapLocal, phase: .response),
              )
            }
            switch rule.responseSource {
            case .localFile:
              logger.info("Map Local hit for \(method) \(url) → file: \(rule.localPath)")
              readLocalFile(context: ctx, rule: rule, requestHead: head, transactionID: capturedTransactionID)

            case .inlineBody:
              logger.info("Map Local hit for \(method) \(url) → inline body")
              sendInlineBodyResponse(context: ctx, rule: rule, requestHead: head, transactionID: capturedTransactionID)
            }
          } else {
            forwardOriginalRequest(context: ctx, head: head, body: bodyData)
          }

        case .failure:
          forwardOriginalRequest(context: ctx, head: head, body: bodyData)
        }
      }
    }
  }

  func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
    context.write(data, promise: promise)
  }

  private func sendInlineBodyResponse(
    context: ChannelHandlerContext,
    rule: MapLocalRule,
    requestHead: HTTPRequestHead,
    transactionID: UUID?,
  ) {
    let bodyText = rule.responseBody ?? ""
    let bodyData = Data(bodyText.utf8)

    var headers = HTTPHeaders()

    for (name, value) in rule.responseHeaders {
      headers.add(name: name, value: value)
    }

    if !headers.contains(name: "Content-Type") {
      let metadata = MapLocalResponseMetadataResolver.resolve(for: rule)
      headers.add(name: "Content-Type", value: metadata.contentType)
    }

    headers.add(name: "Content-Length", value: "\(bodyData.count)")
    headers.add(name: "Connection", value: "close")

    let status = HTTPResponseStatus(statusCode: rule.statusCode)
    let responseHead = HTTPResponseHead(
      version: requestHead.version,
      status: status,
      headers: headers,
    )

    recordMapLocalResponse(
      transactionID: transactionID,
      statusCode: rule.statusCode,
      headers: headers.map { ($0.name, $0.value) },
      body: bodyData,
    )

    writeHead(responseHead, transactionID: transactionID, context: context)

    if !bodyData.isEmpty {
      var buffer = context.channel.allocator.buffer(capacity: bodyData.count)
      buffer.writeBytes(bodyData)
      context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
    }

    writeEndAndClose(context: context)
  }

  private func readLocalFile(
    context: ChannelHandlerContext,
    rule: MapLocalRule,
    requestHead: HTTPRequestHead,
    transactionID: UUID?,
  ) {
    let filePath = rule.localPath
    let eventLoop = context.eventLoop
    nonisolated(unsafe) let ctx = context

    let promise = eventLoop.makePromise(of: Data.self)
    Self.fileIOQueue.async {
      do {
        let data = try Data(contentsOf: URL(fileURLWithPath: filePath))
        promise.succeed(data)
      } catch {
        promise.fail(error)
      }
    }

    promise.futureResult.whenComplete { [weak self] result in
      guard let self else { return }
      switch result {
      case let .success(fileData):
        sendLocalFileResponse(
          context: ctx,
          rule: rule,
          requestHead: requestHead,
          fileData: fileData,
          transactionID: transactionID,
        )

      case let .failure(error):
        logger.warning("Map Local file not found: \(filePath) — \(error)")
        sendErrorResponse(context: ctx, status: .badGateway, message: "Map Local: file not found")
        recordMapLocalResponse(transactionID: transactionID, statusCode: 502, headers: [], body: nil)
      }
    }
  }

  private func sendLocalFileResponse(
    context: ChannelHandlerContext,
    rule: MapLocalRule,
    requestHead: HTTPRequestHead,
    fileData: Data,
    transactionID: UUID?,
  ) {
    var headers = HTTPHeaders()

    for (name, value) in rule.responseHeaders {
      headers.add(name: name, value: value)
    }

    if !headers.contains(name: "Content-Type") {
      let metadata = MapLocalResponseMetadataResolver.resolve(for: rule)
      headers.add(name: "Content-Type", value: metadata.contentType)
    }

    headers.add(name: "Content-Length", value: "\(fileData.count)")
    headers.add(name: "Connection", value: "close")

    let status = HTTPResponseStatus(statusCode: rule.statusCode)
    let responseHead = HTTPResponseHead(
      version: requestHead.version,
      status: status,
      headers: headers,
    )

    recordMapLocalResponse(
      transactionID: transactionID,
      statusCode: rule.statusCode,
      headers: headers.map { ($0.name, $0.value) },
      body: fileData,
    )

    writeHead(responseHead, transactionID: transactionID, context: context)

    if !fileData.isEmpty {
      var buffer = context.channel.allocator.buffer(capacity: fileData.count)
      buffer.writeBytes(fileData)
      context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
    }

    writeEndAndClose(context: context)
  }

  private func writeHead(_ head: HTTPResponseHead, transactionID: UUID?, context: ChannelHandlerContext) {
    let promise = trafficStore.responseHeadWritePromise(
      transactionID: transactionID,
      on: context.eventLoop,
      cascadingTo: nil,
    )
    context.write(wrapOutboundOut(.head(head)), promise: promise)
  }

  private func recordMapLocalResponse(
    transactionID: UUID?,
    statusCode: Int,
    headers: [(String, String)],
    body: Data?,
  ) {
    guard let transactionId = transactionID else { return }
    trafficStore.recordResponse(
      transactionId: transactionId,
      statusCode: statusCode,
      statusMessage: HTTPResponseStatus(statusCode: statusCode).reasonPhrase,
      headers: headers,
      body: body,
    )
  }

  private func sendErrorResponse(
    context: ChannelHandlerContext,
    status: HTTPResponseStatus,
    message: String,
  ) {
    let body = message
    var headers = HTTPHeaders()
    headers.add(name: "Content-Type", value: "text/plain")
    headers.add(name: "Content-Length", value: "\(body.utf8.count)")
    headers.add(name: "Connection", value: "close")

    let head = HTTPResponseHead(version: .http1_1, status: status, headers: headers)
    context.write(wrapOutboundOut(.head(head)), promise: nil)

    var buffer = context.channel.allocator.buffer(capacity: body.utf8.count)
    buffer.writeString(body)
    context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)

    writeEndAndClose(context: context)
  }

  private func writeEndAndClose(context: ChannelHandlerContext) {
    let flushPromise = context.eventLoop.makePromise(of: Void.self)
    nonisolated(unsafe) let ctx = context
    flushPromise.futureResult.whenComplete { _ in
      ctx.close(promise: nil)
    }
    context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: flushPromise)
  }

  private func forwardOriginalRequest(
    context: ChannelHandlerContext,
    head: HTTPRequestHead,
    body: Data?,
  ) {
    context.fireChannelRead(wrapInboundOut(.head(head)))

    if let body, !body.isEmpty {
      var buffer = context.channel.allocator.buffer(capacity: body.count)
      buffer.writeBytes(body)
      context.fireChannelRead(wrapInboundOut(.body(buffer)))
    }

    context.fireChannelRead(wrapInboundOut(.end(nil)))
  }
}
