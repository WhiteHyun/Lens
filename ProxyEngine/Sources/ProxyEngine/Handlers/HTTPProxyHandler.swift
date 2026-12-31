import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL

// swiftlint:disable:next no_unchecked_sendable
final class HTTPProxyHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPServerRequestPart
  typealias InboundOut = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart

  private let configuration: ProxyConfiguration
  private let inspectedHosts: InspectedHosts
  private let certificateStore: CertificateStore?
  private let trafficStore: TrafficStore
  private let breakpointEngine: BreakpointEngine
  private let mapLocalEngine: MapLocalEngine
  private let rewriteEngine: RewriteEngine
  private let logger: Logger
  private let upstreamTLSContext: NIOSSLContext?
  private let maxBodyCaptureSize: Int

  private let certificateAuthority: CertificateAuthority?
  private let clientAccess: ClientAccess

  init(
    configuration: ProxyConfiguration,
    inspectedHosts: InspectedHosts,
    certificateStore: CertificateStore?,
    trafficStore: TrafficStore,
    breakpointEngine: BreakpointEngine,
    mapLocalEngine: MapLocalEngine,
    rewriteEngine: RewriteEngine,
    logger: Logger,
    certificateAuthority: CertificateAuthority?,
    clientAccess: ClientAccess,
    upstreamTLSContext: NIOSSLContext? = nil,
  ) {
    self.configuration = configuration
    self.inspectedHosts = inspectedHosts
    self.certificateStore = certificateStore
    self.trafficStore = trafficStore
    self.breakpointEngine = breakpointEngine
    self.mapLocalEngine = mapLocalEngine
    self.rewriteEngine = rewriteEngine
    self.logger = logger
    self.upstreamTLSContext = upstreamTLSContext
    maxBodyCaptureSize = configuration.maxBodyCaptureSize
    self.certificateAuthority = certificateAuthority
    self.clientAccess = clientAccess
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let part = unwrapInboundIn(data)

    switch part {
    case let .head(head):
      if
        head.method == .GET,
        let listenerAddress = context.channel.localAddress,
        let listenerHost = listenerAddress.ipAddress,
        let listenerPort = listenerAddress.port,
        let probe = FirstCaptureProbe.verificationProbe(
          from: head.uri,
          hostHeader: head.headers.first(name: "host"),
          listenerEndpoint: ProxyEndpoint(host: listenerHost, port: listenerPort),
        ) {
        serveVerificationPage(
          context: context,
          probe: probe,
          isAdmitted: clientAccess.admits(context.channel, headers: head.headers.map { ($0.name, $0.value) }),
        )
        return
      }

      if head.method == .GET, let certPath = extractCertPath(from: head.uri) {
        serveCertificate(context: context, isPEM: certPath != "/ca.crt")
        return
      }

      guard clientAccess.admits(context.channel, headers: head.headers.map { ($0.name, $0.value) }) else {
        refuseDevice(context: context)
        return
      }

      if head.method == .CONNECT {
        handleCONNECT(context: context, head: head)
      } else {
        handleDirectProxy(context: context, head: head)
      }

    case .body, .end:
      context.fireChannelRead(data)
    }
  }

  func errorCaught(context: ChannelHandlerContext, error: Error) {
    logger.error("HTTPProxyHandler error: \(error)")
    context.close(promise: nil)
  }

  private func handleCONNECT(context: ChannelHandlerContext, head: HTTPRequestHead) {
    let (host, port) = parseHostPort(from: head.uri, defaultPort: 443)

    logger.info("CONNECT \(host):\(port)")

    let transactionId = UUID()
    let hostWithPort = port == 443 ? host : "\(host):\(port)"
    guard let connectURL = URL(string: "https://\(hostWithPort)") ?? URL(string: "https://\(host)") else {
      logger.warning("Invalid CONNECT host: \(head.uri)")
      let response = HTTPResponseHead(version: head.version, status: .badRequest)
      context.write(wrapOutboundOut(.head(response)), promise: nil)
      context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
      context.close(promise: nil)
      return
    }

    let isInspected = head.headers.contains(name: ProxyRequestClient.inspectHeader) || inspectedHosts.contains(host)
    let shouldMITM = configuration.mitmEnabled && isInspected

    if !shouldMITM {
      let requestHeaders = head.headers.filter { $0.name.lowercased() != ProxyRequestClient.inspectHeader.lowercased() }
        .map { ($0.name, $0.value) }
      trafficStore.recordNewRequest(
        id: transactionId,
        method: "CONNECT",
        url: connectURL,
        host: hostWithPort,
        headers: requestHeaders,
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
        clientAddress: ClientProcessResolver.recordedClientAddress(of: context.channel),
        clientApp: ClientProcessResolver.shared.app(for: context.channel),
      )
    }

    let connectHandler = ConnectHandler(
      targetHost: host,
      targetPort: port,
      transactionId: transactionId,
      shouldMITM: shouldMITM,
      certificateStore: certificateStore,
      trafficStore: trafficStore,
      breakpointEngine: breakpointEngine,
      mapLocalEngine: mapLocalEngine,
      rewriteEngine: rewriteEngine,
      logger: logger,
      upstreamTLSContext: upstreamTLSContext,
      upstreamGuard: upstreamGuard(for: context.channel),
      maxBodyCaptureSize: maxBodyCaptureSize,
    )

    nonisolated(unsafe) let ctx = context
    context.pipeline.syncOperations.removeHandler(context: ctx).flatMap {
      ctx.pipeline.addHandler(connectHandler)
    }.whenFailure { [self] error in
      logger.error("Failed to install ConnectHandler: \(error)")
      ctx.close(promise: nil)
    }
  }

  private func handleDirectProxy(context: ChannelHandlerContext, head: HTTPRequestHead) {
    guard let url = URL(string: head.uri), let urlHost = url.host else {
      logger.warning("Invalid absolute URI: \(head.uri)")
      sendBadRequest(context: context)
      return
    }

    let host = urlHost
    let port = url.port ?? 80
    do {
      let codecs: [any ChannelHandler] = try [
        context.pipeline.syncOperations.handler(type: HTTPResponseEncoder.self),
        context.pipeline.syncOperations.handler(type: ByteToMessageHandler<HTTPRequestDecoder>.self),
      ]
      try HTTPProxyPipeline.install(
        clientChannel: context.channel,
        host: host,
        port: port,
        trafficStore: trafficStore,
        breakpointEngine: breakpointEngine,
        mapLocalEngine: mapLocalEngine,
        rewriteEngine: rewriteEngine,
        logger: logger,
        isHTTPS: false,
        maxBodyCaptureSize: configuration.maxBodyCaptureSize,
        shouldCaptureHost: { [inspectedHosts] host in inspectedHosts.contains(host) },
        existingCodecs: codecs,
        upstreamTLSContext: upstreamTLSContext,
        upstreamGuard: upstreamGuard(for: context.channel),
      )
      context.fireChannelRead(wrapInboundOut(.head(head)))
      context.pipeline.removeHandler(self, promise: nil)
    } catch {
      logger.error("Failed to install HTTP pipeline: \(error)")
      sendBadGateway(context: context)
    }
  }

  private func upstreamGuard(for channel: any Channel) -> UpstreamGuard {
    UpstreamGuard(
      isOtherDevice: clientAccess.isOtherDevice(channel),
      proxyAddress: channel.localAddress?.ipAddress.map(TrafficClientID.normalized),
      proxyPort: channel.localAddress?.port,
    )
  }

  private func refuseDevice(context: ChannelHandlerContext) {
    let body =
      if clientAccess.hasDenied(context.channel) {
        "This device was denied in Lens. To be asked again, stop and start the proxy in Lens on the Mac.\n"
      } else {
        "Lens is waiting for this device to be allowed. Open Lens on the Mac and choose Allow, then try again.\n"
      }
    var headers = HTTPHeaders()
    headers.add(name: "Content-Type", value: "text/plain; charset=utf-8")
    headers.add(name: "Content-Length", value: "\(body.utf8.count)")
    headers.add(name: "Connection", value: "close")
    context.write(
      wrapOutboundOut(.head(HTTPResponseHead(version: .http1_1, status: .forbidden, headers: headers))),
      promise: nil,
    )
    context.write(wrapOutboundOut(.body(.byteBuffer(context.channel.allocator.buffer(string: body)))), promise: nil)
    nonisolated(unsafe) let ctx = context
    context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
      ctx.close(promise: nil)
    }
  }

  private func sendBadRequest(context: ChannelHandlerContext) {
    let head = HTTPResponseHead(version: .http1_1, status: .badRequest)
    context.write(wrapOutboundOut(.head(head)), promise: nil)
    nonisolated(unsafe) let ctx = context
    context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
      ctx.close(promise: nil)
    }
  }

  private func sendBadGateway(context: ChannelHandlerContext) {
    let body = "Bad Gateway"
    var headers = HTTPHeaders()
    headers.add(name: "Content-Type", value: "text/plain")
    headers.add(name: "Content-Length", value: "\(body.count)")

    let head = HTTPResponseHead(version: .http1_1, status: .badGateway, headers: headers)
    context.write(wrapOutboundOut(.head(head)), promise: nil)

    var buffer = context.channel.allocator.buffer(capacity: body.count)
    buffer.writeString(body)
    context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
    nonisolated(unsafe) let ctx = context
    context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
      ctx.close(promise: nil)
    }
  }

  private func serveCertificate(context: ChannelHandlerContext, isPEM: Bool) {
    guard let ca = certificateAuthority else {
      sendNotFound(context: context, message: "MITM is not enabled. No CA certificate available.")
      return
    }

    do {
      let body: Data
      let contentType: String
      let filename: String

      if isPEM {
        let pem = try ca.caCertificatePEM
        body = Data(pem.utf8)
        contentType = "application/x-pem-file"
        filename = "ProxyApp_CA.pem"
      } else {
        body = try ca.caCertificateDER
        contentType = "application/x-x509-ca-cert"
        filename = "ProxyApp_CA.crt"
      }

      var headers = HTTPHeaders()
      headers.add(name: "Content-Type", value: contentType)
      headers.add(name: "Content-Length", value: "\(body.count)")
      headers.add(name: "Content-Disposition", value: "attachment; filename=\"\(filename)\"")

      let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: headers)
      context.write(wrapOutboundOut(.head(head)), promise: nil)

      var buffer = context.channel.allocator.buffer(capacity: body.count)
      buffer.writeBytes(body)
      context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
      context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    } catch {
      logger.error("Failed to serve certificate: \(error)")
      sendBadGateway(context: context)
    }
  }

  private func sendNotFound(context: ChannelHandlerContext, message: String) {
    var headers = HTTPHeaders()
    headers.add(name: "Content-Type", value: "text/plain")
    headers.add(name: "Content-Length", value: "\(message.utf8.count)")

    let head = HTTPResponseHead(version: .http1_1, status: .notFound, headers: headers)
    context.write(wrapOutboundOut(.head(head)), promise: nil)

    var buffer = context.channel.allocator.buffer(capacity: message.utf8.count)
    buffer.writeString(message)
    context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
    nonisolated(unsafe) let ctx = context
    context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
      ctx.close(promise: nil)
    }
  }

  private func probeContent(_ probe: FirstCaptureProbe) -> String {
    """
    <h1 id="title">Verifying Lens capture…</h1>
    <p id="detail">Keep this page open until both checks finish.</p>
    <script>
      (async () => {
        const send = async url => { try { await fetch(url, { mode: 'no-cors', cache: 'no-store' }); } catch (_) {} };
        await send('\(probe.url(for: .http).absoluteString)');
        await send('\(probe.url(for: .https).absoluteString)');
        document.getElementById('title').textContent = 'Verification sent';
        document.getElementById('detail').textContent = 'Return to Lens to see the result.';
      })();
    </script>
    """
  }

  private func accessContent(isDenied: Bool) -> String {
    if isDenied {
      """
      <h1>This device was denied in Lens</h1>
      <p>To be asked again, stop and start the proxy in Lens on the Mac. Then open this page again.</p>
      """
    } else {
      """
      <meta http-equiv="refresh" content="2">
      <h1>Allow this device in Lens</h1>
      <p>Choose Allow in Lens on the Mac. This page then goes on by itself.</p>
      """
    }
  }

  private func serveVerificationPage(
    context: ChannelHandlerContext,
    probe: FirstCaptureProbe,
    isAdmitted: Bool,
  ) {
    let html = """
      <!doctype html>
      <html lang="en">
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>Lens Capture Verification</title>
      <style>
        body { font: 17px system-ui; max-width: 32rem; margin: 18vh auto; padding: 0 24px; color: #171717; }
        h1 { font-size: 1.5rem; } p { line-height: 1.5; color: #555; }
      </style>
      \(isAdmitted ? probeContent(probe) : accessContent(isDenied: clientAccess.hasDenied(context.channel)))
      </html>
      """
    let body = Array(html.utf8)
    var headers = HTTPHeaders()
    headers.add(name: "Content-Type", value: "text/html; charset=utf-8")
    headers.add(name: "Content-Length", value: "\(body.count)")
    headers.add(name: "Cache-Control", value: "no-store")
    headers.add(
      name: "Content-Security-Policy",
      value: "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
        + "connect-src http://example.com https://example.com",
    )
    headers.add(name: "Connection", value: "close")

    let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: headers)
    context.write(wrapOutboundOut(.head(head)), promise: nil)
    var buffer = context.channel.allocator.buffer(capacity: body.count)
    buffer.writeBytes(body)
    context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
    nonisolated(unsafe) let ctx = context
    context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
      ctx.close(promise: nil)
    }
  }

  private func extractCertPath(from uri: String) -> String? {
    CertPathMatcher.extractCertPath(from: uri, proxyPort: configuration.port)
  }

  private func parseHostPort(from uri: String, defaultPort: Int) -> (String, Int) {
    let components = uri.split(separator: ":", maxSplits: 1)
    let host = String(components[0])
    let port: Int =
      if components.count > 1, let p = Int(components[1]) {
        p
      } else {
        defaultPort
      }
    return (host, port)
  }
}
