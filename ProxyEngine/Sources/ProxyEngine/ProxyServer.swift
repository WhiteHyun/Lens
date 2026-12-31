import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL

public enum ProxyServerError: Error, LocalizedError, Sendable {
  case noAvailablePort(startPort: Int, endPort: Int)
  case boundEndpointUnavailable

  public var errorDescription: String? {
    switch self {
    case let .noAvailablePort(startPort, endPort):
      "No available port found in range \(startPort)–\(endPort)"
    case .boundEndpointUnavailable:
      "The proxy started without a readable listening address"
    }
  }
}

// swiftlint:disable:next no_unchecked_sendable
public final class ProxyServer: @unchecked Sendable {
  public let trafficStore: TrafficStore
  public let breakpointEngine: BreakpointEngine
  public let mapLocalEngine: MapLocalEngine
  public let rewriteEngine: RewriteEngine
  public private(set) var configuration: ProxyConfiguration
  public let inspectedHosts: InspectedHosts

  public private(set) var clientAccess: ClientAccess = .init()

  public private(set) var boundEndpoint: ProxyEndpoint?

  public private(set) var certificateStore: CertificateStore?

  public private(set) var certificateAuthority: CertificateAuthority?

  public private(set) var certificateExporter: CertificateExporter?

  private let group: EventLoopGroup
  private var channel: Channel?
  private let logger: Logger
  private let providedCertificateAuthority: CertificateAuthority?
  private let upstreamTLSContext: NIOSSLContext?

  public init(
    configuration: ProxyConfiguration = ProxyConfiguration(),
    trafficStore: TrafficStore,
    breakpointEngine: BreakpointEngine,
    mapLocalEngine: MapLocalEngine,
    rewriteEngine: RewriteEngine,
    certificateAuthority: CertificateAuthority? = nil,
    upstreamTLSContext: NIOSSLContext? = nil,
  ) {
    providedCertificateAuthority = certificateAuthority
    self.upstreamTLSContext = upstreamTLSContext
    self.configuration = configuration
    inspectedHosts = InspectedHosts(configuration.inspectedHosts)
    self.trafficStore = trafficStore
    self.breakpointEngine = breakpointEngine
    self.mapLocalEngine = mapLocalEngine
    self.rewriteEngine = rewriteEngine
    group = MultiThreadedEventLoopGroup(numberOfThreads: System.coreCount)

    var logger = Logger(label: "com.lens.proxy-server")
    logger.logLevel = .info
    self.logger = logger
  }

  public func useClientAccess(_ clientAccess: ClientAccess) {
    self.clientAccess = clientAccess
  }

  public func start() async throws {
    if configuration.mitmEnabled {
      let ca = try providedCertificateAuthority ?? CertificateAuthority()
      let store = CertificateStore(certificateAuthority: ca)
      let exporter = CertificateExporter(certificateAuthority: ca)

      certificateAuthority = ca
      certificateStore = store
      certificateExporter = exporter
    }

    let certStore = certificateStore
    let ca = certificateAuthority
    let traffic = trafficStore
    let bpEngine = breakpointEngine
    let mlEngine = mapLocalEngine
    let rwEngine = rewriteEngine
    let log = logger
    let originTLS = upstreamTLSContext
    let inspected = inspectedHosts
    let access = clientAccess

    let maxRetries = max(configuration.maxPortRetries, 1)

    for offset in 0 ..< maxRetries {
      let portToTry = configuration.port + offset

      let configForPort = ProxyConfiguration(
        port: portToTry,
        bindAddress: configuration.bindAddress,
        mitmEnabled: configuration.mitmEnabled,
        maxBodyCaptureSize: configuration.maxBodyCaptureSize,
        inspectedHosts: configuration.inspectedHosts,
        maxPortRetries: configuration.maxPortRetries,
      )

      let bootstrap = ServerBootstrap(group: group)
        .serverChannelOption(.backlog, value: 256)
        .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
        .childChannelOption(.socketOption(.so_reuseaddr), value: 1)
        .childChannelOption(.maxMessagesPerRead, value: 16)
        .childChannelInitializer { channel in
          traffic.acceptedConnection()
          let handlerConfiguration = Self.handlerConfiguration(
            configForPort,
            acceptedConnectionPort: channel.localAddress?.port,
          )
          let requestDecoder = ByteToMessageHandler(
            HTTPRequestDecoder(leftOverBytesStrategy: .dropBytes)
          )
          let responseEncoder = HTTPResponseEncoder()
          let proxyHandler = HTTPProxyHandler(
            configuration: handlerConfiguration,
            inspectedHosts: inspected,
            certificateStore: certStore,
            trafficStore: traffic,
            breakpointEngine: bpEngine,
            mapLocalEngine: mlEngine,
            rewriteEngine: rwEngine,
            logger: log,
            certificateAuthority: ca,
            clientAccess: access,
            upstreamTLSContext: originTLS,
          )

          let handlers: [any ChannelHandler] = [
            responseEncoder,
            requestDecoder,
            proxyHandler,
          ]
          return channel.eventLoop.makeCompletedFuture {
            try channel.pipeline.syncOperations.addHandlers(handlers)
          }
        }

      do {
        let serverChannel = try await bootstrap.bind(
          host: configuration.bindAddress,
          port: portToTry,
        ).get()

        guard let actualPort = serverChannel.localAddress?.port else {
          try? await serverChannel.close()
          throw ProxyServerError.boundEndpointUnavailable
        }
        var actualHost = serverChannel.localAddress?.ipAddress ?? configuration.bindAddress
        if
          actualHost.contains(":"),
          !actualHost.contains("%"),
          let scope = configuration.bindAddress.split(separator: "%", maxSplits: 1).last,
          configuration.bindAddress.contains("%") {
          actualHost += "%\(scope)"
        }

        channel = serverChannel
        boundEndpoint = ProxyEndpoint(host: actualHost, port: actualPort)
        logger.info("Proxy server listening on \(actualHost):\(actualPort)")
        return
      } catch let error as IOError where error.errnoCode == EADDRINUSE {
        logger.warning("Port \(portToTry) is already in use, trying next port...")
        continue
      }
    }

    let endPort = configuration.port + maxRetries - 1
    throw ProxyServerError.noAvailablePort(
      startPort: configuration.port,
      endPort: endPort,
    )
  }

  public func updateInspectedHosts(_ hosts: [String]) {
    configuration.inspectedHosts = hosts
    inspectedHosts.update(hosts)
  }

  public func stop() async throws {
    let serverChannel = channel

    if let serverChannel, serverChannel.isActive {
      do {
        try await serverChannel.close()
      } catch {
        logger.warning("Server channel close error: \(error)")
        throw error
      }
    }
    channel = nil
    boundEndpoint = nil

    // NIO: shutdownGracefully ignores cancellation, so a timeout can't end it.
    let group = group
    let logger = logger
    Task.detached {
      do {
        try await group.shutdownGracefully()
      } catch {
        logger.warning("Event loop shutdown error: \(error)")
      }
    }

    logger.info("Proxy server stopped")
  }

  static func handlerConfiguration(
    _ configuration: ProxyConfiguration,
    acceptedConnectionPort: Int?,
  ) -> ProxyConfiguration {
    var resolved = configuration
    resolved.port = acceptedConnectionPort ?? configuration.port
    return resolved
  }

  public var isRunning: Bool {
    channel?.isActive ?? false
  }
}
