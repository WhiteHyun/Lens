import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL

enum HTTPProxyPipeline {
  private static let sharedSSLClientContext: NIOSSLContext? = {
    var config = TLSConfiguration.makeClientConfiguration()
    config.minimumTLSVersion = .tlsv12
    return try? NIOSSLContext(configuration: config)
  }()

  static func install(
    clientChannel: Channel,
    host: String,
    port: Int,
    trafficStore: TrafficStore,
    breakpointEngine: BreakpointEngine,
    mapLocalEngine: MapLocalEngine,
    rewriteEngine: RewriteEngine,
    logger: Logger,
    isHTTPS: Bool,
    maxBodyCaptureSize: Int = 10_485_760,
    shouldCaptureHost: @escaping @Sendable (String) -> Bool = { _ in true },
    existingCodecs: [any ChannelHandler] = [],
    upstreamTLSContext: NIOSSLContext? = nil,
    upstreamGuard: UpstreamGuard,
  ) throws {
    let transactionTracker = TransactionTracker()

    let hostWithPort = port == (isHTTPS ? 443 : 80) ? host : "\(host):\(port)"
    let bracketedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    let origin = "\(isHTTPS ? "https" : "http")://\(port == (isHTTPS ? 443 : 80) ? bracketedHost : "\(bracketedHost):\(port)")"

    let requestDecoder = ByteToMessageHandler(HTTPRequestDecoder(leftOverBytesStrategy: .forwardBytes))
    let responseEncoder = HTTPResponseEncoder()
    let requestCapture = RequestCaptureHandler(
      trafficStore: trafficStore,
      targetHost: hostWithPort,
      isHTTPS: isHTTPS,
      transactionTracker: transactionTracker,
      maxBodyCaptureSize: maxBodyCaptureSize,
      shouldCaptureHost: shouldCaptureHost,
      logger: logger,
    )
    let mapLocalHandler = MapLocalHandler(
      mapLocalEngine: mapLocalEngine,
      trafficStore: trafficStore,
      targetHost: hostWithPort,
      transactionTracker: transactionTracker,
      logger: logger,
    )
    let rewriteHandler = RewriteHandler(
      rewriteEngine: rewriteEngine,
      trafficStore: trafficStore,
      targetHost: hostWithPort,
      origin: origin,
      transactionTracker: transactionTracker,
      maxBodyCaptureSize: maxBodyCaptureSize,
      logger: logger,
    )
    let bpHandler = BreakpointHandler(
      breakpointEngine: breakpointEngine,
      trafficStore: trafficStore,
      targetHost: hostWithPort,
      transactionTracker: transactionTracker,
      logger: logger,
    )
    let upstreamLifecycle = DeferredUpstreamRelayLifecycle()
    let deferredRelay = DeferredUpstreamRelayHandler(
      connectUpstreamForRequest: { clientChannel, connectionAttempt, requestHead in
        let destination = requestHead.flatMap { URL(string: $0.uri) }.flatMap { $0.host == nil ? nil : $0 }
        let upstreamHost = (destination?.host ?? host).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let usesTLS = destination.map { $0.scheme?.lowercased() == "https" } ?? isHTTPS
        let upstreamPort = destination.map { $0.port ?? (usesTLS ? 443 : 80) } ?? port
        return Self.connectUpstream(
          clientChannel: clientChannel,
          connectionAttempt: connectionAttempt,
          host: upstreamHost,
          port: upstreamPort,
          isHTTPS: usesTLS,
          maxBodyCaptureSize: maxBodyCaptureSize,
          upstreamTLSContext: upstreamTLSContext,
          upstreamGuard: upstreamGuard,
          trafficStore: trafficStore,
          transactionTracker: transactionTracker,
          upstreamLifecycle: upstreamLifecycle,
          logger: logger,
        )
      },
      transactionTracker: transactionTracker,
      trafficStore: trafficStore,
      routesByAuthority: true,
      defaultAuthority: origin,
      logger: logger,
    )
    upstreamLifecycle.relay = deferredRelay

    let codecs: [any ChannelHandler] = existingCodecs.isEmpty ? [responseEncoder, requestDecoder] : existingCodecs
    // NIO: the encoder writes a response head as it is, so the validators refuse a rule's line break.
    let ruleHandlers: [any ChannelHandler] = [
      BodilessResponseHandler(transactionTracker: transactionTracker),
      OwnRequestWatchHandler(),
      HTTPServerPipelineHandler(),
      NIOHTTPResponseHeadersValidator(),
      HTTPStatusLineValidator(),
      requestCapture,
      mapLocalHandler,
      rewriteHandler,
      bpHandler,
      deferredRelay,
    ]

    transactionTracker.clientHTTPHandlers = (codecs + ruleHandlers).compactMap { $0 as? RemovableChannelHandler }

    if existingCodecs.isEmpty {
      try clientChannel.pipeline.syncOperations.addHandlers(codecs)
    }
    try clientChannel.pipeline.syncOperations.addHandlers(ruleHandlers)
  }

  private static func connectUpstream(
    clientChannel: Channel,
    connectionAttempt: DeferredUpstreamConnectionAttempt,
    host: String,
    port: Int,
    isHTTPS: Bool,
    maxBodyCaptureSize: Int,
    upstreamTLSContext: NIOSSLContext?,
    upstreamGuard: UpstreamGuard,
    trafficStore: TrafficStore,
    transactionTracker: TransactionTracker,
    upstreamLifecycle: DeferredUpstreamRelayLifecycle,
    logger: Logger,
  ) -> EventLoopFuture<Channel> {
    let sslContext = upstreamTLSContext ?? sharedSSLClientContext
    if isHTTPS, sslContext == nil {
      return clientChannel.eventLoop.makeFailedFuture(MITMSetupError.unavailableSSLClientContext)
    }

    let bootstrap = ClientBootstrap(group: clientChannel.eventLoop)
      .channelOption(.socketOption(.so_reuseaddr), value: 1)
      .connectTimeout(.seconds(10))

    let address = upstreamGuard.address(of: host, isRedirected: transactionTracker.isRedirected)
    return bootstrap.connect(host: address, port: port).flatMap { serverChannel in
      guard connectionAttempt.register(serverChannel) else {
        return serverChannel.eventLoop.makeFailedFuture(MITMSetupError.clientClosedDuringOriginSetup)
      }
      guard upstreamGuard.permits(serverChannel, isRedirected: transactionTracker.isRedirected) else {
        serverChannel.close(promise: nil)
        return serverChannel.eventLoop.makeFailedFuture(MITMSetupError.localServiceProtected)
      }

      do {
        let serverHandlers: [any ChannelHandler] = [
          HTTPRequestEncoder(),
          ByteToMessageHandler(HTTPResponseDecoder(leftOverBytesStrategy: .forwardBytes)),
          ResponseCaptureHandler(
            trafficStore: trafficStore,
            transactionIdProvider: { transactionTracker.currentTransactionId },
            transactionTracker: transactionTracker,
            maxBodyCaptureSize: maxBodyCaptureSize,
            logger: logger,
          ),
          NIOHTTPRequestHeadersValidator(),
          ServerRelayHandler(
            clientChannel: clientChannel,
            transactionTracker: transactionTracker,
            trafficStore: trafficStore,
            upstreamLifecycle: upstreamLifecycle,
            logger: logger,
          ),
        ]

        var handshake: OriginTLSHandshakeCompletionHandler?
        if isHTTPS, let sslContext {
          let tls = try NIOSSLClientHandler(context: sslContext, serverHostname: host)
          let completion = OriginTLSHandshakeCompletionHandler(eventLoop: serverChannel.eventLoop)
          try serverChannel.pipeline.syncOperations.addHandlers([tls, completion])
          handshake = completion
        }
        try serverChannel.pipeline.syncOperations.addHandlers(serverHandlers)
        transactionTracker.responseChannel = serverChannel
        transactionTracker.serverHTTPHandlers = serverHandlers.compactMap { $0 as? RemovableChannelHandler }
        return (handshake?.handshakeFuture ?? serverChannel.eventLoop.makeSucceededVoidFuture()).map {
          logger.debug("Deferred upstream pipeline installed for \(host):\(port)")
          return serverChannel
        }
      } catch {
        serverChannel.close(promise: nil)
        return serverChannel.eventLoop.makeFailedFuture(error)
      }
    }
  }
}
