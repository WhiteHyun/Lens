import Foundation
import Logging
@preconcurrency import NIOCore
@preconcurrency import NIOHTTP1
@preconcurrency import NIOSSL

// swiftlint:disable:next no_unchecked_sendable
final class DeferredUpstreamConnectionAttempt: @unchecked Sendable {
  private var channel: Channel?
  private var isCancelled = false

  func register(_ channel: Channel) -> Bool {
    guard !isCancelled else {
      channel.close(promise: nil)
      return false
    }
    self.channel = channel
    return true
  }

  func cancel() {
    isCancelled = true
    channel?.close(promise: nil)
    channel = nil
  }

  func finish() {
    channel = nil
  }
}

// swiftlint:disable:next no_unchecked_sendable
final class DeferredUpstreamRelayHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart
  typealias UpstreamConnector = (Channel, DeferredUpstreamConnectionAttempt) -> EventLoopFuture<Channel>

  private struct PendingWrite {
    let part: HTTPClientRequestPart
    let flush: Bool
    let transactionId: UUID?
  }

  private enum State {
    case idle
    case connecting(DeferredUpstreamConnectionAttempt)
    case connected(Channel)
    case closed
  }

  private let connectUpstream: (Channel, DeferredUpstreamConnectionAttempt, HTTPRequestHead?) -> EventLoopFuture<Channel>
  private var routesByAuthority = false
  private var defaultAuthority: String?
  private var connectedAuthority: String?
  private var connectionHead: HTTPRequestHead?
  private let transactionTracker: TransactionTracker?
  private let trafficStore: TrafficStore?
  private let logger: Logger

  private var state: State = .idle
  private var pendingWrites: [PendingWrite] = []
  private var inFlightRequestCount = 0
  private var currentTransactionId: UUID?

  init(
    connectUpstream: @escaping UpstreamConnector,
    transactionTracker: TransactionTracker? = nil,
    trafficStore: TrafficStore? = nil,
    logger: Logger,
  ) {
    self.connectUpstream = { channel, attempt, _ in connectUpstream(channel, attempt) }
    self.transactionTracker = transactionTracker
    self.trafficStore = trafficStore
    self.logger = logger
  }

  init(
    connectUpstreamForRequest: @escaping (Channel, DeferredUpstreamConnectionAttempt, HTTPRequestHead?)
      -> EventLoopFuture<Channel>,
    transactionTracker: TransactionTracker,
    trafficStore: TrafficStore,
    routesByAuthority: Bool,
    defaultAuthority: String? = nil,
    logger: Logger,
  ) {
    connectUpstream = connectUpstreamForRequest
    self.transactionTracker = transactionTracker
    self.trafficStore = trafficStore
    self.routesByAuthority = routesByAuthority
    self.defaultAuthority = defaultAuthority
    self.logger = logger
  }

  convenience init(
    connectUpstream: @escaping (Channel) -> EventLoopFuture<Channel>,
    transactionTracker: TransactionTracker? = nil,
    trafficStore: TrafficStore? = nil,
    logger: Logger,
  ) {
    self.init(
      connectUpstream: { channel, _ in connectUpstream(channel) },
      transactionTracker: transactionTracker,
      trafficStore: trafficStore,
      logger: logger,
    )
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    if case .closed = state {
      return
    }

    let part = unwrapInboundIn(data)
    let transactionId: UUID?
    switch part {
    case let .head(head):
      connectionHead = head
      if routesByAuthority, let authority = Self.authority(of: head.uri) ?? defaultAuthority.flatMap(Self.authority(of:)) {
        let isRedirected = isRedirected(to: authority)
        transactionTracker?.isRedirected = isRedirected
        let destination = isRedirected ? "\(authority) redirected" : authority
        if let connectedAuthority, connectedAuthority != destination {
          guard inFlightRequestCount == 0 else {
            errorCaught(context: context, error: ChannelError.inappropriateOperationForState)
            return
          }
          let previous: Channel? =
            if case let .connected(channel) = state {
              channel
            } else {
              nil
            }
          state = .idle
          previous?.close(promise: nil)
        }
        connectedAuthority = destination
      }
      currentTransactionId = transactionTracker?.dequeueRelayedRequest()
      transactionId = currentTransactionId

    case .body:
      transactionId = currentTransactionId

    case .end:
      transactionId = currentTransactionId
      currentTransactionId = nil
    }
    pendingWrites.append(PendingWrite(
      part: Self.upstreamPart(from: part),
      flush: part.isEnd,
      transactionId: transactionId,
    ))
    connectIfNeeded(context: context)
    drainIfConnected(context: context)
  }

  func channelInactive(context: ChannelHandlerContext) {
    end(for: closingReason(of: context.channel))
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: Error) {
    if case NIOSSLError.handshakeFailed = error {
      trafficStore?.clientHandshakeFailed()
    }
    logger.debug("DeferredUpstreamRelayHandler error: \(error)")
    let isClosed = FailureReason(error) == .serverClosed
    end(for: isClosed ? closingReason(of: context.channel) : .unknown)
    context.close(promise: nil)
  }

  private func end(for reason: FailureReason) {
    let upstreamChannel: Channel?
    switch state {
    case let .connecting(attempt):
      attempt.cancel()
      upstreamChannel = nil

    case let .connected(channel):
      upstreamChannel = channel

    case .idle, .closed:
      upstreamChannel = nil
    }

    state = .closed
    recordPendingFailures(reason)
    recordAwaitingFailures(reason)
    inFlightRequestCount = 0
    currentTransactionId = nil
    pendingWrites.removeAll(keepingCapacity: false)
    upstreamChannel?.close(promise: nil)
  }

  private func closingReason(of clientChannel: Channel) -> FailureReason {
    transactionTracker?.isClosedByLens == true || clientChannel.isListenerClosed ? .unknown : .clientClosed
  }

  private func connectIfNeeded(context: ChannelHandlerContext) {
    guard case .idle = state else { return }
    let attempt = DeferredUpstreamConnectionAttempt()
    state = .connecting(attempt)

    let future = connectUpstream(context.channel, attempt, connectionHead)
    nonisolated(unsafe) let ctx = context

    future.whenSuccess { [weak self] upstreamChannel in
      attempt.finish()
      guard let self else {
        upstreamChannel.close(promise: nil)
        return
      }
      guard
        case let .connecting(currentAttempt) = state,
        currentAttempt === attempt,
        ctx.channel.isActive
      else {
        upstreamChannel.close(promise: nil)
        return
      }

      state = .connected(upstreamChannel)
      drainIfConnected(context: ctx)
    }

    future.whenFailure { [weak self] error in
      attempt.finish()
      guard
        let self,
        case let .connecting(currentAttempt) = state,
        currentAttempt === attempt
      else { return }
      logger.warning("Deferred upstream connection failed: \(error)")
      state = .closed
      recordPendingFailures(ctx.channel.isListenerClosed ? .unknown : FailureReason(error))
      currentTransactionId = nil
      pendingWrites.removeAll(keepingCapacity: false)
      ctx.close(promise: nil)
    }
  }

  private func recordPendingFailures(_ reason: FailureReason) {
    recordFailures(of: pendingWrites, reason: reason)
  }

  private func recordFailures(
    of writes: some Sequence<PendingWrite>,
    except excluded: UUID? = nil,
    reason: FailureReason = .unknown,
  ) {
    var recorded: Set<UUID> = excluded.map { [$0] } ?? []
    for transactionId in writes.compactMap(\.transactionId) where recorded.insert(transactionId).inserted {
      trafficStore?.recordFailure(transactionId: transactionId, reason: reason)
    }
  }

  private func recordAwaitingFailures(_ reason: FailureReason) {
    for transactionId in Set(transactionTracker?.takeAwaitingResponseTransactionIds() ?? []) {
      trafficStore?.recordFailure(transactionId: transactionId, reason: reason)
    }
  }

  private func drainIfConnected(context: ChannelHandlerContext) {
    guard case let .connected(upstreamChannel) = state, !pendingWrites.isEmpty else { return }
    let writes = pendingWrites
    pendingWrites.removeAll(keepingCapacity: true)

    for (index, write) in writes.enumerated() {
      if case let .head(head) = write.part {
        writeHead(head, of: write.transactionId, to: upstreamChannel, context: context)
        guard case .connected = state else {
          recordFailures(of: writes[(index + 1)...], except: write.transactionId)
          return
        }
      } else if write.flush {
        if let transactionId = write.transactionId {
          transactionTracker?.enqueueAwaitingResponse(transactionId)
        }
        upstreamChannel.writeAndFlush(write.part, promise: nil)
        inFlightRequestCount += 1
      } else {
        upstreamChannel.write(write.part, promise: nil)
      }
    }
  }

  // NIO: no validator checks the request line for a line break.
  private func writeHead(
    _ head: HTTPRequestHead,
    of transactionId: UUID?,
    to upstreamChannel: Channel,
    context: ChannelHandlerContext,
  ) {
    let written = context.eventLoop.makePromise(of: Void.self)
    nonisolated(unsafe) let ctx = context
    written.futureResult.whenFailure { [weak self] error in
      guard let refusal = OutboundHeadRefusal(writeError: error) else { return }
      self?.refuse(head, of: transactionId, for: refusal, context: ctx)
    }
    if head.hasValidRequestLine {
      upstreamChannel.write(HTTPClientRequestPart.head(head), promise: written)
    } else {
      written.fail(OutboundHeadRefusal.requestLine)
    }
  }

  private func refuse(
    _ head: HTTPRequestHead,
    of transactionId: UUID?,
    for refusal: OutboundHeadRefusal,
    context: ChannelHandlerContext,
  ) {
    guard case let .connected(upstreamChannel) = state else { return }
    logger.warning("Refused to forward a request: \(refusal)")
    state = .closed
    currentTransactionId = nil
    pendingWrites.removeAll(keepingCapacity: false)
    upstreamChannel.close(promise: nil)

    let message = refusal.requestRefusalMessage
    let headers: HTTPHeaders = [
      "Content-Type": "text/plain; charset=utf-8",
      "Content-Length": "\(message.utf8.count)",
      "Connection": "close",
    ]
    if let transactionId {
      trafficStore?.recordResponse(
        transactionId: transactionId,
        statusCode: Int(HTTPResponseStatus.badGateway.code),
        statusMessage: HTTPResponseStatus.badGateway.reasonPhrase,
        headers: headers.map { ($0.name, $0.value) },
        body: Data(message.utf8),
      )
      trafficStore?.recordFailure(transactionId: transactionId)
    }
    context.pipeline.fireUserInboundEventTriggered(ChannelShouldQuiesceEvent())
    transactionTracker?.bypassesRules = true
    context.write(
      wrapOutboundOut(.head(HTTPResponseHead(version: head.version, status: .badGateway, headers: headers))),
      promise: nil,
    )
    context.write(wrapOutboundOut(.body(.byteBuffer(context.channel.allocator.buffer(string: message)))), promise: nil)
    nonisolated(unsafe) let ctx = context
    context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
      ctx.close(promise: nil)
    }
  }

  func upstreamResponseCompleted(on channel: Channel) {
    guard case let .connected(connectedChannel) = state, connectedChannel === channel else { return }
    if inFlightRequestCount > 0 {
      inFlightRequestCount -= 1
    }
  }

  func upstreamChannelTerminated(_ channel: Channel, reason: FailureReason = .serverClosed) -> Bool {
    guard case let .connected(connectedChannel) = state, connectedChannel === channel else { return false }

    let outstandingResponses = inFlightRequestCount
    let interruptedTransaction = outstandingResponses > 0
    inFlightRequestCount = 0

    if interruptedTransaction {
      logger.warning("Upstream closed with \(outstandingResponses) response(s) outstanding")
      recordAwaitingFailures(reason)
      state = .closed
      pendingWrites.removeAll(keepingCapacity: false)
    } else {
      logger.debug("Idle upstream closed; next released request will reconnect")
      state = .idle
    }
    return interruptedTransaction
  }

  static func authority(of uri: String) -> String? {
    guard let url = URL(string: uri), let host = url.host, !host.isEmpty else { return nil }
    let scheme = url.scheme?.lowercased() ?? "http"
    return "\(scheme)://\(host.lowercased()):\(url.port ?? (scheme == "https" ? 443 : 80))"
  }

  private func isRedirected(to authority: String) -> Bool {
    guard let requested = transactionTracker?.requestedURI else { return false }
    let host = { (uri: String?) in uri.flatMap { URL(string: $0)?.host?.lowercased() } }
    return host(authority) != host(Self.authority(of: requested) ?? defaultAuthority)
  }

  private static func upstreamPart(from part: HTTPServerRequestPart) -> HTTPClientRequestPart {
    switch part {
    case let .head(head):
      var upstreamHead = head
      if let url = URL(string: head.uri), url.host != nil {
        upstreamHead.uri = url.path(percentEncoded: true) + (url.query(percentEncoded: true).map { "?\($0)" } ?? "")
        if upstreamHead.uri.isEmpty {
          upstreamHead.uri = "/"
        }
      }
      return .head(upstreamHead)

    case let .body(buffer):
      return .body(.byteBuffer(buffer))

    case let .end(trailers):
      return .end(trailers)
    }
  }
}

// swiftlint:disable:next no_unchecked_sendable
final class DeferredUpstreamRelayLifecycle: @unchecked Sendable {
  weak var relay: DeferredUpstreamRelayHandler?

  func responseCompleted(on channel: Channel) {
    relay?.upstreamResponseCompleted(on: channel)
  }

  func channelTerminated(_ channel: Channel, reason: FailureReason) -> Bool {
    relay?.upstreamChannelTerminated(channel, reason: reason) ?? false
  }
}

extension Channel {
  var isListenerClosed: Bool {
    parent?.isActive == false
  }
}

extension HTTPServerRequestPart {
  fileprivate var isEnd: Bool {
    if case .end = self {
      return true
    }
    return false
  }
}
