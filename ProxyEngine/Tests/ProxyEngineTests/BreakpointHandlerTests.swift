import Foundation
import NIOCore
import NIOEmbedded
import NIOHTTP1
import Testing
@testable import ProxyEngine

struct BreakpointHandlerTests {
  @MainActor
  @Test
  func `response write accepts HTTP server response part`() throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Type": "application/json"])
    try channel.writeOutbound(HTTPServerResponsePart.head(head))

    var buf = channel.allocator.buffer(capacity: 13)
    buf.writeString("{\"status\":\"ok\"}")
    try channel.writeOutbound(HTTPServerResponsePart.body(.byteBuffer(buf)))

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `response body multiple IO data chunks`() throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPResponseHead(version: .http1_1, status: .ok)
    try channel.writeOutbound(HTTPServerResponsePart.head(head))

    var chunk1 = channel.allocator.buffer(capacity: 5)
    chunk1.writeString("Hello")
    var chunk2 = channel.allocator.buffer(capacity: 6)
    chunk2.writeString(" World")

    try channel.writeOutbound(HTTPServerResponsePart.body(.byteBuffer(chunk1)))
    try channel.writeOutbound(HTTPServerResponsePart.body(.byteBuffer(chunk2)))

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `request head and body accepted`() throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPRequestHead(version: .http1_1, method: .POST, uri: "/api/data")
    try channel.writeInbound(HTTPServerRequestPart.head(head))

    var bodyBuffer = channel.allocator.buffer(capacity: 11)
    bodyBuffer.writeString("hello world")
    try channel.writeInbound(HTTPServerRequestPart.body(bodyBuffer))

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `response passthrough forwards all parts`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPResponseHead(version: .http1_1, status: .ok)
    var bodyBuffer = channel.allocator.buffer(capacity: 2)
    bodyBuffer.writeString("{}")

    channel.pipeline.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(bodyBuffer))), promise: nil)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.end(nil)), promise: nil)
    channel.pipeline.flush()

    for _ in 0 ..< 10 {
      try await Task.yield()
      channel.embeddedEventLoop.run()
    }

    var parts = [HTTPServerResponsePart]()
    while let part = try channel.readOutbound(as: HTTPServerResponsePart.self) {
      parts.append(part)
    }

    #expect(parts.count == 3)

    if case let .head(outHead) = parts[0] {
      #expect(outHead.status == .ok)
    } else {
      Issue.record("Expected .head as first part")
    }

    if case let .body(ioData) = parts[1], case let .byteBuffer(buf) = ioData {
      #expect(String(buffer: buf) == "{}")
    } else {
      Issue.record("Expected .body(.byteBuffer) as second part")
    }

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `request passthrough forwards all parts`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/api/v1")

    channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.head(head)))
    channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.end(nil)))

    for _ in 0 ..< 10 {
      try await Task.yield()
      channel.embeddedEventLoop.run()
    }

    var parts = [HTTPServerRequestPart]()
    while let part = try channel.readInbound(as: HTTPServerRequestPart.self) {
      parts.append(part)
    }

    #expect(parts.count == 2)

    if case let .head(outHead) = parts[0] {
      #expect(outHead.method == .GET)
      #expect(outHead.uri == "/api/v1")
    } else {
      Issue.record("Expected .head as first part")
    }

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `channel teardown cancels paused interception`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(name: "match all", interceptRequest: true))

    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/api")
    channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.head(head)))
    channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.end(nil)))

    for _ in 0 ..< 20 {
      try await Task.yield()
      channel.embeddedEventLoop.run()
    }
    #expect(engine.activeInterceptions.count == 1)

    channel.close(promise: nil)

    for _ in 0 ..< 20 {
      try await Task.yield()
      channel.embeddedEventLoop.run()
    }

    #expect(engine.activeInterceptions.isEmpty)

    #expect(try channel.readInbound(as: HTTPServerRequestPart.self) == nil)

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `channel teardown cancels paused interception and drops buffered pipelined request`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(name: "match all", interceptRequest: true))

    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    for uri in ["/first", "/second"] {
      let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: uri)
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.head(head)))
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.end(nil)))
    }

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }
    #expect(engine.activeInterceptions.count == 1)
    #expect(engine.activeInterceptions.first?.url == "/first")
    #expect(engine.activeInterceptions.first?.host == "example.com")

    channel.close(promise: nil)

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    #expect(engine.activeInterceptions.isEmpty)
    #expect(try channel.readInbound(as: HTTPServerRequestPart.self) == nil)

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `teardown during rule matching publishes nothing`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(name: "match all", interceptRequest: true))

    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/api")
    channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.head(head)))
    channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.end(nil)))

    channel.close(promise: nil)

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    #expect(engine.activeInterceptions.isEmpty)
    #expect(try channel.readInbound(as: HTTPServerRequestPart.self) == nil)

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `drop closes the channel without forwarding the request`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(name: "match all", interceptRequest: true))

    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPRequestHead(version: .http1_1, method: .POST, uri: "/payments")
    channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.head(head)))
    channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.end(nil)))

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }
    let interceptionId = try #require(engine.activeInterceptions.first?.id)

    engine.drop(interceptionId: interceptionId)

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    #expect(engine.activeInterceptions.isEmpty)
    #expect(try channel.readInbound(as: HTTPServerRequestPart.self) == nil)
    #expect(!channel.isActive)

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `drop closes the channel without delivering the response`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(name: "match all responses", interceptResponse: true))

    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPResponseHead(version: .http1_1, status: .ok)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.end(nil)), promise: nil)
    channel.pipeline.flush()

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }
    let interceptionId = try #require(engine.activeInterceptions.first?.id)

    engine.drop(interceptionId: interceptionId)

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    #expect(engine.activeInterceptions.isEmpty)
    #expect(try channel.readOutbound(as: HTTPServerResponsePart.self) == nil)
    #expect(!channel.isActive)

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test(arguments: [
    HeldRequest(method: .GET, headers: [("Host", "example.com"), ("accept", "*/*")]),
    HeldRequest(method: .GET, headers: [("X-Tag", "a"), ("x-tag", "b"), ("Empty", ""), ("Authorization", "Basic /w==")]),
    HeldRequest(method: .POST, headers: [("content-length", "5"), ("Content-Type", "text/plain")], body: "hello"),
    HeldRequest(method: .POST, headers: [("Transfer-Encoding", "chunked"), ("Host", "example.com")], body: "hello"),
    HeldRequest(method: .POST, headers: [("Content-Length", "0"), ("Connection", "close")]),
    HeldRequest(method: .RAW(value: "PURGE"), headers: []),
  ])
  func `an unedited request goes on exactly as it was held`(held: HeldRequest) async throws {
    let edited = try await resumed(held) { _ in }
    let original = try await resumed(held, edit: nil)
    #expect(edited == held)
    #expect(original == held)
  }

  @MainActor
  @Test
  func `an edited address changes nothing else of the request`() async throws {
    let held = HeldRequest(
      method: .GET,
      uri: "/search?q=1%2B1&flag",
      headers: [("Host", "example.com"), ("accept", "*/*")],
    )
    let sent = try await resumed(held) { $0.url = "/search?q=2&flag" }
    var expected = held
    expected.uri = "/search?q=2&flag"
    #expect(sent == expected)
  }

  @MainActor
  @Test
  func `an edited body is given its length where the held one stood`() async throws {
    let sized = HeldRequest(
      method: .POST,
      headers: [("Host", "example.com"), ("content-length", "5"), ("accept", "*/*")],
      body: "hello",
    )
    let sentSized = try await resumed(sized) { $0.body = Data("hello again".utf8) }
    #expect(sentSized == HeldRequest(
      method: .POST,
      headers: [("Host", "example.com"), ("Content-Length", "11"), ("accept", "*/*")],
      body: "hello again",
    ))

    let chunked = HeldRequest(
      method: .POST,
      headers: [("Transfer-Encoding", "chunked"), ("Host", "example.com")],
      body: "hello",
    )
    let sentChunked = try await resumed(chunked) { $0.body = nil }
    #expect(sentChunked == HeldRequest(
      method: .POST,
      headers: [("Content-Length", "0"), ("Host", "example.com")],
    ))
  }

  @MainActor
  @Test
  func `an edited length, or a method that expects a body, is framed again`() async throws {
    let sized = HeldRequest(method: .POST, headers: [("Content-Length", "5")], body: "hello")
    let sentSized = try await resumed(sized) { $0.headers = [("Content-Length", "500")] }
    #expect(sentSized == sized)

    let bare = HeldRequest(method: .GET, headers: [("Host", "example.com")])
    let sentBare = try await resumed(bare) { $0.method = "POST" }
    #expect(sentBare == HeldRequest(method: .POST, headers: [("Host", "example.com"), ("Content-Length", "0")]))
  }

  @MainActor
  @Test(arguments: [
    HeldResponse(status: .ok, headers: [("Content-Length", "1234"), ("ETag", "\"a\"")]),
    HeldResponse(status: .notModified, headers: [("etag", "\"a\"")]),
    HeldResponse(status: .ok, headers: [("Transfer-Encoding", "chunked")], body: "hello"),
    HeldResponse(
      status: .ok,
      headers: [("Transfer-Encoding", "chunked"), ("Trailer", "Digest")],
      body: "hello",
      trailers: [("Digest", "abc")],
    ),
    HeldResponse(status: .custom(code: 599, reasonPhrase: "Odd"), headers: [("content-length", "5")], body: "hello"),
  ])
  func `an unedited response goes on exactly as it was held`(held: HeldResponse) async throws {
    let edited = try await resumed(held) { _ in }
    let original = try await resumed(held, edit: nil)
    #expect(edited == held)
    #expect(original == held)
  }

  @MainActor
  @Test
  func `an edited response header leaves the length it announces, an edited body replaces it`() async throws {
    let held = HeldResponse(status: .ok, headers: [("Content-Length", "1234"), ("ETag", "a")])
    let sentHeader = try await resumed(held) { $0.headers[1].1 = "b" }
    #expect(sentHeader == HeldResponse(status: .ok, headers: [("Content-Length", "1234"), ("ETag", "b")]))

    let sentBody = try await resumed(held) { $0.body = Data("hello".utf8) }
    #expect(sentBody == HeldResponse(
      status: .ok,
      headers: [("Content-Length", "5"), ("ETag", "a")],
      body: "hello",
    ))
  }

  @MainActor
  @Test
  func `a 304 given another status no longer announces the body it goes without`() async throws {
    let held = HeldResponse(status: .notModified, headers: [("Content-Length", "1234"), ("ETag", "a")])
    let edit: (inout BreakpointInterception) -> Void = {
      $0.statusCode = 500
      $0.statusMessage = nil
    }
    let sent = try await resumed(held, answering: .GET, edit: edit)
    #expect(sent == HeldResponse(status: .internalServerError, headers: [("Content-Length", "0"), ("ETag", "a")]))

    let sentToHead = try await resumed(held, answering: .HEAD, edit: edit)
    #expect(sentToHead == HeldResponse(status: .internalServerError, headers: held.headers))
  }

  @MainActor
  @Test
  func `paused request holds back later pipelined request until resolved`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(name: "slow only", matchPattern: "*/slow*", interceptRequest: true))

    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    for uri in ["/slow", "/fast"] {
      let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: uri)
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.head(head)))
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.end(nil)))
    }

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    let interception = try #require(engine.activeInterceptions.first)
    #expect(interception.url == "/slow")
    #expect(try channel.readInbound(as: HTTPServerRequestPart.self) == nil)

    engine.resumeOriginal(interceptionId: interception.id)

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    var forwardedURIs = [String]()
    while let part = try channel.readInbound(as: HTTPServerRequestPart.self) {
      if case let .head(head) = part {
        forwardedURIs.append(head.uri)
      }
    }
    #expect(forwardedURIs == ["/slow", "/fast"])

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `pipelined responses pair with their own request context`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "all responses",
      interceptRequest: false,
      interceptResponse: true,
    ))

    let transactionTracker = TransactionTracker()
    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      transactionTracker: transactionTracker,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let transactionA = UUID()
    let transactionB = UUID()
    for (uri, headerValue, transaction) in [("/alpha", "A", transactionA), ("/beta", "B", transactionB)] {
      transactionTracker.currentTransactionId = transaction
      var headers = HTTPHeaders()
      headers.add(name: "X-Marker", value: headerValue)
      let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: uri, headers: headers)
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.head(head)))
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.end(nil)))
    }

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }
    #expect(engine.activeInterceptions.isEmpty)

    let responseHead = HTTPResponseHead(version: .http1_1, status: .ok)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.head(responseHead)), promise: nil)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.end(nil)), promise: nil)
    channel.pipeline.flush()

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    let firstResponse = try #require(engine.activeInterceptions.first)
    #expect(firstResponse.url == "/alpha")
    #expect(firstResponse.transactionId == transactionA)
    #expect(firstResponse.requestHeaders?.contains { $0.0 == "X-Marker" && $0.1 == "A" } == true)

    engine.resumeOriginal(interceptionId: firstResponse.id)
    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    channel.pipeline.write(NIOAny(HTTPServerResponsePart.head(responseHead)), promise: nil)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.end(nil)), promise: nil)
    channel.pipeline.flush()

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    let secondResponse = try #require(engine.activeInterceptions.first)
    #expect(secondResponse.url == "/beta")
    #expect(secondResponse.transactionId == transactionB)
    #expect(secondResponse.requestHeaders?.contains { $0.0 == "X-Marker" && $0.1 == "B" } == true)

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `sequential keep-alive requests forward without stalling`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(name: "match all", interceptRequest: true))

    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    for uri in ["/one", "/two"] {
      let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: uri)
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.head(head)))
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.end(nil)))

      for _ in 0 ..< 20 {
        await Task.yield()
        channel.embeddedEventLoop.run()
      }

      let interception = try #require(engine.activeInterceptions.first)
      #expect(interception.url == uri)
      engine.resumeOriginal(interceptionId: interception.id)

      for _ in 0 ..< 20 {
        await Task.yield()
        channel.embeddedEventLoop.run()
      }

      let part = try channel.readInbound(as: HTTPServerRequestPart.self)
      guard case let .head(head)? = part else {
        Issue.record("expected forwarded head for \(uri)")
        return
      }
      #expect(head.uri == uri)
      while try channel.readInbound(as: HTTPServerRequestPart.self) != nil {
      }
    }

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `paused response holds back later response until resolved`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "slow responses",
      matchPattern: "*/slow*",
      interceptRequest: false,
      interceptResponse: true,
    ))

    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    for uri in ["/slow", "/fast"] {
      let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: uri)
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.head(head)))
      channel.pipeline.fireChannelRead(NIOAny(HTTPServerRequestPart.end(nil)))
    }
    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }
    while try channel.readInbound(as: HTTPServerRequestPart.self) != nil {
    }

    for status in [HTTPResponseStatus.created, HTTPResponseStatus.accepted] {
      let head = HTTPResponseHead(version: .http1_1, status: status)
      channel.pipeline.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
      channel.pipeline.write(NIOAny(HTTPServerResponsePart.end(nil)), promise: nil)
    }
    channel.pipeline.flush()

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    let interception = try #require(engine.activeInterceptions.first)
    #expect(interception.url == "/slow")
    #expect(try channel.readOutbound(as: HTTPServerResponsePart.self) == nil)

    engine.resumeOriginal(interceptionId: interception.id)
    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    var deliveredStatuses = [UInt]()
    while let part = try channel.readOutbound(as: HTTPServerResponsePart.self) {
      if case let .head(head) = part {
        deliveredStatuses.append(head.status.code)
      }
    }
    #expect(deliveredStatuses == [201, 202])

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `teardown fails buffered response write promises`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "all responses",
      interceptRequest: false,
      interceptResponse: true,
    ))

    let handler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let head = HTTPResponseHead(version: .http1_1, status: .ok)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.end(nil)), promise: nil)
    channel.pipeline.flush()

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }
    #expect(engine.activeInterceptions.count == 1)

    let endPromise = channel.embeddedEventLoop.makePromise(of: Void.self)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
    channel.pipeline.write(NIOAny(HTTPServerResponsePart.end(nil)), promise: endPromise)
    channel.pipeline.flush()

    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }

    await confirmation("buffered response write promise fails on teardown") { confirmed in
      endPromise.futureResult.whenFailure { _ in confirmed() }
      channel.close(promise: nil)
      for _ in 0 ..< 20 {
        await Task.yield()
        channel.embeddedEventLoop.run()
      }
    }

    #expect(engine.activeInterceptions.isEmpty)
    #expect(try channel.readOutbound(as: HTTPServerResponsePart.self) == nil)

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `outbound gate advances through a downstream async handler`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "all responses",
      interceptRequest: false,
      interceptResponse: true,
    ))

    let rewriteHandler = RewriteHandler(
      rewriteEngine: RewriteEngine(),
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let bpHandler = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel()
    try channel.pipeline.syncOperations.addHandler(rewriteHandler)
    try channel.pipeline.syncOperations.addHandler(bpHandler)

    for status in [HTTPResponseStatus.created, HTTPResponseStatus.accepted] {
      let head = HTTPResponseHead(version: .http1_1, status: status)
      channel.pipeline.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
      channel.pipeline.write(NIOAny(HTTPServerResponsePart.end(nil)), promise: nil)
    }
    channel.pipeline.flush()

    func pump() async throws {
      for _ in 0 ..< 30 {
        await Task.yield()
        channel.embeddedEventLoop.run()
      }
    }

    var resolvedStatuses = [UInt]()
    for _ in 0 ..< 2 {
      try await pump()
      let interception = try #require(engine.activeInterceptions.first, "gate must advance to the next response")
      resolvedStatuses.append(interception.statusCode ?? 0)
      engine.resumeOriginal(interceptionId: interception.id)
    }
    try await pump()

    #expect(resolvedStatuses == [201, 202])

    var deliveredStatuses = [UInt]()
    while let part = try channel.readOutbound(as: HTTPServerResponsePart.self) {
      if case let .head(head) = part {
        deliveredStatuses.append(head.status.code)
      }
    }
    #expect(deliveredStatuses == [201, 202])

    _ = try? channel.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `construct full URLMITM path only`() {
    let result = BreakpointHandler.constructFullURL(host: "example.com:443", uri: "/api/v1")
    #expect(result == "example.com:443/api/v1")
  }

  @Test
  func `construct full URLHTTP proxy`() {
    let result = BreakpointHandler.constructFullURL(host: "example.com", uri: "http://example.com/api/v1")
    #expect(result == "example.com/api/v1")
  }

  @Test
  func `construct full URLHTTPS proxy`() {
    let result = BreakpointHandler.constructFullURL(host: "example.com", uri: "https://example.com/api/v1")
    #expect(result == "example.com/api/v1")
  }

  @Test
  func `construct full URL root path`() {
    let result = BreakpointHandler.constructFullURL(host: "example.com", uri: "/")
    #expect(result == "example.com/")
  }
}

struct HeldRequest: Sendable, CustomTestStringConvertible {
  var method: HTTPMethod
  var uri = "/items?page=1"
  var headers: [(String, String)]
  var body: String?

  var testDescription: String {
    "\(method.rawValue) \(uri) \(headers) \(body ?? "")"
  }
}

extension HeldRequest: Equatable {
  static func == (lhs: HeldRequest, rhs: HeldRequest) -> Bool {
    lhs.method == rhs.method && lhs.uri == rhs.uri && lhs.headers.elementsEqual(rhs.headers, by: ==)
      && lhs.body == rhs.body
  }
}

struct HeldResponse: Sendable, CustomTestStringConvertible {
  var status: HTTPResponseStatus
  var headers: [(String, String)]
  var body: String?
  var trailers: [(String, String)] = []

  var testDescription: String {
    "\(status.code) \(headers) \(body ?? "") \(trailers)"
  }
}

extension HeldResponse: Equatable {
  static func == (lhs: HeldResponse, rhs: HeldResponse) -> Bool {
    lhs.status == rhs.status && lhs.headers.elementsEqual(rhs.headers, by: ==) && lhs.body == rhs.body
      && lhs.trailers.elementsEqual(rhs.trailers, by: ==)
  }
}

extension BreakpointHandlerTests {
  @MainActor
  private func resumed(
    _ held: HeldRequest,
    edit: ((inout BreakpointInterception) -> Void)?,
  ) async throws -> HeldRequest? {
    let engine = BreakpointEngine()
    let channel = pausingChannel(engine, phase: .request)
    let head = HTTPRequestHead(
      version: .http1_1,
      method: held.method,
      uri: held.uri,
      headers: HTTPHeaders(held.headers),
    )
    channel.pipeline.fireChannelRead(HTTPServerRequestPart.head(head))
    if let body = held.body {
      channel.pipeline.fireChannelRead(HTTPServerRequestPart.body(ByteBuffer(string: body)))
    }
    channel.pipeline.fireChannelRead(HTTPServerRequestPart.end(nil))
    await pump(channel)
    try resume(engine, edit: edit)
    await pump(channel)

    var sent: HeldRequest?
    while let part = try channel.readInbound(as: HTTPServerRequestPart.self) {
      switch part {
      case let .head(head):
        sent = HeldRequest(method: head.method, uri: head.uri, headers: head.headers.map { ($0.name, $0.value) })

      case let .body(buffer):
        let received = (sent?.body ?? "") + String(buffer: buffer)
        sent?.body = received

      case .end:
        break
      }
    }
    _ = try? channel.finish(acceptAlreadyClosed: true)
    return sent
  }

  @MainActor
  private func resumed(
    _ held: HeldResponse,
    answering method: HTTPMethod = .GET,
    edit: ((inout BreakpointInterception) -> Void)?,
  ) async throws -> HeldResponse? {
    let engine = BreakpointEngine()
    let channel = pausingChannel(engine, phase: .response)
    let request = HTTPRequestHead(version: .http1_1, method: method, uri: "/items")
    channel.pipeline.fireChannelRead(HTTPServerRequestPart.head(request))
    channel.pipeline.fireChannelRead(HTTPServerRequestPart.end(nil))
    await pump(channel)
    let head = HTTPResponseHead(version: .http1_1, status: held.status, headers: HTTPHeaders(held.headers))
    channel.pipeline.write(HTTPServerResponsePart.head(head), promise: nil)
    if let body = held.body {
      channel.pipeline.write(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(string: body))), promise: nil)
    }
    let trailers = held.trailers.isEmpty ? nil : HTTPHeaders(held.trailers)
    channel.pipeline.write(HTTPServerResponsePart.end(trailers), promise: nil)
    channel.pipeline.flush()
    await pump(channel)
    try resume(engine, edit: edit)
    await pump(channel)

    var sent: HeldResponse?
    while let part = try channel.readOutbound(as: HTTPServerResponsePart.self) {
      switch part {
      case let .head(head):
        sent = HeldResponse(status: head.status, headers: head.headers.map { ($0.name, $0.value) })

      case let .body(.byteBuffer(buffer)):
        let received = (sent?.body ?? "") + String(buffer: buffer)
        sent?.body = received

      case let .end(trailers):
        sent?.trailers = (trailers ?? [:]).map { ($0.name, $0.value) }

      case .body:
        break
      }
    }
    _ = try? channel.finish(acceptAlreadyClosed: true)
    return sent
  }

  @MainActor
  private func pausingChannel(_ engine: BreakpointEngine, phase: BreakpointPhase) -> EmbeddedChannel {
    engine.isArmed = true
    engine.addRule(BreakpointRule(
      name: "Pause",
      interceptRequest: phase == .request,
      interceptResponse: phase == .response,
    ))
    return EmbeddedChannel(handler: BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    ))
  }

  @MainActor
  private func pump(_ channel: EmbeddedChannel) async {
    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }
  }

  @MainActor
  private func resume(_ engine: BreakpointEngine, edit: ((inout BreakpointInterception) -> Void)?) throws {
    var interception = try #require(engine.activeInterceptions.first)
    guard let edit else {
      engine.resumeOriginal(interceptionId: interception.id)
      return
    }
    edit(&interception)
    engine.resume(interceptionId: interception.id, modified: interception)
  }
}
