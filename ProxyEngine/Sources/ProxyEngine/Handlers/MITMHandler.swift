import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOTLS
import NIOWebSocket

// swiftlint:disable:next no_unchecked_sendable
final class MITMHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = ByteBuffer

  private let targetHost: String
  private let targetPort: Int
  private let certificateStore: CertificateStore
  private let trafficStore: TrafficStore
  private let breakpointEngine: BreakpointEngine
  private let mapLocalEngine: MapLocalEngine
  private let rewriteEngine: RewriteEngine
  private let logger: Logger
  private let upstreamTLSContext: NIOSSLContext?
  private let upstreamGuard: UpstreamGuard
  private let maxBodyCaptureSize: Int
  private var pendingData: [ByteBuffer] = []

  init(
    targetHost: String,
    targetPort: Int,
    certificateStore: CertificateStore,
    trafficStore: TrafficStore,
    breakpointEngine: BreakpointEngine,
    mapLocalEngine: MapLocalEngine,
    rewriteEngine: RewriteEngine,
    logger: Logger,
    upstreamTLSContext: NIOSSLContext? = nil,
    upstreamGuard: UpstreamGuard,
    maxBodyCaptureSize: Int = 10_485_760,
  ) {
    self.targetHost = targetHost
    self.targetPort = targetPort
    self.certificateStore = certificateStore
    self.trafficStore = trafficStore
    self.breakpointEngine = breakpointEngine
    self.mapLocalEngine = mapLocalEngine
    self.rewriteEngine = rewriteEngine
    self.logger = logger
    self.upstreamTLSContext = upstreamTLSContext
    self.upstreamGuard = upstreamGuard
    self.maxBodyCaptureSize = maxBodyCaptureSize
  }

  func handlerAdded(context: ChannelHandlerContext) {
    beginMITM(context: context)
  }

  func channelRead(context _: ChannelHandlerContext, data: NIOAny) {
    let buffer = unwrapInboundIn(data)
    pendingData.append(buffer)
  }

  func errorCaught(context: ChannelHandlerContext, error: Error) {
    logger.warning("MITMHandler error during setup for \(targetHost): \(error)")
    context.close(promise: nil)
  }

  private func beginMITM(context: ChannelHandlerContext) {
    let clientChannel = context.channel
    let host = targetHost
    let store = certificateStore
    nonisolated(unsafe) let ctx = context

    let certPromise = clientChannel.eventLoop
      .makePromise(of: (NIOSSLCertificate, NIOSSLPrivateKey, NIOSSLCertificate).self)
    Task {
      do {
        let (cert, key) = try await store.certificateForHost(host)
        let caCert = try await store.caCertificateNIOSSL()
        certPromise.succeed((cert, key, caCert))
      } catch {
        certPromise.fail(error)
      }
    }

    certPromise.futureResult.whenSuccess { [self] certTuple in
      setupClientTLSPipeline(
        clientChannel: clientChannel,
        cert: certTuple.0,
        key: certTuple.1,
        caCert: certTuple.2,
        context: ctx,
      )
    }

    certPromise.futureResult.whenFailure { [self] error in
      logger.error("MITM client TLS setup failed for \(host):\(targetPort): \(error)")
      clientChannel.close(promise: nil)
    }
  }

  private func setupClientTLSPipeline(
    clientChannel: Channel,
    cert: NIOSSLCertificate,
    key: NIOSSLPrivateKey,
    caCert: NIOSSLCertificate,
    context: ChannelHandlerContext,
  ) {
    let host = targetHost
    let port = targetPort
    let trafficStore = trafficStore
    let breakpointEngine = breakpointEngine
    let mapLocalEngine = mapLocalEngine
    let rewriteEngine = rewriteEngine
    let logger = logger
    let pendingDataSnapshot = pendingData
    nonisolated(unsafe) let ctx = context

    guard clientChannel.isActive else {
      logger.debug("Client channel already closed for \(host), aborting MITM setup")
      return
    }

    do {
      var serverTLSConfig = TLSConfiguration.makeServerConfiguration(
        certificateChain: [.certificate(cert), .certificate(caCert)],
        privateKey: .privateKey(key),
      )
      serverTLSConfig.minimumTLSVersion = .tlsv12
      let sslServerContext = try NIOSSLContext(configuration: serverTLSConfig)
      let sslServerHandler = NIOSSLServerHandler(context: sslServerContext)

      nonisolated(unsafe) let serverHandler = sslServerHandler
      clientChannel.pipeline.syncOperations.removeHandler(context: ctx).whenComplete { _ in
        guard clientChannel.isActive else { return }
        do {
          try clientChannel.pipeline.syncOperations.addHandler(serverHandler)
        } catch {
          logger.error("Failed to add SSL server handler: \(error)")
          clientChannel.close(promise: nil)
          return
        }
        do {
          try HTTPProxyPipeline.install(
            clientChannel: clientChannel,
            host: host,
            port: port,
            trafficStore: trafficStore,
            breakpointEngine: breakpointEngine,
            mapLocalEngine: mapLocalEngine,
            rewriteEngine: rewriteEngine,
            logger: logger,
            isHTTPS: true,
            maxBodyCaptureSize: self.maxBodyCaptureSize,
            upstreamTLSContext: self.upstreamTLSContext,
            upstreamGuard: self.upstreamGuard,
          )
          for buffer in pendingDataSnapshot {
            clientChannel.pipeline.fireChannelRead(buffer)
          }
        } catch {
          logger.error("Failed to install HTTP pipeline: \(error)")
          clientChannel.close(promise: nil)
        }
      }
    } catch {
      logger.error("Failed to create SSL server context: \(error)")
      clientChannel.close(promise: nil)
    }
  }
}

enum MITMSetupError: Error {
  case unavailableSSLClientContext
  case clientClosedDuringOriginSetup
  case originClosedBeforeTLSHandshake
  case originTLSHandshakeTimedOut
  case localServiceProtected
}

// swiftlint:disable:next no_unchecked_sendable
final class OriginTLSHandshakeCompletionHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = ByteBuffer

  private enum State {
    case pending
    case succeeded
    case failed
  }

  private let promise: EventLoopPromise<Void>
  private let timeout: TimeAmount
  private var state: State = .pending
  private var timeoutTask: Scheduled<Void>?

  var handshakeFuture: EventLoopFuture<Void> {
    promise.futureResult
  }

  init(eventLoop: EventLoop, timeout: TimeAmount = .seconds(10)) {
    promise = eventLoop.makePromise(of: Void.self)
    self.timeout = timeout
  }

  func handlerAdded(context: ChannelHandlerContext) {
    timeoutTask = context.eventLoop.assumeIsolated().scheduleTask(in: timeout) {
      guard case .pending = self.state else { return }
      self.failHandshake(MITMSetupError.originTLSHandshakeTimedOut, context: context)
    }
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    guard
      case .pending = state,
      let tlsEvent = event as? TLSUserEvent,
      case .handshakeCompleted = tlsEvent
    else {
      context.fireUserInboundEventTriggered(event)
      return
    }

    cancelTimeout()
    state = .succeeded
    promise.succeed(())
    context.fireUserInboundEventTriggered(event)
    context.pipeline.removeHandler(self, promise: nil)
  }

  func errorCaught(context: ChannelHandlerContext, error: Error) {
    guard case .pending = state else {
      if case .succeeded = state {
        context.fireErrorCaught(error)
      }
      return
    }

    failHandshake(error, context: context)
  }

  func channelInactive(context: ChannelHandlerContext) {
    switch state {
    case .pending:
      failHandshake(MITMSetupError.originClosedBeforeTLSHandshake, context: context)
    case .succeeded:
      context.fireChannelInactive()
    case .failed:
      break
    }
  }

  private func failHandshake(_ error: Error, context: ChannelHandlerContext) {
    cancelTimeout()
    state = .failed
    promise.fail(error)
    context.close(promise: nil)
  }

  private func cancelTimeout() {
    timeoutTask?.cancel()
    timeoutTask = nil
  }
}

// swiftlint:disable:next no_unchecked_sendable
final class TransactionTracker: @unchecked Sendable {
  weak var responseChannel: Channel?

  var currentTransactionId: UUID?
  var webSocketUpgradeDetected: Bool = false
  var receivesEventStream = false
  var bypassesRules = false
  var sender: TrafficClientID = .unknown
  var isClosedByLens = false
  var requestedURI: String?
  var isRedirected = false
  var clientHTTPHandlers: [RemovableChannelHandler] = []
  var serverHTTPHandlers: [RemovableChannelHandler] = []

  private var relayedRequestTransactionIds: [UUID] = []

  private var awaitingResponseTransactionIds: [UUID] = []

  func enqueueRelayedRequest(_ transactionId: UUID) {
    relayedRequestTransactionIds.append(transactionId)
  }

  func dequeueRelayedRequest() -> UUID? {
    guard !relayedRequestTransactionIds.isEmpty else { return nil }
    return relayedRequestTransactionIds.removeFirst()
  }

  func enqueueAwaitingResponse(_ transactionId: UUID) {
    awaitingResponseTransactionIds.append(transactionId)
  }

  func peekAwaitingResponse() -> UUID? {
    awaitingResponseTransactionIds.first
  }

  @discardableResult
  func dequeueAwaitingResponse() -> UUID? {
    guard !awaitingResponseTransactionIds.isEmpty else { return nil }
    return awaitingResponseTransactionIds.removeFirst()
  }

  func takeAwaitingResponseTransactionIds() -> [UUID] {
    defer { awaitingResponseTransactionIds.removeAll(keepingCapacity: false) }
    return awaitingResponseTransactionIds
  }
}

// swiftlint:disable:next no_unchecked_sendable
final class ServerRelayHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPClientResponsePart
  typealias OutboundOut = HTTPClientResponsePart

  private let clientChannel: Channel
  private let transactionTracker: TransactionTracker
  private let trafficStore: TrafficStore
  private let upstreamLifecycle: DeferredUpstreamRelayLifecycle?
  private let logger: Logger
  private var didHandleUpstreamTermination = false
  private var currentResponseCompletesRequest = true
  private var currentResponseRequiresClientClose = false
  private var didScheduleClientCloseAfterResponse = false

  init(
    clientChannel: Channel,
    transactionTracker: TransactionTracker,
    trafficStore: TrafficStore,
    upstreamLifecycle: DeferredUpstreamRelayLifecycle? = nil,
    logger: Logger,
  ) {
    self.clientChannel = clientChannel
    self.transactionTracker = transactionTracker
    self.trafficStore = trafficStore
    self.upstreamLifecycle = upstreamLifecycle
    self.logger = logger
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let part = unwrapInboundIn(data)

    switch part {
    case let .head(head):
      currentResponseCompletesRequest = head.status.code >= 200 || head.status == .switchingProtocols
      currentResponseRequiresClientClose = currentResponseCompletesRequest
        && head.status != .switchingProtocols
        && !head.isKeepAlive
      transactionTracker.receivesEventStream = head.status.mayHaveResponseBody
        && head.headers.first(name: "Content-Type")?.lowercased().hasPrefix("text/event-stream") == true
      let serverHead = HTTPResponseHead(
        version: head.version,
        status: head.status,
        headers: head.headers,
      )
      clientChannel.write(HTTPServerResponsePart.head(serverHead), promise: nil)

    case let .body(buffer):
      clientChannel.write(HTTPServerResponsePart.body(.byteBuffer(buffer)), promise: nil)

    case let .end(trailers):
      transactionTracker.receivesEventStream = false
      let shouldCloseClient = currentResponseRequiresClientClose
      let upgradesToWebSocket = transactionTracker.webSocketUpgradeDetected
      transactionTracker.webSocketUpgradeDetected = false
      if upgradesToWebSocket {
        Self.setReading(false, on: context.channel)
        Self.setReading(false, on: clientChannel)
      }
      let writePromise = shouldCloseClient || upgradesToWebSocket
        ? clientChannel.eventLoop.makePromise(of: Void.self)
        : nil
      clientChannel.writeAndFlush(HTTPServerResponsePart.end(trailers), promise: writePromise)
      if currentResponseCompletesRequest {
        upstreamLifecycle?.responseCompleted(on: context.channel)
      }
      currentResponseCompletesRequest = true
      currentResponseRequiresClientClose = false

      if shouldCloseClient, let writePromise {
        didScheduleClientCloseAfterResponse = true
        writePromise.futureResult.whenComplete { [clientChannel] _ in
          clientChannel.close(promise: nil)
        }
      }

      if upgradesToWebSocket, let writePromise {
        let serverChannel = context.channel
        writePromise.futureResult.whenComplete { [self, clientChannel] result in
          switch result {
          case .success:
            upgradeToWebSocket(serverChannel: serverChannel)

          case let .failure(error):
            logger.debug("WebSocket 101 didn't reach the client: \(error)")
            clientChannel.close(promise: nil)
            serverChannel.close(promise: nil)
          }
        }
      }
    }
  }

  private static func setReading(_ isReading: Bool, on channel: Channel) {
    try? channel.syncOptions?.setOption(ChannelOptions.autoRead, value: isReading)
  }

  func channelReadComplete(context: ChannelHandlerContext) {
    clientChannel.flush()
    context.fireChannelReadComplete()
  }

  func channelInactive(context: ChannelHandlerContext) {
    if
      shouldCloseClientAfterUpstreamTermination(context.channel, reason: .serverClosed),
      !didScheduleClientCloseAfterResponse {
      clientChannel.close(promise: nil)
    }
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: Error) {
    logger.debug("ServerRelayHandler error: \(error)")
    if
      shouldCloseClientAfterUpstreamTermination(context.channel, reason: FailureReason(error)),
      !didScheduleClientCloseAfterResponse {
      clientChannel.close(promise: nil)
    }
    context.close(promise: nil)
  }

  private func shouldCloseClientAfterUpstreamTermination(_ channel: Channel, reason: FailureReason) -> Bool {
    guard !didHandleUpstreamTermination else { return false }
    didHandleUpstreamTermination = true
    let reason: FailureReason = clientChannel.isListenerClosed ? .unknown : reason
    return upstreamLifecycle?.channelTerminated(channel, reason: reason) ?? true
  }

  private func upgradeToWebSocket(serverChannel: Channel) {
    let transactionId = transactionTracker.currentTransactionId
    let trafficStore = trafficStore
    let logger = logger
    let clientChannel = clientChannel

    if let transactionId {
      trafficStore.recordWebSocketUpgrade(transactionId: transactionId)
    }

    logger.info("WebSocket upgrade detected, replacing pipelines")

    let serverHTTPHandlers = transactionTracker.serverHTTPHandlers
    let clientHTTPHandlers = transactionTracker.clientHTTPHandlers
    let responseDecoder = serverHTTPHandlers.first { $0 is ByteToMessageHandler<HTTPResponseDecoder> }
    let requestDecoder = clientHTTPHandlers.first { $0 is ByteToMessageHandler<HTTPRequestDecoder> }
    let serverRemoveFutures = serverHTTPHandlers.filter { $0 !== responseDecoder }.map {
      serverChannel.pipeline.syncOperations.removeHandler($0)
    }
    let clientRemoveFutures = clientHTTPHandlers.filter { $0 !== requestDecoder }.map {
      clientChannel.pipeline.syncOperations.removeHandler($0)
    }

    let serverRemoveFuture = EventLoopFuture.andAllSucceed(
      serverRemoveFutures,
      on: serverChannel.eventLoop,
    )
    let clientRemoveFuture = EventLoopFuture.andAllSucceed(
      clientRemoveFutures,
      on: clientChannel.eventLoop,
    )
    let decoders = NIOLoopBound((responseDecoder, requestDecoder), eventLoop: serverChannel.eventLoop)

    serverRemoveFuture.and(clientRemoveFuture).whenComplete { result in
      switch result {
      case .success:
        Self.installWebSocketPipelines(
          clientChannel: clientChannel,
          serverChannel: serverChannel,
          responseDecoder: decoders.value.0,
          requestDecoder: decoders.value.1,
          transactionId: transactionId,
          trafficStore: trafficStore,
          logger: logger,
        )

      case let .failure(error):
        logger.error("Failed to remove HTTP handlers for WebSocket upgrade: \(error)")
        clientChannel.close(promise: nil)
        serverChannel.close(promise: nil)
      }
    }
  }

  private static func installWebSocketPipelines(
    clientChannel: Channel,
    serverChannel: Channel,
    responseDecoder: (any RemovableChannelHandler)?,
    requestDecoder: (any RemovableChannelHandler)?,
    transactionId: UUID?,
    trafficStore: TrafficStore,
    logger: Logger,
  ) {
    let clientHandlers: [any ChannelHandler] = [
      WebSocketFrameEncoder(),
      ByteToMessageHandler(WebSocketFrameDecoder()),
      WebSocketCaptureHandler(
        direction: .sent,
        transactionId: transactionId,
        trafficStore: trafficStore,
        logger: logger,
      ),
      WebSocketRelayHandler(
        partnerChannel: serverChannel,
        directionToPartner: .toServer,
        logger: logger,
      ),
    ]

    let serverHandlers: [any ChannelHandler] = [
      WebSocketFrameEncoder(),
      ByteToMessageHandler(WebSocketFrameDecoder()),
      WebSocketCaptureHandler(
        direction: .received,
        transactionId: transactionId,
        trafficStore: trafficStore,
        logger: logger,
      ),
      WebSocketRelayHandler(
        partnerChannel: clientChannel,
        directionToPartner: .toClient,
        logger: logger,
      ),
    ]

    do {
      try clientChannel.pipeline.syncOperations.addHandlers(clientHandlers)
      try serverChannel.pipeline.syncOperations.addHandlers(serverHandlers)
    } catch {
      logger.error("Failed to install WebSocket pipeline: \(error)")
      clientChannel.close(promise: nil)
      serverChannel.close(promise: nil)
      return
    }

    let decoderRemovals = [
      responseDecoder.map { serverChannel.pipeline.syncOperations.removeHandler($0) },
      requestDecoder.map { clientChannel.pipeline.syncOperations.removeHandler($0) },
    ].compactMap(\.self)
    EventLoopFuture.andAllSucceed(decoderRemovals, on: serverChannel.eventLoop).whenComplete { result in
      switch result {
      case .success:
        setReading(true, on: serverChannel)
        setReading(true, on: clientChannel)
        logger.debug("WebSocket pipeline installed successfully")

      case let .failure(error):
        logger.error("Failed to remove the HTTP decoders for WebSocket upgrade: \(error)")
        clientChannel.close(promise: nil)
        serverChannel.close(promise: nil)
      }
    }
  }
}
