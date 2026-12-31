import Foundation
import NIOCore
import NIOEmbedded
import NIOHTTP1
import NIOSSL
import NIOTLS
import Synchronization
import Testing
@testable import ProxyEngine

struct DeferredUpstreamRelayHandlerTests {
  @MainActor
  @Test
  func `only client handshake failures count toward listener TLS failures`() throws {
    let store = TrafficStore()
    store.beginListenerActivity()
    for error: any Error in [NIOSSLError.handshakeFailed(.zeroReturn), ChannelError.ioOnClosedChannel] {
      let relay = DeferredUpstreamRelayHandler(
        connectUpstream: { $0.eventLoop.makeFailedFuture(TestError()) },
        trafficStore: store,
        logger: .init(label: "test"),
      )
      let channel = EmbeddedChannel(handler: relay)
      try activate(channel)
      channel.pipeline.fireErrorCaught(error)
      channel.embeddedEventLoop.run()
      _ = try? channel.finish()
    }
    #expect(store.endListenerActivity()?.clientTLSFailures == 1)
  }

  @Test
  func `origin connector completes only after TLS handshake`() throws {
    let channel = EmbeddedChannel()
    let handler = OriginTLSHandshakeCompletionHandler(eventLoop: channel.eventLoop)
    let completed = Mutex(false)
    handler.handshakeFuture.whenSuccess { completed.withLock { $0 = true } }
    try channel.pipeline.syncOperations.addHandler(handler)
    try activate(channel)

    channel.embeddedEventLoop.run()
    #expect(completed.withLock { $0 } == false)

    channel.pipeline.fireUserInboundEventTriggered(TLSUserEvent.handshakeCompleted(negotiatedProtocol: nil))
    channel.embeddedEventLoop.run()

    #expect(completed.withLock { $0 })
    try handler.handshakeFuture.wait()
    _ = try channel.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `origin connector fails when channel closes before TLS handshake`() throws {
    let channel = EmbeddedChannel()
    let handler = OriginTLSHandshakeCompletionHandler(eventLoop: channel.eventLoop)
    let failed = Mutex(false)
    handler.handshakeFuture.whenFailure { _ in failed.withLock { $0 = true } }
    try channel.pipeline.syncOperations.addHandler(handler)
    try activate(channel)

    channel.close(promise: nil)
    channel.embeddedEventLoop.run()

    #expect(failed.withLock { $0 })
    #expect(throws: (any Error).self) {
      try handler.handshakeFuture.wait()
    }
    _ = try channel.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `origin connector times out a stalled TLS handshake`() throws {
    let channel = EmbeddedChannel()
    let handler = OriginTLSHandshakeCompletionHandler(
      eventLoop: channel.eventLoop,
      timeout: .milliseconds(100),
    )
    let failed = Mutex(false)
    handler.handshakeFuture.whenFailure { _ in failed.withLock { $0 = true } }
    try channel.pipeline.syncOperations.addHandler(handler)
    try activate(channel)

    channel.embeddedEventLoop.advanceTime(by: .milliseconds(99))
    #expect(failed.withLock { $0 } == false)

    channel.embeddedEventLoop.advanceTime(by: .milliseconds(1))
    #expect(failed.withLock { $0 })
    #expect(channel.isActive == false)
    #expect(throws: (any Error).self) {
      try handler.handshakeFuture.wait()
    }
    _ = try channel.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `connection starts on first released request and buffers until ready`() throws {
    let upstream = EmbeddedChannel()
    var connectCount = 0
    var connectPromise: EventLoopPromise<Channel>?
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        connectCount += 1
        let promise = clientChannel.eventLoop.makePromise(of: Channel.self)
        connectPromise = promise
        return promise.futureResult
      },
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client, upstream)

    #expect(connectCount == 0)
    _ = try client.writeInbound(requestHead(uri: "/deferred"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))

    #expect(connectCount == 1)
    #expect(try upstream.readOutbound(as: HTTPClientRequestPart.self) == nil)

    try #require(connectPromise).succeed(upstream)
    drain(client: client, upstream: upstream)

    let parts = try readRequestParts(from: upstream)
    #expect(parts.count == 2)
    #expect(parts.first?.head?.uri == "/deferred")
    #expect(parts.last?.isEnd == true)

    try finish(client: client, upstream: upstream)
  }

  @Test
  func `one connection drains pipelined requests in wire order`() throws {
    let upstream = EmbeddedChannel()
    var connectCount = 0
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        connectCount += 1
        return clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client, upstream)

    for uri in ["/one", "/two"] {
      _ = try client.writeInbound(requestHead(uri: uri))
      _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    }
    drain(client: client, upstream: upstream)

    #expect(connectCount == 1)
    let parts = try readRequestParts(from: upstream)
    #expect(parts.compactMap(\.head?.uri) == ["/one", "/two"])
    #expect(parts.filter(\.isEnd).count == 2)

    try finish(client: client, upstream: upstream)
  }

  @Test
  func `absolute request target becomes origin form`() throws {
    let upstream = EmbeddedChannel()
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client, upstream)

    _ = try client.writeInbound(requestHead(uri: "https://example.com/search?q=lens"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    drain(client: client, upstream: upstream)

    let parts = try readRequestParts(from: upstream)
    #expect(parts.first?.head?.uri == "/search?q=lens")

    try finish(client: client, upstream: upstream)
  }

  @Test
  @MainActor
  func `in an HTTPS tunnel a request sent elsewhere gets its own upstream and the next one returns`() throws {
    let upstreams = [EmbeddedChannel(), EmbeddedChannel(), EmbeddedChannel()]
    var connectedFor = [String?]()
    let relay = DeferredUpstreamRelayHandler(
      connectUpstreamForRequest: { clientChannel, _, head in
        defer { connectedFor.append(head?.uri) }
        return clientChannel.eventLoop.makeSucceededFuture(upstreams[connectedFor.count])
      },
      transactionTracker: TransactionTracker(),
      trafficStore: TrafficStore(),
      routesByAuthority: true,
      defaultAuthority: "https://api.example.com",
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate([client] + upstreams)

    for (uri, upstream) in zip(["/one", "http://localhost:8080/two", "/three"], upstreams) {
      _ = try client.writeInbound(requestHead(uri: uri))
      _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
      drain(client: client, upstream: upstream)
      relay.upstreamResponseCompleted(on: upstream)
    }

    #expect(connectedFor == ["/one", "http://localhost:8080/two", "/three"])
    #expect(try readRequestParts(from: upstreams[1]).first?.head?.uri == "/two")

    _ = try client.finish(acceptAlreadyClosed: true)
    for upstream in upstreams {
      upstream.embeddedEventLoop.run()
      _ = try upstream.finish(acceptAlreadyClosed: true)
    }
  }

  @Test
  func `an authority spells out its default port`() {
    #expect(DeferredUpstreamRelayHandler.authority(of: "https://API.example.com/a") == "https://api.example.com:443")
    #expect(DeferredUpstreamRelayHandler.authority(of: "http://localhost:8080/a") == "http://localhost:8080")
    #expect(DeferredUpstreamRelayHandler.authority(of: "/relative") == nil)
  }

  @Test
  func `idle upstream termination permits the next request to reconnect`() throws {
    let firstUpstream = EmbeddedChannel()
    let secondUpstream = EmbeddedChannel()
    let upstreams: [Channel] = [firstUpstream, secondUpstream]
    var connectCount = 0
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        defer { connectCount += 1 }
        return clientChannel.eventLoop.makeSucceededFuture(upstreams[connectCount])
      },
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client, firstUpstream, secondUpstream)

    _ = try client.writeInbound(requestHead(uri: "/first"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    drain(client: client, upstream: firstUpstream)
    #expect(connectCount == 1)
    #expect(try readRequestParts(from: firstUpstream).first?.head?.uri == "/first")

    relay.upstreamResponseCompleted(on: firstUpstream)
    #expect(relay.upstreamChannelTerminated(firstUpstream) == false)

    _ = try client.writeInbound(requestHead(uri: "/second"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    drain(client: client, upstream: secondUpstream)
    #expect(connectCount == 2)
    #expect(try readRequestParts(from: secondUpstream).first?.head?.uri == "/second")

    _ = try client.finish(acceptAlreadyClosed: true)
    _ = try firstUpstream.finish(acceptAlreadyClosed: true)
    secondUpstream.embeddedEventLoop.run()
    _ = try secondUpstream.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `upstream termination with an outstanding response is fatal`() throws {
    let upstream = EmbeddedChannel()
    var connectCount = 0
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        connectCount += 1
        return clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client, upstream)

    _ = try client.writeInbound(requestHead(uri: "/interrupted"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    drain(client: client, upstream: upstream)

    #expect(relay.upstreamChannelTerminated(upstream))

    _ = try client.writeInbound(requestHead(uri: "/must-not-retry"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    drain(client: client, upstream: upstream)
    #expect(connectCount == 1)

    _ = try client.finish(acceptAlreadyClosed: true)
    _ = try upstream.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `origin connection failure marks every buffered capture failed`() async throws {
    let trafficStore = TrafficStore()
    let transactionTracker = TransactionTracker()
    let transactionIds = [UUID(), UUID()]
    for (index, transactionId) in transactionIds.enumerated() {
      try trafficStore.recordNewRequest(
        id: transactionId,
        method: "POST",
        url: #require(URL(string: "https://example.com/deferred/\(index)")),
        host: "example.com",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
      )
    }
    for _ in 0 ..< 20 {
      await Task.yield()
    }

    var connectPromise: EventLoopPromise<Channel>?
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        let promise = clientChannel.eventLoop.makePromise(of: Channel.self)
        connectPromise = promise
        return promise.futureResult
      },
      transactionTracker: transactionTracker,
      trafficStore: trafficStore,
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client)

    for (index, transactionId) in transactionIds.enumerated() {
      transactionTracker.enqueueRelayedRequest(transactionId)
      _ = try client.writeInbound(requestHead(uri: "/deferred/\(index)"))
      _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    }
    try #require(connectPromise).fail(IOError(errnoCode: ECONNREFUSED, reason: "connect"))
    await pump(client)

    for transactionId in transactionIds {
      let transaction = try #require(trafficStore.transaction(byId: transactionId))
      #expect(transaction.connectionState == .failed)
      #expect(transaction.completionTime != nil)
      #expect(transaction.failureReason == .connectionRefused)
    }

    _ = try client.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `client teardown while connecting marks buffered capture failed`() async throws {
    let trafficStore = TrafficStore()
    let transactionTracker = TransactionTracker()
    let transactionId = UUID()
    try trafficStore.recordNewRequest(
      id: transactionId,
      method: "POST",
      url: #require(URL(string: "https://example.com/disconnected")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    for _ in 0 ..< 20 {
      await Task.yield()
    }

    var connectPromise: EventLoopPromise<Channel>?
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        let promise = clientChannel.eventLoop.makePromise(of: Channel.self)
        connectPromise = promise
        return promise.futureResult
      },
      transactionTracker: transactionTracker,
      trafficStore: trafficStore,
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client)

    transactionTracker.enqueueRelayedRequest(transactionId)
    _ = try client.writeInbound(requestHead(uri: "/disconnected"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    client.close(promise: nil)
    await pump(client)

    let transaction = try #require(trafficStore.transaction(byId: transactionId))
    #expect(transaction.connectionState == .failed)
    #expect(transaction.completionTime != nil)
    #expect(transaction.failureReason == .clientClosed)

    try #require(connectPromise).fail(TestError())
    client.embeddedEventLoop.run()
    _ = try client.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `upstream termination marks every in flight capture failed`() async throws {
    let trafficStore = TrafficStore()
    let transactionTracker = TransactionTracker()
    let transactionIds = [UUID(), UUID()]
    for (index, transactionId) in transactionIds.enumerated() {
      try trafficStore.recordNewRequest(
        id: transactionId,
        method: "GET",
        url: #require(URL(string: "https://example.com/interrupted/\(index)")),
        host: "example.com",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
      )
    }
    for _ in 0 ..< 20 {
      await Task.yield()
    }

    let upstream = EmbeddedChannel()
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      transactionTracker: transactionTracker,
      trafficStore: trafficStore,
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client, upstream)

    for (index, transactionId) in transactionIds.enumerated() {
      transactionTracker.enqueueRelayedRequest(transactionId)
      _ = try client.writeInbound(requestHead(uri: "/interrupted/\(index)"))
      _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    }
    drain(client: client, upstream: upstream)

    #expect(relay.upstreamChannelTerminated(upstream))
    await pump(client)

    for transactionId in transactionIds {
      let transaction = try #require(trafficStore.transaction(byId: transactionId))
      #expect(transaction.connectionState == .failed)
      #expect(transaction.completionTime != nil)
      #expect(transaction.failureReason == .serverClosed)
    }

    try finish(client: client, upstream: upstream)
  }

  @MainActor
  @Test
  func `pipelined responses pair with relayed request FIFO`() async throws {
    let trafficStore = TrafficStore()
    let transactionTracker = TransactionTracker()
    let transactionIds = [UUID(), UUID()]
    for (index, transactionId) in transactionIds.enumerated() {
      try trafficStore.recordNewRequest(
        id: transactionId,
        method: "GET",
        url: #require(URL(string: "https://example.com/pipelined/\(index)")),
        host: "example.com",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
      )
    }
    for _ in 0 ..< 20 {
      await Task.yield()
    }

    let lifecycle = DeferredUpstreamRelayLifecycle()
    let upstream = EmbeddedChannel()
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      transactionTracker: transactionTracker,
      trafficStore: trafficStore,
      logger: .init(label: "test"),
    )
    lifecycle.relay = relay
    let client = EmbeddedChannel(handler: relay)
    let responseCapture = ResponseCaptureHandler(
      trafficStore: trafficStore,
      transactionIdProvider: { transactionTracker.currentTransactionId },
      transactionTracker: transactionTracker,
      logger: .init(label: "test"),
    )
    let serverRelay = ServerRelayHandler(
      clientChannel: client,
      transactionTracker: transactionTracker,
      trafficStore: trafficStore,
      upstreamLifecycle: lifecycle,
      logger: .init(label: "test"),
    )
    try upstream.pipeline.syncOperations.addHandlers([responseCapture, serverRelay])
    try activate(client, upstream)

    for (index, transactionId) in transactionIds.enumerated() {
      transactionTracker.currentTransactionId = transactionId
      transactionTracker.enqueueRelayedRequest(transactionId)
      _ = try client.writeInbound(requestHead(uri: "/pipelined/\(index)"))
      _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    }
    drain(client: client, upstream: upstream)

    for status in [HTTPResponseStatus.created, .accepted] {
      _ = try upstream.writeInbound(HTTPClientResponsePart.head(.init(version: .http1_1, status: status)))
      _ = try upstream.writeInbound(HTTPClientResponsePart.end(nil))
    }
    drain(client: client, upstream: upstream)
    await pump(client)

    #expect(trafficStore.transaction(byId: transactionIds[0])?.statusCode == 201)
    #expect(trafficStore.transaction(byId: transactionIds[1])?.statusCode == 202)

    try finish(client: client, upstream: upstream)
  }

  @MainActor
  @Test
  func `server relay keeps client tunnel active after idle upstream close`() throws {
    let lifecycle = DeferredUpstreamRelayLifecycle()
    let upstream = EmbeddedChannel()
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      logger: .init(label: "test"),
    )
    lifecycle.relay = relay
    let client = EmbeddedChannel(handler: relay)
    let serverRelay = ServerRelayHandler(
      clientChannel: client,
      transactionTracker: TransactionTracker(),
      trafficStore: TrafficStore(),
      upstreamLifecycle: lifecycle,
      logger: .init(label: "test"),
    )
    try upstream.pipeline.syncOperations.addHandler(serverRelay)
    try activate(client, upstream)

    _ = try client.writeInbound(requestHead(uri: "/complete"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    drain(client: client, upstream: upstream)

    _ = try upstream.writeInbound(HTTPClientResponsePart.head(.init(version: .http1_1, status: .ok)))
    _ = try upstream.writeInbound(HTTPClientResponsePart.end(nil))
    drain(client: client, upstream: upstream)
    upstream.close(promise: nil)
    drain(client: client, upstream: upstream)

    #expect(client.isActive)

    _ = try client.finish(acceptAlreadyClosed: true)
    _ = try upstream.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `EOF delimited response closes client after forwarding its end`() throws {
    let lifecycle = DeferredUpstreamRelayLifecycle()
    let upstream = EmbeddedChannel()
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      logger: .init(label: "test"),
    )
    lifecycle.relay = relay
    let client = EmbeddedChannel(handler: relay)
    let serverRelay = ServerRelayHandler(
      clientChannel: client,
      transactionTracker: TransactionTracker(),
      trafficStore: TrafficStore(),
      upstreamLifecycle: lifecycle,
      logger: .init(label: "test"),
    )
    try upstream.pipeline.syncOperations.addHandlers([
      HTTPRequestEncoder(),
      ByteToMessageHandler(HTTPResponseDecoder(leftOverBytesStrategy: .dropBytes)),
      serverRelay,
    ])
    try activate(client, upstream)

    _ = try client.writeInbound(requestHead(uri: "/close-delimited"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    drain(client: client, upstream: upstream)
    while try upstream.readOutbound(as: ByteBuffer.self) != nil {
    }

    var responseBytes = upstream.allocator.buffer(capacity: 64)
    responseBytes.writeString("HTTP/1.1 200 OK\r\n\r\nhello")
    _ = try upstream.writeInbound(responseBytes)
    drain(client: client, upstream: upstream)
    #expect(client.isActive)

    upstream.close(promise: nil)
    drain(client: client, upstream: upstream)

    #expect(client.isActive == false)
    var responseParts = [HTTPServerResponsePart]()
    while let part = try client.readOutbound(as: HTTPServerResponsePart.self) {
      responseParts.append(part)
    }
    #expect(responseParts.last?.isEnd == true)

    _ = try client.finish(acceptAlreadyClosed: true)
    _ = try upstream.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `informational response does not make an interrupted request recoverable`() throws {
    let lifecycle = DeferredUpstreamRelayLifecycle()
    let upstream = EmbeddedChannel()
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      logger: .init(label: "test"),
    )
    lifecycle.relay = relay
    let client = EmbeddedChannel(handler: relay)
    let serverRelay = ServerRelayHandler(
      clientChannel: client,
      transactionTracker: TransactionTracker(),
      trafficStore: TrafficStore(),
      upstreamLifecycle: lifecycle,
      logger: .init(label: "test"),
    )
    try upstream.pipeline.syncOperations.addHandler(serverRelay)
    try activate(client, upstream)

    _ = try client.writeInbound(requestHead(uri: "/interrupted"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    drain(client: client, upstream: upstream)

    _ = try upstream.writeInbound(HTTPClientResponsePart.head(.init(version: .http1_1, status: .continue)))
    _ = try upstream.writeInbound(HTTPClientResponsePart.end(nil))
    drain(client: client, upstream: upstream)
    upstream.close(promise: nil)
    drain(client: client, upstream: upstream)

    #expect(client.isActive == false)

    _ = try client.finish(acceptAlreadyClosed: true)
    _ = try upstream.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `client teardown before connection completion closes late upstream`() throws {
    let upstream = EmbeddedChannel()
    var connectPromise: EventLoopPromise<Channel>?
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        let promise = clientChannel.eventLoop.makePromise(of: Channel.self)
        connectPromise = promise
        return promise.futureResult
      },
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client, upstream)

    _ = try client.writeInbound(requestHead(uri: "/cancelled"))
    client.close(promise: nil)
    client.embeddedEventLoop.run()

    try #require(connectPromise).succeed(upstream)
    client.embeddedEventLoop.run()
    upstream.embeddedEventLoop.run()

    #expect(throws: Never.self) { try upstream.closeFuture.wait() }
    #expect(try upstream.readOutbound(as: HTTPClientRequestPart.self) == nil)

    _ = try? client.finish(acceptAlreadyClosed: true)
    _ = try? upstream.finish(acceptAlreadyClosed: true)
  }

  @Test
  func `client teardown while origin setup is pending closes registered origin`() throws {
    let upstream = EmbeddedChannel()
    var connectPromise: EventLoopPromise<Channel>?
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel, connectionAttempt in
        #expect(connectionAttempt.register(upstream))
        let promise = clientChannel.eventLoop.makePromise(of: Channel.self)
        connectPromise = promise
        return promise.futureResult
      },
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client, upstream)

    _ = try client.writeInbound(requestHead(uri: "/tls-pending"))
    client.close(promise: nil)
    drain(client: client, upstream: upstream)

    #expect(throws: Never.self) { try upstream.closeFuture.wait() }

    try #require(connectPromise).fail(TestError())
    client.embeddedEventLoop.run()
    _ = try? client.finish(acceptAlreadyClosed: true)
    _ = try? upstream.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `request breakpoint does not connect until resume`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(name: "pause", interceptRequest: true))

    let upstream = EmbeddedChannel()
    var connectCount = 0
    let breakpoint = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        connectCount += 1
        return clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel()
    try client.pipeline.syncOperations.addHandlers([breakpoint, relay])
    try activate(client, upstream)

    _ = try client.writeInbound(requestHead(uri: "/paused"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    await pump(client)

    #expect(engine.activeInterceptions.count == 1)
    #expect(connectCount == 0)

    let interception = try #require(engine.activeInterceptions.first)
    engine.resumeOriginal(interceptionId: interception.id)
    await pump(client)
    drain(client: client, upstream: upstream)

    #expect(connectCount == 1)
    let parts = try readRequestParts(from: upstream)
    #expect(parts.first?.head?.uri == "/paused")
    #expect(parts.last?.isEnd == true)

    try finish(client: client, upstream: upstream)
  }

  @MainActor
  @Test
  func `dropping request breakpoint never connects upstream`() async throws {
    let engine = BreakpointEngine()
    engine.isArmed = true
    engine.addRule(BreakpointRule(name: "pause", interceptRequest: true))

    var connectCount = 0
    let breakpoint = BreakpointHandler(
      breakpointEngine: engine,
      trafficStore: TrafficStore(),
      targetHost: "example.com",
      logger: .init(label: "test"),
    )
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        connectCount += 1
        return clientChannel.eventLoop.makeFailedFuture(TestError())
      },
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel()
    try client.pipeline.syncOperations.addHandlers([breakpoint, relay])
    try activate(client)

    _ = try client.writeInbound(requestHead(uri: "/dropped"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    await pump(client)

    let interception = try #require(engine.activeInterceptions.first)
    engine.drop(interceptionId: interception.id)
    await pump(client)

    #expect(connectCount == 0)
    #expect(throws: Never.self) { try client.closeFuture.wait() }

    _ = try? client.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `a client that hangs up fails the request the server still has`() async throws {
    let exchange = try await relayedExchange()
    exchange.client.close(promise: nil)
    await pump(exchange.client)

    #expect(exchange.row.connectionState == .failed)
    #expect(exchange.row.failureReason == .clientClosed)
    #expect(exchange.row.completionTime != nil)
    #expect(!exchange.upstream.isActive)
    #expect(!exchange.relay.upstreamChannelTerminated(exchange.upstream))

    try finish(client: exchange.client, upstream: exchange.upstream)
  }

  @MainActor
  @Test(arguments: [
    (NIOSSLError.uncleanShutdown, .clientClosed),
    (HTTPParserError.invalidHeaderToken, .unknown),
  ] as [(any Error, FailureReason)])
  func `an error on the client's connection fails the request the server still has`(
    error: any Error,
    reason: FailureReason,
  ) async throws {
    let exchange = try await relayedExchange()
    exchange.client.pipeline.fireErrorCaught(error)
    await pump(exchange.client)

    #expect(exchange.row.connectionState == .failed)
    #expect(exchange.row.failureReason == reason)
    #expect(!exchange.upstream.isActive)

    try finish(client: exchange.client, upstream: exchange.upstream)
  }

  @MainActor
  @Test
  func `a connection that Lens closes itself isn't put down to the client`() async throws {
    let exchange = try await relayedExchange()
    exchange.tracker.isClosedByLens = true
    exchange.client.close(promise: nil)
    await pump(exchange.client)

    #expect(exchange.row.connectionState == .failed)
    #expect(exchange.row.failureReason == .unknown)

    try finish(client: exchange.client, upstream: exchange.upstream)
  }

  @MainActor
  private func relayedExchange() async throws -> RelayedExchange {
    let trafficStore = TrafficStore()
    let tracker = TransactionTracker()
    let transactionId = UUID()
    try trafficStore.recordNewRequest(
      id: transactionId,
      method: "GET",
      url: #require(URL(string: "https://example.com/orders")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    for _ in 0 ..< 20 {
      await Task.yield()
    }

    let upstream = EmbeddedChannel()
    let relay = DeferredUpstreamRelayHandler(
      connectUpstream: { clientChannel in
        clientChannel.eventLoop.makeSucceededFuture(upstream)
      },
      transactionTracker: tracker,
      trafficStore: trafficStore,
      logger: .init(label: "test"),
    )
    let client = EmbeddedChannel(handler: relay)
    try activate(client, upstream)

    tracker.enqueueRelayedRequest(transactionId)
    _ = try client.writeInbound(requestHead(uri: "/orders"))
    _ = try client.writeInbound(HTTPServerRequestPart.end(nil))
    drain(client: client, upstream: upstream)
    #expect(try readRequestParts(from: upstream).last?.isEnd == true)

    let row = try #require(trafficStore.transaction(byId: transactionId))
    #expect(row.connectionState == .requestSent)
    return RelayedExchange(tracker: tracker, relay: relay, client: client, upstream: upstream, row: row)
  }

  private func requestHead(uri: String) -> HTTPServerRequestPart {
    .head(HTTPRequestHead(version: .http1_1, method: .GET, uri: uri))
  }

  private func readRequestParts(from channel: EmbeddedChannel) throws -> [HTTPClientRequestPart] {
    var parts = [HTTPClientRequestPart]()
    while let part = try channel.readOutbound(as: HTTPClientRequestPart.self) {
      parts.append(part)
    }
    return parts
  }

  private func finish(client: EmbeddedChannel, upstream: EmbeddedChannel) throws {
    _ = try client.finish(acceptAlreadyClosed: true)
    upstream.embeddedEventLoop.run()
    _ = try upstream.finish(acceptAlreadyClosed: true)
  }

  private func activate(_ channels: EmbeddedChannel...) throws {
    try activate(channels)
  }

  private func activate(_ channels: [EmbeddedChannel]) throws {
    for (index, channel) in channels.enumerated() {
      let address = try SocketAddress(unixDomainSocketPath: "/embedded-\(index)")
      try channel.connect(to: address).wait()
    }
  }

  private func drain(client: EmbeddedChannel, upstream: EmbeddedChannel) {
    for _ in 0 ..< 20 {
      client.embeddedEventLoop.run()
      upstream.embeddedEventLoop.run()
    }
  }

  @MainActor
  private func pump(_ channel: EmbeddedChannel) async {
    for _ in 0 ..< 20 {
      await Task.yield()
      channel.embeddedEventLoop.run()
    }
  }
}

private struct RelayedExchange {
  let tracker: TransactionTracker
  let relay: DeferredUpstreamRelayHandler
  let client: EmbeddedChannel
  let upstream: EmbeddedChannel
  let row: HttpTransaction
}

private struct TestError: Error {
}

extension HTTPClientRequestPart {
  fileprivate var head: HTTPRequestHead? {
    if case let .head(head) = self {
      return head
    }
    return nil
  }

  fileprivate var isEnd: Bool {
    if case .end = self {
      return true
    }
    return false
  }
}

extension HTTPServerResponsePart {
  fileprivate var isEnd: Bool {
    if case .end = self {
      return true
    }
    return false
  }
}
