import Foundation
import Logging
@preconcurrency import NIOCore
@preconcurrency import NIOHTTP1
@preconcurrency import NIOPosix
import NIOSSL

// swiftlint:disable:next no_unchecked_sendable
final class ConnectHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart

  private let targetHost: String
  private let targetPort: Int
  private let transactionId: UUID
  private let shouldMITM: Bool
  private let certificateStore: CertificateStore?
  private let trafficStore: TrafficStore
  private let breakpointEngine: BreakpointEngine
  private let mapLocalEngine: MapLocalEngine
  private let rewriteEngine: RewriteEngine
  private let logger: Logger
  private let upstreamTLSContext: NIOSSLContext?
  private let upstreamGuard: UpstreamGuard
  private let maxBodyCaptureSize: Int

  init(
    targetHost: String,
    targetPort: Int,
    transactionId: UUID,
    shouldMITM: Bool,
    certificateStore: CertificateStore?,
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
    self.transactionId = transactionId
    self.shouldMITM = shouldMITM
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
    if !shouldMITM {
      context.channel.setOption(.autoRead, value: false).whenFailure { [logger] error in
        logger.warning("Failed to pause tunnel reads: \(error)")
      }
    }

    var head = HTTPResponseHead(version: .http1_1, status: .ok)
    head.headers.add(name: "Content-Length", value: "0")
    context.write(wrapOutboundOut(.head(head)), promise: nil)

    if !shouldMITM {
      trafficStore.recordResponse(
        transactionId: transactionId,
        statusCode: 200,
        statusMessage: "Connection Established",
        headers: [("Content-Length", "0")],
        body: nil,
      )
    }

    nonisolated(unsafe) let ctx = context
    context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { [self] _ in
      removeHTTPHandlersAndSetupTunnel(context: ctx)
    }
  }

  private func removeHTTPHandlersAndSetupTunnel(context: ChannelHandlerContext) {
    let channel = context.channel
    nonisolated(unsafe) let ctx = context

    removeHTTPHandlers(from: channel).whenComplete { [self] _ in
      if shouldMITM, let certStore = certificateStore {
        let mitmHandler = MITMHandler(
          targetHost: targetHost,
          targetPort: targetPort,
          certificateStore: certStore,
          trafficStore: trafficStore,
          breakpointEngine: breakpointEngine,
          mapLocalEngine: mapLocalEngine,
          rewriteEngine: rewriteEngine,
          logger: logger,
          upstreamTLSContext: upstreamTLSContext,
          upstreamGuard: upstreamGuard,
          maxBodyCaptureSize: maxBodyCaptureSize,
        )
        channel.pipeline.syncOperations.removeHandler(context: ctx).whenComplete { _ in
          channel.pipeline.addHandler(mitmHandler).whenFailure { [weak self] error in
            guard let self else { return }
            logger.error("Failed to add MITMHandler: \(error)")
            trafficStore.recordFailure(transactionId: transactionId)
            channel.close(promise: nil)
          }
        }
      } else {
        setupOpaqueTunnel(context: ctx)
      }
    }
  }

  private func removeHTTPHandlers(from channel: Channel) -> EventLoopFuture<Void> {
    channel.eventLoop.submit {
      let sync = channel.pipeline.syncOperations
      var futures = [EventLoopFuture<Void>]()
      if let ctx = try? sync.context(handlerType: ByteToMessageHandler<HTTPRequestDecoder>.self) {
        futures.append(sync.removeHandler(context: ctx))
      }
      if let ctx = try? sync.context(handlerType: HTTPResponseEncoder.self) {
        futures.append(sync.removeHandler(context: ctx))
      }
      return futures
    }.flatMap { futures in
      EventLoopFuture.andAllSucceed(futures, on: channel.eventLoop)
    }
  }

  private func setupOpaqueTunnel(context: ChannelHandlerContext) {
    let channel = context.channel
    nonisolated(unsafe) let ctx = context

    let bootstrap = ClientBootstrap(group: channel.eventLoop)
      .channelOption(.socketOption(.so_reuseaddr), value: 1)
      .connectTimeout(.seconds(10))

    let address = upstreamGuard.address(of: targetHost, isRedirected: false)
    bootstrap.connect(host: address, port: targetPort).whenComplete { [self] result in
      switch result {
      case let .success(serverChannel):
        guard upstreamGuard.permits(serverChannel, isRedirected: false) else {
          logger.warning("Refused a device's tunnel to this Mac's own services")
          trafficStore.recordFailure(transactionId: transactionId, reason: .localServiceProtected)
          serverChannel.close(promise: nil)
          channel.close(promise: nil)
          return
        }
        channel.pipeline.syncOperations.removeHandler(context: ctx).whenComplete { _ in
          GlueHandler.wire(channel, serverChannel, logger: self.logger).flatMap {
            channel.setOption(.autoRead, value: true)
          }.whenFailure { error in
            self.logger.error("Failed to wire GlueHandlers: \(error)")
            channel.close(promise: nil)
            serverChannel.close(promise: nil)
          }
        }

      case let .failure(error):
        logger.error("Failed to connect to \(targetHost):\(targetPort): \(error)")
        trafficStore.recordFailure(transactionId: transactionId, reason: FailureReason(error))
        channel.close(promise: nil)
      }
    }
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    context.fireChannelRead(data)
  }
}
