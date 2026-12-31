import Foundation
@preconcurrency import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL

// Foundation: URLSession never sends loopback requests through a proxy.
public enum ProxyRequestClient {
  public static let bypassRulesHeader = "X-Lens-Bypass-Rules"
  public static let transactionIDHeader = "X-Lens-Transaction-ID"
  public static let inspectHeader = "X-Lens-Inspect"

  public static func writesItself(_ name: String) -> Bool {
    ["host", "content-length", "transfer-encoding", "connection", "proxy-connection"].contains(name.lowercased())
  }

  public static func send(
    url: URL,
    method: String,
    headers: [(String, String)],
    body: Data?,
    proxy: ProxyEndpoint,
    certificateDER: Data?,
    appliesRules: Bool = true,
    transactionID: UUID? = nil,
    forcesInspection: Bool = true,
    timeLimit: Duration = .seconds(300),
  ) async throws {
    guard let urlHost = url.host, let scheme = url.scheme, ["http", "https"].contains(scheme) else {
      throw URLError(.badURL)
    }
    guard !method.isEmpty, method.utf8.allSatisfy(OutboundHeadRefusal.tokenBytes.contains) else {
      throw ProxyRequestClientError.invalidMethod
    }
    let host = urlHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    let isHTTPS = scheme == "https"
    let authority = ProxyEndpoint(host: host, port: url.port ?? (isHTTPS ? 443 : 80)).urlAuthority
    var requestHeaders = HTTPHeaders(headers.filter { !writesItself($0.0) })
    requestHeaders.add(name: "Host", value: authority)
    requestHeaders.add(name: "Connection", value: "close")
    requestHeaders.remove(name: bypassRulesHeader)
    if !appliesRules {
      requestHeaders.add(name: bypassRulesHeader, value: "1")
    }
    requestHeaders.remove(name: inspectHeader)
    if forcesInspection, !isHTTPS {
      requestHeaders.add(name: inspectHeader, value: "1")
    }
    requestHeaders.remove(name: transactionIDHeader)
    if let transactionID {
      requestHeaders.add(name: transactionIDHeader, value: transactionID.uuidString)
    }
    if let body {
      requestHeaders.add(name: "Content-Length", value: "\(body.count)")
    }
    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    let path = components?.percentEncodedPath.isEmpty == false ? components!.percentEncodedPath : "/"
    let target = isHTTPS ? path + (components?.percentEncodedQuery.map { "?\($0)" } ?? "") : url.absoluteString
    let head = HTTPRequestHead(version: .http1_1, method: .init(rawValue: method), uri: target, headers: requestHeaders)
    var tlsContext: NIOSSLContext?
    if isHTTPS {
      var tls = TLSConfiguration.makeClientConfiguration()
      tls.applicationProtocols = ["http/1.1"]
      if let certificateDER {
        tls.additionalTrustRoots = try [.certificates([NIOSSLCertificate(bytes: Array(certificateDER), format: .der)])]
      }
      tlsContext = try NIOSSLContext(configuration: tls)
    }
    let ssl = tlsContext
    let eventLoop = MultiThreadedEventLoopGroup.singleton.next()
    let completion = ReplayCompletion(eventLoop: eventLoop, timeLimit: TimeAmount(timeLimit))
    let channel = try await ClientBootstrap(group: eventLoop)
      .connectTimeout(.seconds(10))
      .channelInitializer { channel in
        channel.eventLoop.makeCompletedFuture {
          let encoder = HTTPRequestEncoder()
          let decoder = ByteToMessageHandler(HTTPResponseDecoder(leftOverBytesStrategy: .forwardBytes))
          let validator = NIOHTTPRequestHeadersValidator()
          try channel.pipeline.syncOperations.addHandlers([encoder, decoder, validator])
          if let ssl {
            try channel.pipeline.syncOperations.addHandler(ReplayCONNECTHandler(
              authority: authority,
              host: host,
              forcesInspection: forcesInspection,
              tls: ssl,
              head: head,
              body: body,
              encoder: encoder,
              decoder: decoder,
              validator: validator,
              completion: completion,
            ))
          } else {
            try channel.pipeline.syncOperations.addHandler(ReplayResponseHandler(head: head, body: body, completion: completion))
          }
        }
      }.connect(host: proxy.host, port: proxy.port).flatMapError { error in
        completion.finish(.failure(error))
        return eventLoop.makeFailedFuture(error)
      }.get()
    let timeout = completion.startTimeLimit(on: channel)
    do {
      try await withTaskCancellationHandler {
        try Task.checkCancellation()
        try await completion.promise.futureResult.get()
      } onCancel: { channel.close(promise: nil) }
      timeout.cancel()
      try? await channel.close().get()
    } catch let error as URLError where error.code == .timedOut {
      throw error
    } catch {
      timeout.cancel()
      try? await channel.close().get()
      throw error
    }
  }
}

public enum ProxyRequestClientError: LocalizedError, Equatable {
  case invalidHeader
  case invalidMethod
  case noResponse

  public var errorDescription: String? {
    switch self {
    case .invalidHeader:
      "A header has a line break or another character HTTP doesn’t allow, so Lens didn’t send the request."
    case .invalidMethod:
      "The method is empty or has a space or another character HTTP doesn’t allow, so Lens didn’t send the request."
    case .noResponse:
      "The connection closed before the whole response came."
    }
  }
}

// swiftlint:disable:next no_unchecked_sendable
private final class ReplayCompletion: @unchecked Sendable {
  let promise: EventLoopPromise<Void>
  private let timeLimit: TimeAmount
  private(set) var finished = false
  private var isAnswered = false
  init(eventLoop: EventLoop, timeLimit: TimeAmount) {
    promise = eventLoop.makePromise(of: Void.self)
    self.timeLimit = timeLimit
  }

  func startTimeLimit(on channel: Channel) -> Scheduled<Void> {
    channel.eventLoop.scheduleTask(in: timeLimit) {
      self.finish(.failure(URLError(.timedOut)))
      if self.isAnswered {
        channel.close(promise: nil)
      }
    }
  }

  func answerBegan(on channel: Channel) {
    isAnswered = true
    guard finished else { return }
    let limit = startTimeLimit(on: channel)
    channel.closeFuture.whenComplete { _ in limit.cancel() }
  }

  func finish(_ result: Result<Void, Error>) {
    guard !finished else { return }
    finished = true
    promise.completeWith(result)
  }

  func headWritePromise(on eventLoop: EventLoop) -> EventLoopPromise<Void> {
    let written = eventLoop.makePromise(of: Void.self)
    written.futureResult.whenFailure { error in
      if (error as? HTTPParserError) == .invalidHeaderToken {
        self.finish(.failure(ProxyRequestClientError.invalidHeader))
      }
    }
    return written
  }
}

private final class ReplayResponseHandler: ChannelInboundHandler {
  typealias InboundIn = HTTPClientResponsePart
  let head: HTTPRequestHead
  let body: Data?
  let completion: ReplayCompletion
  private var finalResponse = false
  init(head: HTTPRequestHead, body: Data?, completion: ReplayCompletion) {
    self.head = head; self.body = body; self.completion = completion
  }

  func channelActive(context: ChannelHandlerContext) {
    send(on: context.channel)
  }

  func send(on channel: Channel) {
    channel.write(HTTPClientRequestPart.head(head), promise: completion.headWritePromise(on: channel.eventLoop))
    guard !completion.finished else { return }
    if let body, !body.isEmpty {
      channel.write(HTTPClientRequestPart.body(.byteBuffer(ByteBuffer(bytes: body))), promise: nil)
    }
    channel.writeAndFlush(HTTPClientRequestPart.end(nil), promise: nil)
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case let .head(head):
      finalResponse = head.status.code >= 200 || head.status == .switchingProtocols
      if finalResponse {
        completion.answerBegan(on: context.channel)
      }

    case .body: break

    case .end:
      guard finalResponse else { return }
      if completion.finished {
        context.close(promise: nil)
      } else {
        completion.finish(.success(()))
      }
    }
  }

  func errorCaught(context: ChannelHandlerContext, error: Error) {
    completion.finish(.failure(error)); context.close(promise: nil)
  }

  func channelInactive(context: ChannelHandlerContext) {
    completion.finish(.failure(ProxyRequestClientError.noResponse))
    context.fireChannelInactive()
  }
}

// swiftlint:disable:next no_unchecked_sendable
private final class ReplayCONNECTHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
  typealias InboundIn = HTTPClientResponsePart
  let authority: String
  let host: String
  let forcesInspection: Bool
  let tls: NIOSSLContext
  let head: HTTPRequestHead
  let body: Data?
  let encoder: HTTPRequestEncoder
  let decoder: ByteToMessageHandler<HTTPResponseDecoder>
  let validator: NIOHTTPRequestHeadersValidator
  let completion: ReplayCompletion
  private var accepted = false
  private var upgrading = false
  init(
    authority: String,
    host: String,
    forcesInspection: Bool,
    tls: NIOSSLContext,
    head: HTTPRequestHead,
    body: Data?,
    encoder: HTTPRequestEncoder,
    decoder: ByteToMessageHandler<HTTPResponseDecoder>,
    validator: NIOHTTPRequestHeadersValidator,
    completion: ReplayCompletion,
  ) {
    self.authority = authority; self.host = host; self.forcesInspection = forcesInspection
    self.tls = tls; self.head = head; self.body = body
    self.encoder = encoder; self.decoder = decoder; self.validator = validator; self.completion = completion
  }

  func channelActive(context: ChannelHandlerContext) {
    var connect = HTTPRequestHead(version: .http1_1, method: .CONNECT, uri: authority, headers: ["Host": authority])
    if forcesInspection {
      connect.headers.add(name: ProxyRequestClient.inspectHeader, value: "1")
    }
    context.write(
      NIOAny(HTTPClientRequestPart.head(connect)),
      promise: completion.headWritePromise(on: context.eventLoop),
    )
    guard !completion.finished else { return }
    context.writeAndFlush(NIOAny(HTTPClientRequestPart.end(nil)), promise: nil)
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case let .head(head): accepted = (200 ..< 300).contains(head.status.code)
    case .body: break
    case .end:
      guard accepted else { errorCaught(context: context, error: URLError(.cannotConnectToHost)); return }
      upgrading = true
      let channel = context.channel
      channel.pipeline.syncOperations.removeHandler(decoder).flatMap {
        channel.pipeline.syncOperations.removeHandler(self.encoder)
      }.flatMap {
        channel.pipeline.syncOperations.removeHandler(self.validator)
      }.flatMap {
        channel.pipeline.removeHandler(self)
      }.flatMapThrowing {
        let response = ReplayResponseHandler(head: self.head, body: self.body, completion: self.completion)
        try channel.pipeline.syncOperations.addHandlers([
          NIOSSLClientHandler(context: self.tls, serverHostname: self.host),
          HTTPRequestEncoder(),
          ByteToMessageHandler(HTTPResponseDecoder()),
          NIOHTTPRequestHeadersValidator(),
          response,
        ])
        response.send(on: channel)
      }.whenFailure { error in
        self.completion.finish(.failure(error)); channel.close(promise: nil)
      }
    }
  }

  func errorCaught(context: ChannelHandlerContext, error: Error) {
    completion.finish(.failure(error)); context.close(promise: nil)
  }

  func channelInactive(context: ChannelHandlerContext) {
    if !upgrading {
      completion.finish(.failure(ProxyRequestClientError.noResponse))
    }
    context.fireChannelInactive()
  }
}
