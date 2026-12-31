import Foundation
import Logging
@preconcurrency import NIOCore
@preconcurrency import NIOHTTP1

// swiftlint:disable:next no_unchecked_sendable
final class RequestCaptureHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPServerRequestPart
  typealias InboundOut = HTTPServerRequestPart

  private let trafficStore: TrafficStore
  private let maxBodyCaptureSize: Int
  private let logger: Logger
  private let shouldCaptureHost: @Sendable (String) -> Bool
  private let isHTTPS: Bool
  private let targetHost: String

  private let transactionTracker: TransactionTracker?

  private var transactionId: UUID?
  private var isSentByLens = false
  private var method: String?
  private var uri: String?
  private var headers: [(String, String)] = []
  private var bodyBuffer: Data = .init()
  private var requestSentTime: Date?
  private var isInspected = true
  private var clientAddress: String?
  private var clientApp: TrafficClientApp?
  private var didResolveClientApp = false

  init(
    trafficStore: TrafficStore,
    targetHost: String,
    isHTTPS: Bool,
    transactionTracker: TransactionTracker? = nil,
    maxBodyCaptureSize: Int = 10_485_760,
    shouldCaptureHost: @escaping @Sendable (String) -> Bool = { _ in true },
    logger: Logger,
  ) {
    self.trafficStore = trafficStore
    self.targetHost = targetHost
    self.shouldCaptureHost = shouldCaptureHost
    self.isHTTPS = isHTTPS
    self.transactionTracker = transactionTracker
    self.maxBodyCaptureSize = max(0, maxBodyCaptureSize)
    self.logger = logger
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    var data = data
    let part = unwrapInboundIn(data)

    switch part {
    case var .head(head):
      let bypassesRules = head.headers.contains(name: ProxyRequestClient.bypassRulesHeader)
      if bypassesRules {
        head.headers.remove(name: ProxyRequestClient.bypassRulesHeader)
        data = wrapInboundOut(.head(head))
      }
      transactionTracker?.requestedURI = head.uri
      let forcesInspection = head.headers.contains(name: ProxyRequestClient.inspectHeader)
      if forcesInspection {
        head.headers.remove(name: ProxyRequestClient.inspectHeader)
        data = wrapInboundOut(.head(head))
      }
      isInspected = forcesInspection || shouldCaptureHost(requestURL(for: head.uri).host ?? targetHost)
      transactionTracker?.bypassesRules = bypassesRules || !isInspected
      let requestedID = head.headers.first(name: ProxyRequestClient.transactionIDHeader).flatMap(UUID.init(uuidString:))
      if head.headers.contains(name: ProxyRequestClient.transactionIDHeader) {
        head.headers.remove(name: ProxyRequestClient.transactionIDHeader)
        data = wrapInboundOut(.head(head))
      }
      transactionId = requestedID ?? UUID()
      isSentByLens = requestedID != nil
      requestSentTime = Date()
      clientAddress = ClientProcessResolver.recordedClientAddress(of: context.channel)
      if !didResolveClientApp {
        resolveClientApp(of: context.channel)
      }
      transactionTracker?.sender = TrafficClientID(
        clientAddress: clientAddress,
        isSentByLens: isSentByLens,
        simulator: clientApp?.simulator?.udid,
      )
      transactionTracker?.currentTransactionId = transactionId
      method = head.method.rawValue
      uri = head.uri
      headers = head.headers.map { ($0.name, $0.value) }
      bodyBuffer = Data()

    case var .body(buffer):
      if let bytes = buffer.readBytes(length: min(buffer.readableBytes, max(0, maxBodyCaptureSize - bodyBuffer.count))) {
        bodyBuffer.append(contentsOf: bytes)
      }

    case .end:
      if let transactionId, let method, let uri {
        let url = requestURL(for: uri)

        if isInspected {
          trafficStore.recordNewRequest(
            id: transactionId,
            method: method,
            url: url,
            host: url.host.map { host in url.port.map { "\(host):\($0)" } ?? host } ?? targetHost,
            headers: headers,
            body: bodyBuffer.isEmpty ? nil : bodyBuffer,
            isHTTPS: isHTTPS,
            requestSentTime: requestSentTime ?? Date(),
            clientAddress: clientAddress,
            clientApp: clientApp,
            isSentByLens: isSentByLens,
          )

          logger.debug("Captured request: \(method) \(url.absoluteString), body: \(bodyBuffer.count) bytes")
        }
      }

      resetState()
    }

    context.fireChannelRead(data)
  }

  private func requestURL(for uri: String) -> URL {
    let scheme = isHTTPS ? "https" : "http"
    let urlString: String =
      if uri.hasPrefix("http://") || uri.hasPrefix("https://") {
        uri
      } else {
        "\(scheme)://\(targetHost)\(uri)"
      }
    return URL(string: urlString) ?? URL(string: "\(scheme)://\(targetHost)/")!
  }

  private func resolveClientApp(of channel: any Channel) {
    guard !isSentByLens else {
      didResolveClientApp = true
      return
    }
    switch ClientProcessResolver.shared.lookUp(for: channel) {
    case let .found(app):
      clientApp = app
      didResolveClientApp = true

    case .notFound:
      didResolveClientApp = true

    case .deferred:
      break
    }
  }

  private func resetState() {
    transactionId = nil
    isInspected = true
    isSentByLens = false
    requestSentTime = nil
    method = nil
    uri = nil
    headers = []
    bodyBuffer = Data()
    clientAddress = nil
  }
}
