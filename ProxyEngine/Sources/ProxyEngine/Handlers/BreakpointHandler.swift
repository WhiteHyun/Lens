import Foundation
import Logging
@preconcurrency import NIOCore
@preconcurrency import NIOHTTP1

// swiftlint:disable:next no_unchecked_sendable
final class BreakpointHandler: ChannelDuplexHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPServerRequestPart
  typealias InboundOut = HTTPServerRequestPart
  typealias OutboundIn = HTTPServerResponsePart
  typealias OutboundOut = HTTPServerResponsePart

  private struct PendingRequest {
    let head: HTTPRequestHead
    let body: Data?
    let transactionId: UUID
  }

  private struct RequestContext {
    let method: String
    let url: String
    let headers: [(String, String)]
    let body: Data?
    let transactionId: UUID
  }

  private struct PendingResponse {
    let head: HTTPResponseHead
    let body: Data?
    var trailers: HTTPHeaders?
    let promise: EventLoopPromise<Void>?
    let requestContext: RequestContext?
    var streaming: Bool = false
    var rule: BreakpointRule?
  }

  private let breakpointEngine: BreakpointEngine
  private let trafficStore: TrafficStore
  private let targetHost: String
  private let transactionTracker: TransactionTracker?
  private let logger: Logger

  private var currentHead: HTTPRequestHead?
  private var bodyBuffer: Data = .init()
  private var inboundQueue: [PendingRequest] = []
  private var isProcessingRequest = false

  private var currentResponseHead: HTTPResponseHead?
  private var responseBodyBuffer: Data = .init()
  private var responsePassesThrough = false
  private var checkingResponseRule = false
  private var pausedStreamReads = false
  private var responseContext: RequestContext?
  private var responseRule: BreakpointRule?
  private var deferredResponseParts: [(HTTPServerResponsePart, EventLoopPromise<Void>?)] = []

  private var requestContextQueue: [RequestContext] = []

  private var outboundQueue: [PendingResponse] = []
  private var isProcessingResponse = false

  private var pendingInterceptionIds: Set<UUID> = []

  private var channelClosed = false

  init(
    breakpointEngine: BreakpointEngine,
    trafficStore: TrafficStore,
    targetHost: String,
    transactionTracker: TransactionTracker? = nil,
    logger: Logger,
  ) {
    self.breakpointEngine = breakpointEngine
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
      currentHead = head
      bodyBuffer = Data()

    case let .body(buffer):
      var buf = buffer
      if let bytes = buf.readBytes(length: buf.readableBytes) {
        bodyBuffer.append(contentsOf: bytes)
      }

    case .end:
      guard let head = currentHead else {
        context.fireChannelRead(data)
        return
      }

      let bodyData = bodyBuffer.isEmpty ? nil : bodyBuffer
      let transactionId = transactionTracker?.currentTransactionId ?? UUID()
      inboundQueue.append(PendingRequest(head: head, body: bodyData, transactionId: transactionId))

      currentHead = nil
      bodyBuffer = Data()

      pumpInbound(context: context)
    }
  }

  private func pumpInbound(context: ChannelHandlerContext) {
    guard !isProcessingRequest, !channelClosed, !inboundQueue.isEmpty else { return }
    let request = inboundQueue.removeFirst()
    isProcessingRequest = true
    processRequest(request, context: context)
  }

  private func advanceInbound(context: ChannelHandlerContext) {
    isProcessingRequest = false
    pumpInbound(context: context)
  }

  private func processRequest(_ request: PendingRequest, context: ChannelHandlerContext) {
    let head = request.head
    let url = head.uri
    let method = head.method.rawValue
    let headers = head.headers.map { ($0.name, $0.value) }
    let bodyData = request.body
    let transactionId = request.transactionId

    let engine = breakpointEngine
    let sender = transactionTracker?.sender ?? .unknown
    let fullURL = Self.constructFullURL(host: targetHost, uri: url)
    let eventLoop = context.eventLoop

    let promise = eventLoop.makePromise(of: BreakpointRule?.self)
    Task { @MainActor in
      let rule = engine.matchingRule(fullURL: fullURL, method: method, phase: .request, sentBy: sender)
      promise.succeed(rule)
    }

    let requestContext = RequestContext(
      method: method,
      url: url,
      headers: headers,
      body: bodyData,
      transactionId: transactionId,
    )

    nonisolated(unsafe) let ctx = context
    promise.futureResult.whenComplete { [weak self] result in
      guard let self else { return }
      guard !channelClosed else { return }
      switch result {
      case let .success(rule):
        if let rule {
          logger.info("Breakpoint hit for \(method) \(url)")

          let interceptionId = UUID()
          pendingInterceptionIds.insert(interceptionId)
          let future = engine.publishInterception(
            interceptionId: interceptionId,
            transactionId: transactionId,
            phase: .request,
            rule: rule,
            method: method,
            url: url,
            host: targetHost,
            headers: headers,
            body: bodyData,
            eventLoop: eventLoop,
          )

          future.whenSuccess { resolution in
            self.clearPending(interceptionId)
            guard !self.channelClosed else { return }
            self.trafficStore.recordAppliedRule(
              transactionID: transactionId,
              rule: AppliedRule(ruleID: rule.id, ruleName: rule.name, kind: .breakpoint, phase: .request),
            )
            self.recordRequestContext(requestContext)
            self.forwardResolvedRequest(
              context: ctx,
              resolution: resolution,
              originalHead: head,
              originalBody: bodyData,
              transactionId: transactionId,
            )
            self.advanceInbound(context: ctx)
          }

          future.whenFailure { error in
            self.clearPending(interceptionId)
            self.logger.warning("Breakpoint cancelled: \(error)")
            guard !self.channelClosed else { return }
            if case BreakpointError.dropped = error {
              self.trafficStore.recordAppliedRule(
                transactionID: transactionId,
                rule: AppliedRule(ruleID: rule.id, ruleName: rule.name, kind: .breakpoint, phase: .request),
              )
              self.trafficStore.recordFailure(transactionId: transactionId)
              ctx.close(promise: nil)
            } else {
              self.recordRequestContext(requestContext)
              self.forwardOriginalRequest(
                context: ctx,
                head: head,
                body: bodyData,
                transactionId: transactionId,
              )
              self.advanceInbound(context: ctx)
            }
          }
        } else {
          recordRequestContext(requestContext)
          forwardOriginalRequest(
            context: ctx,
            head: head,
            body: bodyData,
            transactionId: transactionId,
          )
          advanceInbound(context: ctx)
        }

      case .failure:
        recordRequestContext(requestContext)
        forwardOriginalRequest(
          context: ctx,
          head: head,
          body: bodyData,
          transactionId: transactionId,
        )
        advanceInbound(context: ctx)
      }
    }
  }

  private func recordRequestContext(_ requestContext: RequestContext) {
    requestContextQueue.append(requestContext)
  }

  func channelInactive(context: ChannelHandlerContext) {
    channelClosed = true
    inboundQueue.removeAll()
    requestContextQueue.removeAll()
    for pending in outboundQueue {
      pending.promise?.fail(ChannelError.ioOnClosedChannel)
    }
    outboundQueue.removeAll()
    for (_, promise) in deferredResponseParts {
      promise?.fail(ChannelError.ioOnClosedChannel)
    }
    deferredResponseParts.removeAll()
    if !pendingInterceptionIds.isEmpty {
      let ids = pendingInterceptionIds
      pendingInterceptionIds = []
      let engine = breakpointEngine
      Task { @MainActor in
        for id in ids {
          engine.cancel(interceptionId: id)
        }
      }
    }
    context.fireChannelInactive()
  }

  private func clearPending(_ id: UUID) {
    pendingInterceptionIds.remove(id)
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
    if checkingResponseRule || isProcessingResponse {
      deferredResponseParts.append((part, promise))
      return
    }
    switch part {
    case let .head(head):
      currentResponseHead = head
      responseBodyBuffer = Data()
      let isFinal = head.status.code >= 200 || head.status == .switchingProtocols
      responseContext = isFinal
        ? (requestContextQueue.isEmpty ? nil : requestContextQueue.removeFirst())
        : requestContextQueue.first
      let request = responseContext
      let fullURL = Self.constructFullURL(host: targetHost, uri: request?.url ?? "")
      let method = request?.method ?? ""
      let engine = breakpointEngine
      let sender = transactionTracker?.sender ?? .unknown
      if head.headers.first(name: "Content-Type")?.lowercased().hasPrefix("text/event-stream") == true {
        pausedStreamReads = true
        transactionTracker?.responseChannel?.setOption(ChannelOptions.autoRead, value: false).whenFailure { _ in }
      }
      let lookup = context.eventLoop.makePromise(of: BreakpointRule?.self)
      checkingResponseRule = true
      Task { @MainActor in
        lookup.succeed(isFinal && head.status != .switchingProtocols
          ? engine.matchingRule(fullURL: fullURL, method: method, phase: .response, sentBy: sender)
          : nil)
      }
      nonisolated(unsafe) let ctx = context
      lookup.futureResult.whenSuccess { [weak self] rule in
        guard let self, !self.channelClosed else {
          promise?.fail(ChannelError.ioOnClosedChannel)
          return
        }
        checkingResponseRule = false
        responseRule = rule
        if rule == nil {
          resumeStreamReads()
        }
        let isEventStream = head.headers.first(name: "Content-Type")?.lowercased()
          .hasPrefix("text/event-stream") == true
        responsePassesThrough = rule == nil || isEventStream
        if rule != nil, isEventStream {
          outboundQueue.append(PendingResponse(
            head: head,
            body: nil,
            promise: promise,
            requestContext: request,
            streaming: true,
            rule: rule,
          ))
          pumpOutbound(context: ctx)
        } else if responsePassesThrough {
          ctx.write(wrapOutboundOut(.head(head)), promise: promise)
        } else {
          promise?.succeed(())
        }
        drainResponseParts(context: ctx)
        ctx.flush()
      }

    case let .body(ioData):
      if responsePassesThrough {
        context.write(data, promise: promise)
      } else {
        if case var .byteBuffer(buffer) = ioData, let bytes = buffer.readBytes(length: buffer.readableBytes) {
          responseBodyBuffer.append(contentsOf: bytes)
        }
        promise?.succeed(())
      }

    case let .end(trailers):
      if responsePassesThrough {
        context.write(data, promise: promise)
      } else if let head = currentResponseHead {
        outboundQueue.append(PendingResponse(
          head: head,
          body: responseBodyBuffer.isEmpty ? nil : responseBodyBuffer,
          trailers: trailers,
          promise: promise,
          requestContext: responseContext,
          rule: responseRule,
        ))
        pumpOutbound(context: context)
      } else {
        context.write(data, promise: promise)
      }
      currentResponseHead = nil
      responseBodyBuffer = Data()
    }
  }

  private func drainResponseParts(context: ChannelHandlerContext) {
    while !checkingResponseRule, !isProcessingResponse, !deferredResponseParts.isEmpty, !channelClosed {
      let (part, promise) = deferredResponseParts.removeFirst()
      write(context: context, data: wrapOutboundOut(part), promise: promise)
    }
  }

  private func pumpOutbound(context: ChannelHandlerContext) {
    guard !isProcessingResponse, !channelClosed, !outboundQueue.isEmpty else { return }
    let response = outboundQueue.removeFirst()
    isProcessingResponse = true
    processResponse(response, context: context)
  }

  private func advanceOutbound(context: ChannelHandlerContext) {
    resumeStreamReads()
    isProcessingResponse = false
    pumpOutbound(context: context)
    drainResponseParts(context: context)
    context.flush()
  }

  private func resumeStreamReads() {
    guard pausedStreamReads else { return }
    pausedStreamReads = false
    transactionTracker?.responseChannel?.setOption(ChannelOptions.autoRead, value: true).whenFailure { _ in }
  }

  private func gateAdvancingPromise(
    context: ChannelHandlerContext,
    forwarding original: EventLoopPromise<Void>?,
  ) -> EventLoopPromise<Void> {
    let gate = context.eventLoop.makePromise(of: Void.self)
    if let original {
      gate.futureResult.cascade(to: original)
    }
    nonisolated(unsafe) let ctx = context
    gate.futureResult.whenComplete { [weak self] _ in
      ctx.eventLoop.execute { [weak self] in
        self?.advanceOutbound(context: ctx)
      }
    }
    return gate
  }

  private func processResponse(_ response: PendingResponse, context: ChannelHandlerContext) {
    let head = response.head
    let body = response.body
    let promise = response.promise
    let requestContext = response.requestContext

    let url = requestContext?.url ?? ""
    let method = requestContext?.method ?? ""
    let transactionId = requestContext?.transactionId ?? (transactionTracker?.currentTransactionId ?? UUID())
    let requestHeaders = requestContext?.headers
    let requestBody = requestContext?.body
    let headers = head.headers.map { ($0.name, $0.value) }

    let engine = breakpointEngine
    let eventLoop = context.eventLoop

    let rulePromise = eventLoop.makeSucceededFuture(response.rule)

    nonisolated(unsafe) let ctx = context
    rulePromise.whenComplete { [weak self] result in
      guard let self else { return }
      guard !channelClosed else {
        promise?.fail(ChannelError.ioOnClosedChannel)
        return
      }
      switch result {
      case let .success(rule):
        if let rule {
          logger.info("Response breakpoint hit for \(method) \(url)")
          let interceptionId = UUID()
          pendingInterceptionIds.insert(interceptionId)
          let future = engine.publishInterception(
            interceptionId: interceptionId,
            transactionId: transactionId,
            phase: .response,
            rule: rule,
            method: method,
            url: url,
            host: targetHost,
            headers: headers,
            body: body,
            statusCode: UInt(head.status.code),
            statusMessage: head.status.reasonPhrase,
            requestHeaders: requestHeaders,
            requestBody: requestBody,
            eventLoop: eventLoop,
          )
          future.whenSuccess { resolution in
            self.clearPending(interceptionId)
            guard !self.channelClosed else {
              promise?.fail(ChannelError.ioOnClosedChannel)
              return
            }
            self.trafficStore.recordAppliedRule(
              transactionID: transactionId,
              rule: AppliedRule(ruleID: rule.id, ruleName: rule.name, kind: .breakpoint, phase: .response),
            )
            self.forwardResolvedResponse(
              context: ctx,
              resolution: resolution,
              transactionId: transactionId,
              requestMethod: method,
              originalHead: head,
              originalBody: body,
              trailers: response.trailers,
              promise: self.gateAdvancingPromise(context: ctx, forwarding: promise),
              streaming: response.streaming,
            )
          }
          future.whenFailure { error in
            self.clearPending(interceptionId)
            self.logger.warning("Response breakpoint cancelled: \(error)")
            guard !self.channelClosed else {
              promise?.fail(ChannelError.ioOnClosedChannel)
              return
            }
            if case BreakpointError.dropped = error {
              self.trafficStore.recordAppliedRule(
                transactionID: transactionId,
                rule: AppliedRule(ruleID: rule.id, ruleName: rule.name, kind: .breakpoint, phase: .response),
              )
              promise?.fail(ChannelError.ioOnClosedChannel)
              self.transactionTracker?.isClosedByLens = true
              ctx.close(promise: nil)
            } else {
              self.forwardResponse(
                context: ctx,
                head: head,
                body: body,
                trailers: response.trailers,
                promise: self.gateAdvancingPromise(context: ctx, forwarding: promise),
                streaming: response.streaming,
              )
            }
          }
        } else {
          forwardResponse(
            context: ctx,
            head: head,
            body: body,
            trailers: response.trailers,
            promise: gateAdvancingPromise(context: ctx, forwarding: promise),
            streaming: response.streaming,
          )
        }

      case .failure:
        forwardResponse(
          context: ctx,
          head: head,
          body: body,
          trailers: response.trailers,
          promise: gateAdvancingPromise(context: ctx, forwarding: promise),
          streaming: response.streaming,
        )
      }
    }
  }

  static func constructFullURL(host: String, uri: String) -> String {
    PatternMatcher.constructFullURL(host: host, uri: uri)
  }

  private func forwardOriginalRequest(
    context: ChannelHandlerContext,
    head: HTTPRequestHead,
    body: Data?,
    transactionId: UUID,
  ) {
    transactionTracker?.enqueueRelayedRequest(transactionId)
    context.fireChannelRead(wrapInboundOut(.head(head)))

    if let body, !body.isEmpty {
      var buffer = context.channel.allocator.buffer(capacity: body.count)
      buffer.writeBytes(body)
      context.fireChannelRead(wrapInboundOut(.body(buffer)))
    }

    context.fireChannelRead(wrapInboundOut(.end(nil)))
  }

  private func forwardResponse(
    context: ChannelHandlerContext,
    head: HTTPResponseHead,
    body: Data?,
    trailers: HTTPHeaders?,
    promise: EventLoopPromise<Void>?,
    streaming: Bool = false,
  ) {
    if streaming {
      context.writeAndFlush(wrapOutboundOut(.head(head)), promise: promise)
      return
    }
    context.write(wrapOutboundOut(.head(head)), promise: nil)

    if let body, !body.isEmpty {
      var buffer = context.channel.allocator.buffer(capacity: body.count)
      buffer.writeBytes(body)
      context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
    }

    context.write(wrapOutboundOut(.end(trailers)), promise: promise)
    context.flush()
  }

  private func forwardResolvedResponse(
    context: ChannelHandlerContext,
    resolution: BreakpointResolution,
    transactionId: UUID,
    requestMethod: String,
    originalHead: HTTPResponseHead,
    originalBody: Data?,
    trailers: HTTPHeaders?,
    promise: EventLoopPromise<Void>?,
    streaming: Bool = false,
  ) {
    let status: HTTPResponseStatus =
      if let code = resolution.statusCode {
        if let message = resolution.statusMessage {
          HTTPResponseStatus(statusCode: Int(code), reasonPhrase: message)
        } else {
          HTTPResponseStatus(statusCode: Int(code))
        }
      } else {
        originalHead.status
      }

    let held = BreakpointMessage(
      start: .response(status: originalHead.status.code, requestMethod: requestMethod),
      headers: originalHead.headers.map { ($0.name, $0.value) },
      body: originalBody,
      isStreaming: streaming,
    )
    let resolved = BreakpointMessage(
      start: .response(status: status.code, requestMethod: requestMethod),
      headers: resolution.headers,
      body: resolution.body,
    )

    if
      status == originalHead.status, resolved.keepsHeaders(of: held),
      streaming || resolved.keepsBody(of: held) {
      forwardResponse(
        context: context,
        head: originalHead,
        body: originalBody,
        trailers: trailers,
        promise: promise,
        streaming: streaming,
      )
      return
    }

    let sent = resolved.sent(inPlaceOf: held)
    trafficStore.recordModifiedResponse(
      transactionID: transactionId,
      modified: ModifiedResponse(
        statusCode: Int(status.code),
        statusMessage: status.reasonPhrase,
        headers: sent.headers,
        body: streaming ? nil : sent.body,
      ),
    )
    forwardResponse(
      context: context,
      head: HTTPResponseHead(version: originalHead.version, status: status, headers: HTTPHeaders(sent.headers)),
      body: sent.body,
      trailers: sent.keepsBody(of: held) ? trailers : nil,
      promise: promise,
      streaming: streaming || status.isInterim,
    )
  }

  private func forwardResolvedRequest(
    context: ChannelHandlerContext,
    resolution: BreakpointResolution,
    originalHead: HTTPRequestHead,
    originalBody: Data?,
    transactionId: UUID,
  ) {
    let held = BreakpointMessage(
      start: .request(method: originalHead.method.rawValue),
      headers: originalHead.headers.map { ($0.name, $0.value) },
      body: originalBody,
    )
    let sent = BreakpointMessage(
      start: .request(method: resolution.method),
      headers: resolution.headers,
      body: resolution.body,
    ).sent(inPlaceOf: held)
    let newHead = HTTPRequestHead(
      version: originalHead.version,
      method: HTTPMethod(rawValue: resolution.method),
      uri: resolution.url,
      headers: HTTPHeaders(sent.headers),
    )

    transactionTracker?.enqueueRelayedRequest(transactionId)
    context.fireChannelRead(wrapInboundOut(.head(newHead)))

    if let body = sent.body, !body.isEmpty {
      var buffer = context.channel.allocator.buffer(capacity: body.count)
      buffer.writeBytes(body)
      context.fireChannelRead(wrapInboundOut(.body(buffer)))
    }

    context.fireChannelRead(wrapInboundOut(.end(nil)))
  }
}
