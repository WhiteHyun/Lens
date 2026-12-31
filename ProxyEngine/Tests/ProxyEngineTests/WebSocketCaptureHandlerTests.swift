import Foundation
import NIOCore
import NIOEmbedded
import NIOWebSocket
import Testing
@testable import ProxyEngine

struct WebSocketCaptureHandlerTests {
  private func makeTextFrame(_ text: String, fin: Bool = true) -> WebSocketFrame {
    var buffer = ByteBufferAllocator().buffer(capacity: text.utf8.count)
    buffer.writeString(text)
    return WebSocketFrame(fin: fin, opcode: .text, data: buffer)
  }

  private func makeBinaryFrame(_ bytes: [UInt8], fin: Bool = true) -> WebSocketFrame {
    var buffer = ByteBufferAllocator().buffer(capacity: bytes.count)
    buffer.writeBytes(bytes)
    return WebSocketFrame(fin: fin, opcode: .binary, data: buffer)
  }

  private func makeControlFrame(opcode: WebSocketOpcode, payload: [UInt8] = []) -> WebSocketFrame {
    var buffer = ByteBufferAllocator().buffer(capacity: payload.count)
    buffer.writeBytes(payload)
    return WebSocketFrame(fin: true, opcode: opcode, data: buffer)
  }

  @MainActor
  @Test
  func `text frame captured as sent direction`() async throws {
    let store = TrafficStore()
    let transactionId = UUID()

    try store.recordNewRequest(
      id: transactionId,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let handler = WebSocketCaptureHandler(
      direction: .sent,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let frame = makeTextFrame("hello")
    try channel.writeInbound(frame)

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: transactionId)
    #expect(transaction?.webSocketMessages.count == 1)
    #expect(transaction?.webSocketMessages.first?.opcode == .text)
    #expect(transaction?.webSocketMessages.first?.direction == .sent)
    #expect(try String(data: #require(transaction?.webSocketMessages.first?.payload), encoding: .utf8) == "hello")

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `binary frame captured as received direction`() async throws {
    let store = TrafficStore()
    let transactionId = UUID()

    try store.recordNewRequest(
      id: transactionId,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let handler = WebSocketCaptureHandler(
      direction: .received,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let bytes: [UInt8] = [0x01, 0x02, 0x03]
    let frame = makeBinaryFrame(bytes)
    try channel.writeInbound(frame)

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: transactionId)
    #expect(transaction?.webSocketMessages.count == 1)
    #expect(transaction?.webSocketMessages.first?.opcode == .binary)
    #expect(transaction?.webSocketMessages.first?.direction == .received)
    #expect(try [UInt8](#require(transaction?.webSocketMessages.first?.payload)) == bytes)

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `ping frame captured`() async throws {
    let store = TrafficStore()
    let transactionId = UUID()

    try store.recordNewRequest(
      id: transactionId,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let handler = WebSocketCaptureHandler(
      direction: .received,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let frame = makeControlFrame(opcode: .ping)
    try channel.writeInbound(frame)

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: transactionId)
    #expect(transaction?.webSocketMessages.first?.opcode == .ping)

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `pong frame captured`() async throws {
    let store = TrafficStore()
    let transactionId = UUID()

    try store.recordNewRequest(
      id: transactionId,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let handler = WebSocketCaptureHandler(
      direction: .sent,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let frame = makeControlFrame(opcode: .pong)
    try channel.writeInbound(frame)

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: transactionId)
    #expect(transaction?.webSocketMessages.first?.opcode == .pong)

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `close frame captured`() async throws {
    let store = TrafficStore()
    let transactionId = UUID()

    try store.recordNewRequest(
      id: transactionId,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let handler = WebSocketCaptureHandler(
      direction: .received,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let frame = makeControlFrame(opcode: .connectionClose, payload: [0x03, 0xE8])
    try channel.writeInbound(frame)

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: transactionId)
    #expect(transaction?.webSocketMessages.first?.opcode == .close)

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `frame passes through to next handler`() async throws {
    let store = TrafficStore()
    let transactionId = UUID()

    try store.recordNewRequest(
      id: transactionId,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let handler = WebSocketCaptureHandler(
      direction: .sent,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let frame = makeTextFrame("passthrough")
    try channel.writeInbound(frame)

    let received = try channel.readInbound(as: WebSocketFrame.self)
    #expect(received != nil)
    #expect(received?.opcode == .text)

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `payload data matches input`() async throws {
    let store = TrafficStore()
    let transactionId = UUID()

    try store.recordNewRequest(
      id: transactionId,
      method: "GET",
      url: #require(URL(string: "https://example.com/ws")),
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await Task.sleep(for: .milliseconds(100))

    let handler = WebSocketCaptureHandler(
      direction: .received,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let payload = "안녕하세요 WebSocket! 🚀"
    let frame = makeTextFrame(payload)
    try channel.writeInbound(frame)

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: transactionId)
    let recordedPayload = try String(data: #require(transaction?.webSocketMessages.first?.payload), encoding: .utf8)
    #expect(recordedPayload == payload)

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `nil transaction id skips recording`() async throws {
    let store = TrafficStore()

    let handler = WebSocketCaptureHandler(
      direction: .sent,
      transactionId: nil,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    let frame = makeTextFrame("ignored")
    try channel.writeInbound(frame)

    try await Task.sleep(for: .milliseconds(100))

    let received = try channel.readInbound(as: WebSocketFrame.self)
    #expect(received != nil)

    try channel.finish(acceptAlreadyClosed: true)
  }
}
