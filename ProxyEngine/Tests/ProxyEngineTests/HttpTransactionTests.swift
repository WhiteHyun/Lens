import Foundation
import Testing
@testable import ProxyEngine

struct HttpTransactionTests {
  @Test
  func `init sets correct defaults`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )

    #expect(transaction.connectionState == .requestSent)
    #expect(transaction.contentType == .unknown)
    #expect(transaction.statusCode == nil)
    #expect(transaction.responseHeaders == nil)
    #expect(transaction.responseBody == nil)
    #expect(transaction.completionTime == nil)
    #expect(!transaction.isBreakpointed)
    #expect(transaction.breakpointPhase == nil)
  }

  @Test
  func `duration returns nil when no completion time`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )

    #expect(transaction.duration == nil)
  }

  @Test
  func `duration returns correct interval`() throws {
    let startTime = Date(timeIntervalSince1970: 1000)
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      startTime: startTime,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )

    transaction.completionTime = Date(timeIntervalSince1970: 1005)
    let duration1 = try #require(transaction.duration)
    #expect(abs(duration1 - 5.0) < 0.001)

    transaction.completionTime = Date(timeIntervalSince1970: 1000.5)
    let duration2 = try #require(transaction.duration)
    #expect(abs(duration2 - 0.5) < 0.001)
  }

  @Test
  func `content type JSON`() {
    let ct = ContentType(from: "application/json; charset=utf-8")
    #expect(ct == .json)
  }

  @Test
  func `content type JSON suffix`() {
    let ct = ContentType(from: "application/problem+json")
    #expect(ct == .json)
  }

  @Test
  func `content type XML text`() {
    let ct = ContentType(from: "text/xml")
    #expect(ct == .xml)
  }

  @Test
  func `content type XML application`() {
    let ct = ContentType(from: "application/xml; charset=utf-8")
    #expect(ct == .xml)
  }

  @Test
  func `content type HTML`() {
    let ct = ContentType(from: "text/html; charset=utf-8")
    #expect(ct == .html)
  }

  @Test
  func `content type text subtype falls back to plain text`() {
    let ct = ContentType(from: "text/css")
    #expect(ct == .plainText)
  }

  @Test
  func `content type XML suffix`() {
    let ct = ContentType(from: "application/soap+xml")
    #expect(ct == .xml)
  }

  @Test
  func `content type image PNG`() {
    let ct = ContentType(from: "image/png")
    #expect(ct == .image("png"))
  }

  @Test
  func `content type image JPEG`() {
    let ct = ContentType(from: "image/jpeg; quality=80")
    #expect(ct == .image("jpeg"))
  }

  @Test
  func `content type form URL encoded`() {
    let ct = ContentType(from: "application/x-www-form-urlencoded")
    #expect(ct == .formUrlEncoded)
  }

  @Test
  func `content type multipart`() {
    let ct = ContentType(from: "multipart/form-data; boundary=----WebKitFormBoundary")
    #expect(ct == .multipartFormData)
  }

  @Test
  func `content type plain text`() {
    let ct = ContentType(from: "text/plain")
    #expect(ct == .plainText)
  }

  @Test
  func `content type textual application type`() {
    let ct = ContentType(from: "application/javascript")
    #expect(ct == .plainText)
  }

  @Test
  func `content type octet stream is binary`() {
    let ct = ContentType(from: "application/octet-stream")
    #expect(ct == .binary)
  }

  @Test
  func `content type nil header`() {
    let ct = ContentType(from: nil)
    #expect(ct == .unknown)
  }

  @Test
  func `content type matches same type`() {
    #expect(ContentType.json.matches(.json))
    #expect(ContentType.xml.matches(.xml))
    #expect(ContentType.html.matches(.html))
    #expect(ContentType.plainText.matches(.plainText))
    #expect(ContentType.binary.matches(.binary))
    #expect(ContentType.unknown.matches(.unknown))
    #expect(ContentType.formUrlEncoded.matches(.formUrlEncoded))
    #expect(ContentType.multipartFormData.matches(.multipartFormData))
  }

  @Test
  func `content type matches different type returns false`() {
    #expect(!ContentType.json.matches(.xml))
    #expect(!ContentType.html.matches(.json))
    #expect(!ContentType.plainText.matches(.binary))
  }

  @Test
  func `content type matches image ignores subtype`() {
    #expect(ContentType.image("png").matches(.image("jpeg")))
    #expect(ContentType.image("png").matches(.image("")))
    #expect(ContentType.image("gif").matches(.image("webp")))
  }

  @Test
  func `content type display name`() {
    #expect(ContentType.json.displayName == "JSON")
    #expect(ContentType.xml.displayName == "XML")
    #expect(ContentType.html.displayName == "HTML")
    #expect(ContentType.image("png").displayName == "Image")
    #expect(ContentType.formUrlEncoded.displayName == "Form")
    #expect(ContentType.multipartFormData.displayName == "Multipart")
    #expect(ContentType.plainText.displayName == "Text")
    #expect(ContentType.binary.displayName == "Binary")
    #expect(ContentType.unknown.displayName == "Unknown")
  }

  @Test
  func `client address defaults to nil`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )

    #expect(transaction.clientAddress == nil)
  }

  @Test
  func `client address can be set via init`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: "192.168.1.42",
    )

    #expect(transaction.clientAddress == "192.168.1.42")
  }

  @Test
  func `client address can be mutated`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )

    #expect(transaction.clientAddress == nil)

    transaction.clientAddress = "10.0.0.1"
    #expect(transaction.clientAddress == "10.0.0.1")

    transaction.clientAddress = nil
    #expect(transaction.clientAddress == nil)
  }

  @Test
  func `client address supports IPv6`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: "::1",
    )

    #expect(transaction.clientAddress == "::1")
  }

  @Test
  func `is web socket defaults false`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    #expect(!transaction.isWebSocket)
  }

  @Test
  func `web socket messages defaults empty`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    #expect(transaction.webSocketMessages.isEmpty)
  }

  @Test
  func `connection state web socket case`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.connectionState = .webSocket
    #expect(transaction.connectionState == .webSocket)
  }

  @Test
  func `is web socket set true`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.isWebSocket = true
    #expect(transaction.isWebSocket)
  }

  @Test
  func `web socket messages append`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )

    let msg1 = WebSocketMessage(direction: .sent, opcode: .text, payload: Data("hello".utf8))
    let msg2 = WebSocketMessage(direction: .received, opcode: .text, payload: Data("world".utf8))

    transaction.webSocketMessages.append(msg1)
    transaction.webSocketMessages.append(msg2)

    #expect(transaction.webSocketMessages.count == 2)
    #expect(transaction.webSocketMessages[0].direction == .sent)
    #expect(transaction.webSocketMessages[1].direction == .received)
  }
}
