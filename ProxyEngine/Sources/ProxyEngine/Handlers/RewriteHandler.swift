import Foundation
import Logging
@preconcurrency import NIOCore
@preconcurrency import NIOHTTP1

// swiftlint:disable:next no_unchecked_sendable
final class RewriteHandler: ChannelDuplexHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPServerRequestPart
  typealias InboundOut = HTTPServerRequestPart
  typealias OutboundIn = HTTPServerResponsePart
  typealias OutboundOut = HTTPServerResponsePart

  private let rewriteEngine: RewriteEngine
  private let trafficStore: TrafficStore
  private let targetHost: String
  private let origin: String?
  private let transactionTracker: TransactionTracker?
  private let maxBodyCaptureSize: Int
  private let logger: Logger

  private var currentHead: HTTPRequestHead?
  private var bodyBuffer: Data = .init()

  private var currentResponseHead: HTTPResponseHead?
  private var responseBodyBuffer: Data = .init()
  private var responseRules: [RewriteRule] = []
  private var responseTransactionID: UUID?
  private var responsePassesThrough = false
  private var checkingResponseRules = false
  private var deferredResponseParts: [(HTTPServerResponsePart, EventLoopPromise<Void>?)] = []
  private var channelClosed = false
  private var eventStreamBuffer: Data?
  private var eventStreamDecoder: StreamingContentDecoder?
  private var lastStreamPreviewTime: Date = .distantPast
  private let maximumEventSize = 1_048_576

  private struct PendingRewrite {
    let transactionID: UUID?
    let method: String
    let url: String
    var requestedURL: String?
  }

  private var pendingResponses: [PendingRewrite] = []

  init(
    rewriteEngine: RewriteEngine,
    trafficStore: TrafficStore,
    targetHost: String,
    origin: String? = nil,
    transactionTracker: TransactionTracker? = nil,
    maxBodyCaptureSize: Int = 10_485_760,
    logger: Logger,
  ) {
    self.rewriteEngine = rewriteEngine
    self.trafficStore = trafficStore
    self.targetHost = targetHost
    self.origin = origin
    self.transactionTracker = transactionTracker
    self.maxBodyCaptureSize = max(0, maxBodyCaptureSize)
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

      let method = head.method.rawValue
      let fullURL = PatternMatcher.constructFullURL(host: targetHost, uri: head.uri)
      let bodyData = bodyBuffer.isEmpty ? nil : bodyBuffer

      let requestTransactionID = transactionTracker?.currentTransactionId

      currentHead = nil
      bodyBuffer = Data()

      let engine = rewriteEngine
      let sender = transactionTracker?.sender ?? .unknown
      let eventLoop = context.eventLoop

      let promise = eventLoop.makePromise(of: [RewriteRule].self)
      Task { @MainActor in
        promise.succeed(engine.matchingRules(fullURL: fullURL, method: method, sentBy: sender))
      }

      nonisolated(unsafe) let ctx = context
      promise.futureResult.whenComplete { [weak self] result in
        guard let self else { return }
        switch result {
        case let .success(rules):
          let requestActions = rules.flatMap(\.actions).filter { $0.phase == .request }
          if !requestActions.isEmpty {
            logger
              .info("Rewrite: applying \(requestActions.count) request action(s) to \(method) \(fullURL)")
            let (newHead, newBody) = engine.applyRequestActions(
              requestActions,
              head: head,
              body: bodyData,
              origin: origin,
            )
            recordAppliedRules(rules, phase: .request, transactionID: requestTransactionID)
            enqueuePendingResponse(
              transactionID: requestTransactionID,
              method: method,
              url: newHead.uri,
              requestedURL: newHead.uri == head.uri ? nil : head.uri,
            )
            forwardRequest(context: ctx, head: newHead, body: newBody)
          } else {
            enqueuePendingResponse(transactionID: requestTransactionID, method: method, url: head.uri)
            forwardRequest(context: ctx, head: head, body: bodyData)
          }

        case .failure:
          enqueuePendingResponse(transactionID: requestTransactionID, method: method, url: head.uri)
          forwardRequest(context: ctx, head: head, body: bodyData)
        }
      }
    }
  }

  private func enqueuePendingResponse(transactionID: UUID?, method: String, url: String, requestedURL: String? = nil) {
    pendingResponses.append(PendingRewrite(
      transactionID: transactionID,
      method: method,
      url: url,
      requestedURL: requestedURL,
    ))
  }

  func write(context: ChannelHandlerContext, data: NIOAny, promise incomingPromise: EventLoopPromise<Void>?) {
    if transactionTracker?.bypassesRules == true {
      context.write(data, promise: incomingPromise)
      return
    }
    guard !channelClosed else {
      incomingPromise?.fail(ChannelError.ioOnClosedChannel)
      return
    }
    let part = unwrapOutboundIn(data)
    let promise: EventLoopPromise<Void>?
    if case .end = part {
      promise = incomingPromise
    } else {
      incomingPromise?.succeed(())
      promise = nil
    }
    if checkingResponseRules {
      deferredResponseParts.append((part, promise))
      return
    }
    switch part {
    case let .head(head):
      let isFinal = head.status.code >= 200 || head.status == .switchingProtocols
      let pending = isFinal
        ? (pendingResponses.isEmpty ? nil : pendingResponses.removeFirst())
        : pendingResponses.first
      responseTransactionID = pending?.transactionID
      currentResponseHead = head
      responseBodyBuffer = Data()
      lastStreamPreviewTime = .distantPast
      checkingResponseRules = true
      let engine = rewriteEngine
      let sender = transactionTracker?.sender ?? .unknown
      let fullURLs = [pending?.url ?? "", pending?.requestedURL].compactMap(\.self)
        .map { PatternMatcher.constructFullURL(host: targetHost, uri: $0) }
      let method = pending?.method ?? ""
      let lookup = context.eventLoop.makePromise(of: [RewriteRule].self)
      Task { @MainActor in
        let matched = Set(fullURLs.flatMap { engine.matchingRules(fullURL: $0, method: method, sentBy: sender) }.map(\.id))
        lookup.succeed(engine.rules.filter { matched.contains($0.id) })
      }
      nonisolated(unsafe) let ctx = context
      lookup.futureResult.whenSuccess { [weak self] rules in
        guard let self, !self.channelClosed else {
          promise?.fail(ChannelError.ioOnClosedChannel)
          return
        }
        responseRules = rules
        let actions = rules.flatMap(\.actions).filter { $0.phase == .response && $0.isActionable }
        let needsBody = actions.contains { $0.type == .modifyBody || $0.type == .replaceBody }
        let isEventStream = head.headers.first(name: "Content-Type")?.lowercased().hasPrefix("text/event-stream") == true
        let hasBody = method != "HEAD" && head.status.code >= 200 && head.status.code != 204 && head.status.code != 304
        eventStreamBuffer = isEventStream && needsBody && hasBody ? Data() : nil
        do {
          eventStreamDecoder = try eventStreamBuffer.map { _ in
            try StreamingContentDecoder(encodings: head.headers["Content-Encoding"])
          }
        } catch {
          failEventStream(context: ctx, error: error, promise: promise)
          return
        }
        responsePassesThrough = !needsBody || isEventStream || head.status.code < 200 || method == "HEAD"
        checkingResponseRules = false
        if responsePassesThrough {
          let headerActions = actions.filter { $0.type != .modifyBody && $0.type != .replaceBody }
          var (rewritten, _) = engine.applyResponseActions(headerActions, head: head, body: nil)
          if eventStreamBuffer != nil {
            rewritten.headers.remove(name: "Content-Length")
            rewritten.headers.remove(name: "Content-Encoding")
            rewritten.headers.remove(name: "Content-MD5")
            rewritten.headers.remove(name: "Digest")
            rewritten.headers.replaceOrAdd(name: "Transfer-Encoding", value: "chunked")
          }
          currentResponseHead = rewritten
          recordAppliedRules(rules, phase: .response, transactionID: responseTransactionID)
          ctx.write(wrapOutboundOut(.head(rewritten)), promise: headWritePromise(context: ctx, cascadingTo: promise))
        } else {
          promise?.succeed(())
        }
        drainResponseParts(context: ctx)
        ctx.flush()
      }

    case let .body(ioData):
      if eventStreamBuffer != nil, case let .byteBuffer(buffer) = ioData {
        do {
          try eventStreamDecoder?.decode(Data(buffer.readableBytesView)) { decoded in
            eventStreamBuffer?.append(decoded)
            try forwardEventFrames(context: context, finishing: false)
          }
          if
            let head = currentResponseHead, !responseBodyBuffer.isEmpty,
            Date().timeIntervalSince(lastStreamPreviewTime) >= 0.1 {
            recordModifiedResponse(head: head, body: responseBodyBuffer, actions: responseRules.flatMap(\.actions))
            lastStreamPreviewTime = Date()
          }
        } catch { failEventStream(context: context, error: error, promise: promise) }
      } else if responsePassesThrough {
        if
          !responseRules.isEmpty, case var .byteBuffer(buffer) = ioData,
          let bytes = buffer.readBytes(length: min(buffer.readableBytes, max(0, maxBodyCaptureSize - responseBodyBuffer.count))) {
          responseBodyBuffer.append(contentsOf: bytes)
        }
        context.write(data, promise: promise)
      } else {
        if case var .byteBuffer(buffer) = ioData, let bytes = buffer.readBytes(length: buffer.readableBytes) {
          responseBodyBuffer.append(contentsOf: bytes)
        }
        promise?.succeed(())
      }

    case let .end(trailers):
      guard let head = currentResponseHead else {
        context.write(data, promise: promise)
        return
      }
      if eventStreamBuffer != nil {
        do {
          try eventStreamDecoder?.finish()
          try forwardEventFrames(context: context, finishing: true)
        } catch {
          failEventStream(context: context, error: error, promise: promise)
          return
        }
      }
      let body = responseBodyBuffer.isEmpty ? nil : responseBodyBuffer
      let actions = responseRules.flatMap(\.actions).filter { $0.phase == .response && $0.isActionable }
      if responsePassesThrough {
        recordModifiedResponse(head: head, body: body, actions: actions)
        context.write(wrapOutboundOut(.end(trailers)), promise: promise)
      } else {
        let (newHead, newBody) = rewriteEngine.applyResponseActions(actions, head: head, body: body)
        recordAppliedRules(responseRules, phase: .response, transactionID: responseTransactionID)
        recordModifiedResponse(head: newHead, body: newBody, actions: actions)
        forwardResponse(context: context, head: newHead, body: newBody, promise: promise, trailers: trailers)
      }
      currentResponseHead = nil
      responseBodyBuffer = Data()
      responseRules = []
      eventStreamBuffer = nil
      eventStreamDecoder = nil
    }
  }

  private func forwardEventFrames(context: ChannelHandlerContext, finishing: Bool) throws {
    guard let head = currentResponseHead else { return }
    let actions = responseRules.flatMap(\.actions).filter {
      $0.phase == .response && ($0.type == .modifyBody || $0.type == .replaceBody)
    }
    while let buffer = eventStreamBuffer, !buffer.isEmpty {
      let separators = [Data([10, 10]), Data([13, 10, 13, 10]), Data([13, 13])]
      let boundary = separators.compactMap { buffer.range(of: $0) }.min { $0.lowerBound < $1.lowerBound }
      guard let end = boundary?.upperBound ?? (finishing ? buffer.endIndex : nil) else {
        if buffer.count > maximumEventSize {
          throw ContentEncodingDecoder.DecodeError.outputSizeLimitExceeded
        }
        return
      }
      guard end - buffer.startIndex <= maximumEventSize else { throw ContentEncodingDecoder.DecodeError.outputSizeLimitExceeded }
      let event = Data(buffer[..<end])
      eventStreamBuffer = Data(buffer[end...])
      let (_, rewritten) = rewriteEngine.applyResponseActions(actions, head: head, body: event)
      if let rewritten, !rewritten.isEmpty {
        responseBodyBuffer.append(rewritten.prefix(max(0, maxBodyCaptureSize - responseBodyBuffer.count)))
        context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: rewritten)))), promise: nil)
      }
    }
  }

  private func failEventStream(context: ChannelHandlerContext, error: Error, promise: EventLoopPromise<Void>?) {
    logger.warning("SSE rewrite failed: \(error)")
    promise?.fail(error)
    if let responseTransactionID {
      trafficStore.recordFailure(transactionId: responseTransactionID)
    }
    channelClosed = true
    for (_, deferredPromise) in deferredResponseParts {
      deferredPromise?.fail(error)
    }
    deferredResponseParts.removeAll()
    eventStreamBuffer = nil
    eventStreamDecoder = nil
    context.close(promise: nil)
  }

  private func recordModifiedResponse(head: HTTPResponseHead, body: Data?, actions: [RewriteAction]) {
    guard !actions.isEmpty, let responseTransactionID else { return }
    trafficStore.recordModifiedResponse(
      transactionID: responseTransactionID,
      modified: ModifiedResponse(
        statusCode: Int(head.status.code),
        statusMessage: head.status.reasonPhrase,
        headers: head.headers.map { ($0.name, $0.value) },
        body: head.status.mayHaveResponseBody ? body : nil,
      ),
    )
  }

  private func drainResponseParts(context: ChannelHandlerContext) {
    while !checkingResponseRules, !deferredResponseParts.isEmpty, !channelClosed {
      let (part, promise) = deferredResponseParts.removeFirst()
      write(context: context, data: wrapOutboundOut(part), promise: promise)
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    channelClosed = true
    for (_, promise) in deferredResponseParts {
      promise?.fail(ChannelError.ioOnClosedChannel)
    }
    deferredResponseParts.removeAll()
    responseBodyBuffer = Data()
    eventStreamBuffer = nil
    eventStreamDecoder = nil
    context.fireChannelInactive()
  }

  private func recordAppliedRules(_ rules: [RewriteRule], phase: AppliedRule.Phase, transactionID: UUID?) {
    guard let transactionID else { return }
    let actionPhase: RewritePhase = phase == .request ? .request : .response
    for rule in rules where rule.actions.contains(where: { $0.phase == actionPhase && $0.isActionable }) {
      trafficStore.recordAppliedRule(
        transactionID: transactionID,
        rule: AppliedRule(ruleID: rule.id, ruleName: rule.name, kind: .rewrite, phase: phase),
      )
    }
  }

  private func forwardRequest(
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

  private func headWritePromise(
    context: ChannelHandlerContext,
    cascadingTo promise: EventLoopPromise<Void>?,
  ) -> EventLoopPromise<Void> {
    trafficStore.responseHeadWritePromise(transactionID: responseTransactionID, on: context.eventLoop, cascadingTo: promise)
  }

  private func forwardResponse(
    context: ChannelHandlerContext,
    head: HTTPResponseHead,
    body: Data?,
    promise: EventLoopPromise<Void>?,
    trailers: HTTPHeaders? = nil,
  ) {
    context.write(wrapOutboundOut(.head(head)), promise: headWritePromise(context: context, cascadingTo: nil))

    if let body, !body.isEmpty {
      var buffer = context.channel.allocator.buffer(capacity: body.count)
      buffer.writeBytes(body)
      context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
    }

    context.write(wrapOutboundOut(.end(trailers)), promise: promise)
    context.flush()
  }
}
