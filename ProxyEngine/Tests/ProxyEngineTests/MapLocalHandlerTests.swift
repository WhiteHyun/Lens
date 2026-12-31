import NIOCore
import NIOEmbedded
import NIOHTTP1
import Testing
@testable import ProxyEngine

struct MapLocalHandlerTests {
  @MainActor
  @Test
  func `inline response closes client after final flush`() async throws {
    let engine = MapLocalEngine()
    engine.rules.append(MapLocalRule(
      name: "Inline fixture",
      matchPattern: "*example.com/local*",
      responseSource: .inlineBody,
      responseBody: "{\"source\":\"local\"}",
      responseContentType: "application/json",
    ))
    let handler = MapLocalHandler(
      mapLocalEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)
    try activate(channel)

    _ = try channel.writeInbound(HTTPServerRequestPart.head(.init(
      version: .http1_1,
      method: .GET,
      uri: "/local",
    )))
    _ = try channel.writeInbound(HTTPServerRequestPart.end(nil))

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    var responseParts = [HTTPServerResponsePart]()
    while let part = try channel.readOutbound(as: HTTPServerResponsePart.self) {
      responseParts.append(part)
    }
    guard case let .head(responseHead) = responseParts.first else {
      Issue.record("Expected response head as the first part")
      return
    }
    #expect(responseHead.headers.first(name: "Connection") == "close")
    if let finalPart = responseParts.last, case .end = finalPart {
    } else {
      Issue.record("Expected response end as the final part")
    }
    #expect(channel.isActive == false)

    _ = try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `a request past the rule's match limit is forwarded`() async throws {
    let engine = MapLocalEngine()
    let once = MapLocalRule(
      name: "Once",
      matchPattern: "*example.com/local*",
      responseSource: .inlineBody,
      responseBody: "{}",
      statusCode: 500,
      matchLimit: 1,
    )
    engine.rules = [once]

    func send() async throws -> (answered: [HTTPServerResponsePart], forwarded: [HTTPServerRequestPart]) {
      let handler = MapLocalHandler(
        mapLocalEngine: engine,
        trafficStore: TrafficStore(),
        targetHost: "example.com",
        logger: .init(label: "test"),
      )
      let channel = EmbeddedChannel(handler: handler)
      try activate(channel)
      _ = try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .GET, uri: "/local")))
      _ = try channel.writeInbound(HTTPServerRequestPart.end(nil))
      for _ in 0 ..< 20 {
        await Task.yield()
        channel.embeddedEventLoop.run()
      }
      var answered = [HTTPServerResponsePart]()
      while let part = try channel.readOutbound(as: HTTPServerResponsePart.self) {
        answered.append(part)
      }
      var forwarded = [HTTPServerRequestPart]()
      while let part = try channel.readInbound(as: HTTPServerRequestPart.self) {
        forwarded.append(part)
      }
      _ = try channel.finish(acceptAlreadyClosed: true)
      return (answered, forwarded)
    }

    let first = try await send()
    guard case let .head(head) = first.answered.first else {
      Issue.record("Expected the rule to answer the first request")
      return
    }
    #expect(head.status == .internalServerError)
    #expect(first.forwarded.isEmpty)
    #expect(engine.matchesLeft(for: once) == 0)

    let second = try await send()
    #expect(second.answered.isEmpty)
    guard case let .head(forwardedHead) = second.forwarded.first else {
      Issue.record("Expected the second request to go on to the server")
      return
    }
    #expect(forwardedHead.uri == "/local")
    #expect(engine.matchCounts[once.id]?.used == 1)
  }

  private func activate(_ channel: EmbeddedChannel) throws {
    let address = try SocketAddress(unixDomainSocketPath: "/map-local-inline")
    try channel.connect(to: address).wait()
  }
}
