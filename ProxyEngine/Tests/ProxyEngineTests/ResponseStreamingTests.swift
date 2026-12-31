import Foundation
import NIOCore
import NIOEmbedded
import NIOHTTP1
import Testing
@testable import ProxyEngine

@MainActor
struct ResponseStreamingTests {
  @Test(arguments: [false, true])
  func `response chunks arrive before end`(headerRewrite: Bool) async throws {
    let rewrite = RewriteEngine()
    if headerRewrite {
      rewrite.rules = [RewriteRule(name: "Header", actions: [
        RewriteAction(type: .addHeader, phase: .response, headerName: "X-Lens", headerValue: "streaming")
      ])]
    }
    let channel = EmbeddedChannel()
    try channel.pipeline.syncOperations.addHandlers([
      RewriteHandler(
        rewriteEngine: rewrite,
        trafficStore: TrafficStore(),
        targetHost: "example.com",
        logger: .init(label: "test"),
      ),
      BreakpointHandler(
        breakpointEngine: BreakpointEngine(),
        trafficStore: TrafficStore(),
        targetHost: "example.com",
        logger: .init(label: "test"),
      ),
    ])
    try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .GET, uri: "/stream")))
    try channel.writeInbound(HTTPServerRequestPart.end(nil))
    await settle(channel)
    while try channel.readInbound(as: HTTPServerRequestPart.self) != nil {
    }
    channel.writeAndFlush(
      HTTPServerResponsePart.head(.init(
        version: .http1_1,
        status: .ok,
        headers: ["Content-Type": "text/event-stream", "Transfer-Encoding": "chunked"],
      )),
      promise: nil,
    )
    channel.writeAndFlush(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(string: "data: first\n\n"))), promise: nil)
    await settle(channel)
    guard case let .head(head) = try channel.readOutbound(as: HTTPServerResponsePart.self) else {
      Issue.record("Response headers must arrive without EOF"); return
    }
    #expect(head.headers.first(name: "X-Lens") == (headerRewrite ? "streaming" : nil))
    guard case let .body(.byteBuffer(chunk)) = try channel.readOutbound(as: HTTPServerResponsePart.self) else {
      Issue.record("First event must arrive without EOF"); return
    }
    #expect(String(buffer: chunk) == "data: first\n\n")
    channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
    await settle(channel)
    _ = try channel.finish()
  }

  @Test
  func `event stream breakpoint pauses headers then resumes events`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.rules = [BreakpointRule(name: "Stream", interceptRequest: false, interceptResponse: true)]
    let channel = EmbeddedChannel(handler: BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    ))
    try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .GET, uri: "/stream")))
    try channel.writeInbound(HTTPServerRequestPart.end(nil))
    await settle(channel)
    while try channel.readInbound(as: HTTPServerRequestPart.self) != nil {
    }
    channel.writeAndFlush(
      HTTPServerResponsePart.head(.init(
        version: .http1_1,
        status: .ok,
        headers: ["Content-Type": "text/event-stream", "Transfer-Encoding": "chunked"],
      )),
      promise: nil,
    )
    channel.writeAndFlush(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(string: "data: first\n\n"))), promise: nil)
    await settle(channel)
    #expect(try channel.readOutbound(as: HTTPServerResponsePart.self) == nil)
    let interception = try #require(engine.activeInterceptions.first)
    #expect(interception.phase == .response)
    engine.resumeOriginal(interceptionId: interception.id)
    await settle(channel)
    guard
      case .head = try channel.readOutbound(as: HTTPServerResponsePart.self),
      case let .body(.byteBuffer(chunk)) = try channel.readOutbound(as: HTTPServerResponsePart.self)
    else {
      Issue.record("Resume must release headers and event without EOF"); return
    }
    #expect(String(buffer: chunk) == "data: first\n\n")
    channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
    await settle(channel)
    _ = try channel.finish()
  }

  @Test
  func `body rewrite preserves split event and UTF 8 boundaries`() async throws {
    let engine = RewriteEngine()
    engine.rules = [RewriteRule(
      name: "Event",
      actions: [RewriteAction(type: .modifyBody, phase: .response, findPattern: "안녕", replaceString: "hello")],
    )]
    let channel = EmbeddedChannel(handler: RewriteHandler(
      rewriteEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    ))
    try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .GET, uri: "/stream")))
    try channel.writeInbound(HTTPServerRequestPart.end(nil))
    await settle(channel)
    channel.writeAndFlush(
      HTTPServerResponsePart.head(.init(
        version: .http1_1,
        status: .ok,
        headers: ["Content-Type": "text/event-stream", "Transfer-Encoding": "chunked"],
      )),
      promise: nil,
    )
    await settle(channel)
    _ = try channel.readOutbound(as: HTTPServerResponsePart.self)
    let bytes = Array("data: 안녕\r\n\r\n".utf8)
    for byte in bytes {
      channel.writeAndFlush(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(bytes: [byte]))), promise: nil)
    }
    guard case let .body(.byteBuffer(chunk)) = try channel.readOutbound(as: HTTPServerResponsePart.self) else {
      Issue.record("Complete event must be delivered without response EOF"); return
    }
    #expect(String(buffer: chunk) == "data: hello\r\n\r\n")
    channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
    await settle(channel)
    _ = try channel.finish()
  }

  @Test(arguments: [
    RewriteAction.modify("event", to: "é"),
    .replace(with: "data: é\n\n"),
  ])
  func `a changed event is UTF-8`(action: RewriteAction) async throws {
    let engine = RewriteEngine()
    engine.rules = [RewriteRule(name: "Event", actions: [action])]
    let channel = EmbeddedChannel(handler: RewriteHandler(
      rewriteEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    ))
    try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .GET, uri: "/stream")))
    try channel.writeInbound(HTTPServerRequestPart.end(nil))
    await settle(channel)
    channel.writeAndFlush(HTTPServerResponsePart.head(.init(
      version: .http1_1,
      status: .ok,
      headers: ["Content-Type": "text/event-stream; charset=iso-8859-1", "Transfer-Encoding": "chunked"],
    )), promise: nil)
    channel.writeAndFlush(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(string: "data: event\n\n"))), promise: nil)
    await settle(channel)
    guard
      case let .head(head) = try channel.readOutbound(as: HTTPServerResponsePart.self),
      case let .body(.byteBuffer(event)) = try channel.readOutbound(as: HTTPServerResponsePart.self)
    else {
      Issue.record("The event must be delivered before the end"); return
    }
    #expect(head.headers["Content-Type"] == ["text/event-stream; charset=iso-8859-1"])
    #expect(Data(event.readableBytesView) == Data("data: é\n\n".utf8))
    channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
    await settle(channel)
    _ = try channel.finish()
  }

  @Test
  func `a rule that sends a request elsewhere still applies its response actions`() async throws {
    let engine = RewriteEngine()
    engine.rules = [RewriteRule(
      name: "Mock ranking",
      matchPattern: "staging-api.example.com/v1/*",
      actions: [
        RewriteAction(
          type: .modifyURL,
          phase: .request,
          findPattern: "https://staging-api.example.com",
          replaceString: "http://localhost:8080",
        ),
        RewriteAction(type: .addHeader, phase: .response, headerName: "X-Mocked", headerValue: "1"),
      ],
    )]
    let channel = EmbeddedChannel(handler: RewriteHandler(
      rewriteEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "staging-api.example.com",
      origin: "https://staging-api.example.com",
      logger: .init(label: "test"),
    ))
    try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .GET, uri: "/v1/ranking")))
    try channel.writeInbound(HTTPServerRequestPart.end(nil))
    await settle(channel)
    guard case let .head(forwarded) = try channel.readInbound(as: HTTPServerRequestPart.self) else {
      Issue.record("The request must be forwarded"); return
    }
    #expect(forwarded.uri == "http://localhost:8080/v1/ranking")

    channel.writeAndFlush(HTTPServerResponsePart.head(.init(version: .http1_1, status: .ok)), promise: nil)
    channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
    await settle(channel)
    guard case let .head(response) = try channel.readOutbound(as: HTTPServerResponsePart.self) else {
      Issue.record("The response must be delivered"); return
    }
    #expect(response.headers["X-Mocked"] == ["1"])
    _ = try channel.finish()
  }

  private func settle(_ channel: EmbeddedChannel) async {
    for _ in 0 ..< 40 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }
  }

  @Test(arguments: CompressedSSEFixture.encodings)
  func `header only rewrite preserves compressed bytes and encoding`(encoding: String) async throws {
    let fixture = try CompressedSSEFixture(encoding: encoding)
    let engine = RewriteEngine()
    engine.rules = [RewriteRule(name: "Header", actions: [
      RewriteAction(type: .addHeader, phase: .response, headerName: "X-Lens", headerValue: "streaming")
    ])]
    let channel = EmbeddedChannel(handler: RewriteHandler(
      rewriteEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    ))
    try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .GET, uri: "/stream")))
    try channel.writeInbound(HTTPServerRequestPart.end(nil))
    await settle(channel)
    channel.writeAndFlush(HTTPServerResponsePart.head(.init(
      version: .http1_1,
      status: .ok,
      headers: ["Content-Type": "text/event-stream", "Content-Encoding": encoding, "Transfer-Encoding": "chunked"],
    )), promise: nil)
    channel.writeAndFlush(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(bytes: fixture.first))), promise: nil)
    await settle(channel)
    guard
      case let .head(head) = try channel.readOutbound(as: HTTPServerResponsePart.self),
      case let .body(.byteBuffer(chunk)) = try channel.readOutbound(as: HTTPServerResponsePart.self)
    else {
      Issue.record("Compressed response must pass through before EOF"); return
    }
    #expect(head.headers.first(name: "Content-Encoding") == encoding)
    #expect(head.headers.first(name: "X-Lens") == "streaming")
    #expect(Data(chunk.readableBytesView) == fixture.first)
    channel.writeAndFlush(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(bytes: fixture.last))), promise: nil)
    channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
    await settle(channel)
    _ = try channel.finish()
  }
}
