import Foundation
import Testing
@testable import ProxyEngine

struct WebSocketMessageTests {
  @Test
  func `init sets all properties`() {
    let id = UUID()
    let timestamp = Date(timeIntervalSince1970: 1000)
    let payload = Data("hello".utf8)

    let message = WebSocketMessage(
      id: id,
      timestamp: timestamp,
      direction: .sent,
      opcode: .text,
      payload: payload,
    )

    #expect(message.id == id)
    #expect(message.timestamp == timestamp)
    #expect(message.direction == .sent)
    #expect(message.opcode == .text)
    #expect(message.payload == payload)
  }

  @Test
  func `init default id and timestamp`() {
    let message = WebSocketMessage(
      direction: .received,
      opcode: .binary,
      payload: Data([0x01, 0x02]),
    )

    #expect(message.direction == .received)
    #expect(message.opcode == .binary)
    #expect(message.payload == Data([0x01, 0x02]))
  }

  @Test
  func `direction sent raw value`() {
    #expect(WebSocketMessage.Direction.sent.rawValue == "sent")
  }

  @Test
  func `direction received raw value`() {
    #expect(WebSocketMessage.Direction.received.rawValue == "received")
  }

  @Test
  func `opcode text raw value`() {
    #expect(WebSocketMessage.Opcode.text.rawValue == "text")
  }

  @Test
  func `opcode binary raw value`() {
    #expect(WebSocketMessage.Opcode.binary.rawValue == "binary")
  }

  @Test
  func `opcode ping raw value`() {
    #expect(WebSocketMessage.Opcode.ping.rawValue == "ping")
  }

  @Test
  func `opcode pong raw value`() {
    #expect(WebSocketMessage.Opcode.pong.rawValue == "pong")
  }

  @Test
  func `opcode close raw value`() {
    #expect(WebSocketMessage.Opcode.close.rawValue == "close")
  }

  @Test
  func `opcode continuation raw value`() {
    #expect(WebSocketMessage.Opcode.continuation.rawValue == "continuation")
  }

  @Test
  func `empty payload`() {
    let message = WebSocketMessage(
      direction: .sent,
      opcode: .text,
      payload: Data(),
    )
    #expect(message.payload.isEmpty)
  }

  @Test
  func `text payload`() {
    let text = "Hello, WebSocket!"
    let message = WebSocketMessage(
      direction: .sent,
      opcode: .text,
      payload: Data(text.utf8),
    )
    #expect(String(data: message.payload, encoding: .utf8) == text)
  }

  @Test
  func `binary payload`() {
    let bytes: [UInt8] = [0x00, 0xFF, 0x42, 0x13, 0x37]
    let message = WebSocketMessage(
      direction: .received,
      opcode: .binary,
      payload: Data(bytes),
    )
    #expect(message.payload.count == 5)
    #expect([UInt8](message.payload) == bytes)
  }
}
