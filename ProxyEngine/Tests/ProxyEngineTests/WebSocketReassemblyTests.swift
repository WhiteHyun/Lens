import Foundation
import NIOCore
import NIOEmbedded
import NIOWebSocket
import Testing
@testable import ProxyEngine

struct WebSocketReassemblyTests {
  private func makeTextFrame(_ text: String, fin: Bool = true) -> WebSocketFrame {
    var buffer = ByteBufferAllocator().buffer(capacity: text.utf8.count)
    buffer.writeString(text)
    return WebSocketFrame(fin: fin, opcode: .text, data: buffer)
  }

  private func makeContinuationFrame(_ text: String, fin: Bool = false) -> WebSocketFrame {
    var buffer = ByteBufferAllocator().buffer(capacity: text.utf8.count)
    buffer.writeString(text)
    return WebSocketFrame(fin: fin, opcode: .continuation, data: buffer)
  }

  private func makeBinaryFrame(_ bytes: [UInt8], fin: Bool = true) -> WebSocketFrame {
    var buffer = ByteBufferAllocator().buffer(capacity: bytes.count)
    buffer.writeBytes(bytes)
    return WebSocketFrame(fin: fin, opcode: .binary, data: buffer)
  }

  private func makeBinaryContinuationFrame(_ bytes: [UInt8], fin: Bool = false) -> WebSocketFrame {
    var buffer = ByteBufferAllocator().buffer(capacity: bytes.count)
    buffer.writeBytes(bytes)
    return WebSocketFrame(fin: fin, opcode: .continuation, data: buffer)
  }

  @MainActor
  private func makeTransaction(store: TrafficStore) async throws -> UUID {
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
    return transactionId
  }

  @MainActor
  @Test
  func `Single frame with fin=true records one message`() async throws {
    let store = TrafficStore()
    let transactionId = try await makeTransaction(store: store)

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

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `Fragmented text frames produce assembled message`() async throws {
    let store = TrafficStore()
    let transactionId = try await makeTransaction(store: store)

    let handler = WebSocketCaptureHandler(
      direction: .received,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    try channel.writeInbound(makeTextFrame("hel", fin: false))
    try channel.writeInbound(makeContinuationFrame("lo "))
    try channel.writeInbound(makeContinuationFrame("world", fin: true))

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: transactionId)
    let messages = transaction?.webSocketMessages ?? []

    #expect(messages.count == 4)

    let assembled = messages.last
    #expect(assembled?.opcode == .text)
    #expect(try String(data: #require(assembled?.payload), encoding: .utf8) == "hello world")

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `Fragmented binary frames produce assembled message`() async throws {
    let store = TrafficStore()
    let transactionId = try await makeTransaction(store: store)

    let handler = WebSocketCaptureHandler(
      direction: .sent,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    try channel.writeInbound(makeBinaryFrame([0x01, 0x02], fin: false))
    try channel.writeInbound(makeBinaryContinuationFrame([0x03, 0x04], fin: true))

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: transactionId)
    let messages = transaction?.webSocketMessages ?? []

    #expect(messages.count == 3)

    let assembled = messages.last
    #expect(assembled?.opcode == .binary)
    #expect(try [UInt8](#require(assembled?.payload)) == [0x01, 0x02, 0x03, 0x04])

    try channel.finish(acceptAlreadyClosed: true)
  }

  @MainActor
  @Test
  func `Buffer resets after assembly allowing new fragmented sequence`() async throws {
    let store = TrafficStore()
    let transactionId = try await makeTransaction(store: store)

    let handler = WebSocketCaptureHandler(
      direction: .received,
      transactionId: transactionId,
      trafficStore: store,
      logger: .init(label: "test"),
    )
    let channel = EmbeddedChannel(handler: handler)

    try channel.writeInbound(makeTextFrame("AB", fin: false))
    try channel.writeInbound(makeContinuationFrame("CD", fin: true))

    try channel.writeInbound(makeTextFrame("EF", fin: false))
    try channel.writeInbound(makeContinuationFrame("GH", fin: true))

    try await Task.sleep(for: .milliseconds(100))

    let transaction = store.transaction(byId: transactionId)
    let messages = transaction?.webSocketMessages ?? []

    #expect(messages.count == 6)

    let firstAssembled = messages[2]
    #expect(try String(data: #require(firstAssembled.payload), encoding: .utf8) == "ABCD")

    let secondAssembled = messages[5]
    #expect(try String(data: #require(secondAssembled.payload), encoding: .utf8) == "EFGH")

    try channel.finish(acceptAlreadyClosed: true)
  }
}
