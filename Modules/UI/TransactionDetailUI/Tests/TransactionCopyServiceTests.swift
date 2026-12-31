import AppKit
import ButtonsUI
import Testing
import ToastUI
import UniformTypeIdentifiers
@testable import ProxyEngine
@testable import TransactionDetailUI

@MainActor
struct TransactionCopyServiceTests {
  @Test
  func `copy as curl converts accept encoding into compressed flag`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com/pull/4394")),
      host: "example.com",
      requestHeaders: [
        ("Accept", "text/html"),
        ("Accept-Encoding", "gzip, deflate, br, zstd"),
      ],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )

    let command = TransactionCopyService.curlCommand(for: transaction)

    #expect(command.contains("--compressed"))
    #expect(!command.contains("Accept-Encoding"))
    #expect(command.contains("-H 'Accept: text/html'"))
  }

  @Test
  func `copy as curl preserves identity accept encoding`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [
        ("Accept-Encoding", "identity")
      ],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )

    let command = TransactionCopyService.curlCommand(for: transaction)

    #expect(!command.contains("--compressed"))
    #expect(command.contains("-H 'Accept-Encoding: identity'"))
  }

  @Test
  func `curl includes request body`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://example.com/api")),
      host: "example.com",
      requestHeaders: [("Content-Type", "application/json")],
      requestBody: Data(#"{"key":"value"}"#.utf8),
      requestSize: 15,
      isHTTPS: true,
    )

    let command = TransactionCopyService.curlCommand(for: transaction)
    #expect(command.contains("--data"))
    #expect(command.contains("key"))
  }

  @Test
  func `csv escape wraps in double quotes`() {
    #expect(TransactionCopyService.csvEscape("hello") == "\"hello\"")
  }

  @Test
  func `csv escape doubles internal quotes`() {
    #expect(TransactionCopyService.csvEscape(#"say "hi""#) == #""say ""hi""""#)
  }

  @Test
  func `headers text formats key value pairs`() {
    let headers = [("Accept", "text/html"), ("Host", "example.com")]
    let text = TransactionCopyService.headersText(headers)
    #expect(text == "Accept: text/html\nHost: example.com")
  }

  @Test
  func `headers text empty array returns empty`() {
    #expect(TransactionCopyService.headersText([]).isEmpty)
  }

  private static let gzipped: Data? = Data(base64Encoded: "H4sIAAAAAAAA/6tWqlKyMtRRSlSyMqoFANz3NgUNAAAA")

  @Test
  func `a compressed body is copied as the text it is`() throws {
    let gzipped = try #require(Self.gzipped)
    let headers = [("Content-Type", "application/json"), ("Content-Encoding", "gzip")]
    #expect(copied(gzipped, headers) == .content(.text(#"{"z":1,"a":2}"#)))
    #expect(copied(gzipped, [headers[0]]) == .content(.text(#"{"z":1,"a":2}"#)))
  }

  @Test
  func `a body is copied in its own charset`() {
    let latin = Data([0x63, 0x61, 0x66, 0xE9])
    #expect(copied(latin, [("content-type", "text/plain; charset=iso-8859-1")]) == .content(.text("café")))
    let korean = Data([0xB0, 0xA1, 0xB3, 0xAA])
    #expect(copied(korean, [("Content-Type", "text/html; charset=euc-kr")]) == .content(.text("가나")))
    #expect(copied(latin, [("Content-Type", "text/plain")]) == .content(.text("café")))
  }

  @Test
  func `a body is copied as it was sent, not as it is laid out`() {
    let source = #"{"b":1.0,  "a":[1,2]}"#
    #expect(copied(Data(source.utf8), [("Content-Type", "application/json")]) == .content(.text(source)))
  }

  @Test
  func `text of a type that isn't text is still text`() {
    let json = #"{"a":1}"#
    #expect(copied(Data(json.utf8), [("Content-Type", "application/octet-stream")]) == .content(.text(json)))
    #expect(copied(Data("<svg/>".utf8), [("Content-Type", "image/svg+xml")]) == .content(.text("<svg/>")))
    #expect(copied(Data("plain".utf8), []) == .content(.text("plain")))
  }

  @Test
  func `an image is copied as the bytes it is, with a PNG for who doesn't read their type`() throws {
    let png = try PictureFile.data(.png, width: 64, height: 48)
    let only = CopyContent.TypedData(type: "public.png", data: png)
    #expect(copied(png, [("Content-Type", "image/png")]) == .content(.picture([only])))

    let jpeg = try PictureFile.data(.jpeg, width: 64, height: 48, orientation: 6)
    guard case let .content(.picture(types)) = copied(jpeg, [("Content-Type", "image/jpeg")]) else {
      Issue.record("The JPEG wasn't copied")
      return
    }
    #expect(types.map(\.type) == ["public.jpeg", "public.png"])
    #expect(types.first?.data == jpeg)
    let turned = types.last.flatMap { BodyImage($0.data) }
    #expect(turned?.width == 48)
    #expect(turned?.height == 64)
  }

  @Test
  func `an image that isn't whole is no image to copy`() throws {
    let png = try PictureFile.data(.png, width: 64, height: 48)
    let type = ("Content-Type", "image/png")
    #expect(copied(png.dropLast(12), [type]) == .notText)
    #expect(copied(png, [type, ("Content-Length", String(png.count + 1))]) == .notText)
    let arriving = HTTPBodyInput(png, headers: [type], contentType: .image("png"), isOver: false)
    #expect(TransactionCopyService.copiedBody(arriving) == .notText)
  }

  @Test
  func `what isn't text is told apart from nothing`() {
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00])
    #expect(copied(png, [("Content-Type", "image/png")]) == .notText)
    #expect(copied(Data([0x00, 0x01, 0x02, 0xFF]), []) == .notText)
    #expect(copied(Data("abc".utf8), [("Content-Type", "text/plain"), ("Content-Encoding", "unknown")]) == .notText)
    #expect(copied(nil, []) == .empty)
    #expect(copied(Data(), [("Content-Type", "image/png")]) == .empty)
  }

  @Test
  func `text and images get to the pasteboard, and of other bytes a toast says that they didn't`() async throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let transaction = try makeTransaction(method: "GET", statusCode: 200, responseSize: 13)
    transaction.connectionState = .completed
    transaction.completionTime = Date()
    transaction.responseHeaders = [("Content-Type", "application/json"), ("Content-Encoding", "gzip")]
    transaction.responseBody = Self.gzipped
    transaction.contentType = .json
    await TransactionCopyService.copyResponseBody(transaction, to: pasteboard)
    #expect(pasteboard.string(forType: .string) == #"{"z":1,"a":2}"#)

    let png = try PictureFile.data(.png, width: 64, height: 48)
    transaction.responseHeaders = [("Content-Type", "image/png")]
    transaction.responseBody = png
    transaction.contentType = .image("png")
    await TransactionCopyService.copyResponseBody(transaction, to: pasteboard)
    #expect(pasteboard.data(forType: .png) == png)
    #expect(pasteboard.string(forType: .string) == nil)

    transaction.responseBody = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00])
    await TransactionCopyService.copyResponseBody(transaction, to: pasteboard)
    #expect(pasteboard.data(forType: .png) == png)
    #expect(pasteboard.string(forType: .string) == nil)
    let toast = ToastCenter.shared.queue.toasts.first {
      $0.message == String(localized: "The response body isn't text, so nothing was copied")
    }
    #expect(toast?.kind == .failure)
  }

  @Test
  func `a message is copied as it was sent, and one that isn't text leaves what was copied before`() {
    let pasteboard = NSPasteboard.withUniqueName()
    let general = TransactionCopyService.pasteboard
    TransactionCopyService.pasteboard = pasteboard
    defer {
      TransactionCopyService.pasteboard = general
      pasteboard.releaseGlobally()
    }
    let text = "{\n  \"id\" : 7,\n  \"name\" : \"가나\"\n}\n"
    TransactionCopyService.copyMessage(message(.text, Data(text.utf8)))
    #expect(pasteboard.string(forType: .string) == text)
    #expect(ToastCenter.shared.queue.toasts.contains { $0.message == "Copied message" })

    let notText = "The message isn't text, so nothing was copied"
    for unreadable in [message(.binary, Data(text.utf8)), message(.text, Data("가".utf8.dropLast()))] {
      ToastCenter.shared.queue.toasts.filter { $0.message == notText }.forEach { ToastCenter.shared.dismiss($0.id) }
      TransactionCopyService.copyMessage(unreadable)
      #expect(pasteboard.string(forType: .string) == text)
      #expect(ToastCenter.shared.queue.toasts.first { $0.message == notText }?.kind == .failure)
    }

    TransactionCopyService.copyMessage(message(.ping, Data()))
    #expect(pasteboard.string(forType: .string) == text)
    #expect(ToastCenter.shared.queue.toasts.contains { $0.message == "Empty payload" })
  }

  private func message(_ opcode: WebSocketMessage.Opcode, _ payload: Data) -> WebSocketMessage {
    WebSocketMessage(direction: .received, opcode: opcode, payload: payload)
  }

  @Test
  func `the selected requests' URLs are copied one per line`() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    let general = TransactionCopyService.pasteboard
    TransactionCopyService.pasteboard = pasteboard
    defer {
      TransactionCopyService.pasteboard = general
      pasteboard.releaseGlobally()
    }
    let transaction = try makeTransaction(method: "GET", statusCode: 200)
    let url = transaction.url.absoluteString

    TransactionCopyService.copyURLs([transaction])
    #expect(pasteboard.string(forType: .string) == url)
    TransactionCopyService.copyURLs([transaction, transaction, transaction])
    #expect(pasteboard.string(forType: .string) == "\(url)\n\(url)\n\(url)")
    #expect(ToastCenter.shared.queue.toasts.contains { $0.message == "Copied 3 URLs" })

    TransactionCopyService.copyURLs([])
    #expect(pasteboard.string(forType: .string) == "\(url)\n\(url)\n\(url)")
  }

  private func copied(_ data: Data?, _ headers: [(String, String)]) -> TransactionCopyService.CopiedBody {
    let type = headers.first { $0.0.lowercased() == "content-type" }?.1
    let input = HTTPBodyInput(data, headers: headers, contentType: ContentType(from: type))
    return TransactionCopyService.copiedBody(input)
  }

  @Test
  func `markdown table formats transaction`() throws {
    let transaction = try makeTransaction(method: "GET", statusCode: 200, responseSize: 1024)
    transaction.completionTime = transaction.startTime.addingTimeInterval(0.5)

    let table = markdownTable(for: transaction)
    #expect(table.contains("| GET |"))
    #expect(table.contains("| 200 |"))
  }

  @Test
  func `csv formats transaction`() throws {
    let transaction = try makeTransaction(method: "POST", statusCode: 201)

    let csv = csvOutput(for: transaction)
    #expect(csv.contains("Method,URL,Status"))
    #expect(csv.contains("\"POST\""))
  }

  @Test
  func `request cookies extracts cookie headers`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [("Cookie", "session=abc"), ("Cookie", "token=xyz"), ("Accept", "text/html")],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )

    let cookies = requestCookies(for: transaction)
    #expect(cookies.contains("session=abc"))
    #expect(cookies.contains("token=xyz"))
    #expect(!cookies.contains("Accept"))
  }

  @Test
  func `response cookies extracts set cookie headers`() throws {
    let transaction = try makeTransaction(method: "GET", statusCode: 200)
    transaction.responseHeaders = [
      ("Set-Cookie", "id=123; Path=/"),
      ("Content-Type", "text/html"),
    ]

    let cookies = responseCookies(for: transaction)
    #expect(cookies.contains("id=123"))
    #expect(!cookies.contains("Content-Type"))
  }

  @Test
  func `each version of a changed response is copied from its own bytes and headers`() async throws {
    let transaction = try makeTransaction(method: "GET", statusCode: 200)
    transaction.connectionState = .completed
    transaction.responseHeaders = [("Content-Type", "text/plain"), ("Set-Cookie", "id=1")]
    transaction.responseBody = Data("sent".utf8)
    transaction.contentType = .plainText
    let changed = ModifiedResponse(
      statusCode: 200,
      statusMessage: nil,
      headers: [("Content-Type", "text/plain"), ("Set-Cookie", "id=2")],
      body: Data("changed".utf8),
    )
    transaction.modifiedResponse = changed

    let original = await TransactionCopyService.responseBody(transaction)
    #expect(original == .text("sent"))
    let modified = await TransactionCopyService.modifiedBody(changed)
    #expect(modified == .text("changed"))
    #expect(TransactionCopyService.responseCookiesText(changed.headers) == "id=2")
    #expect(TransactionCopyService.responseCookiesText([]) == "(no set-cookie)")
  }

  @Test
  func `no cookies returns placeholder`() throws {
    let transaction = try makeTransaction(method: "GET", statusCode: 200)
    #expect(requestCookies(for: transaction) == "(no cookies)")
  }

  private func makeTransaction(
    method: String,
    statusCode: Int?,
    responseSize: Int? = nil,
  ) throws -> HttpTransaction {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: #require(URL(string: "https://example.com/path")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = statusCode
    transaction.responseSize = responseSize
    return transaction
  }

  private func markdownTable(for transaction: HttpTransaction) -> String {
    let status = transaction.statusCode.map(String.init) ?? "--"
    let size = transaction.responseSize
      .map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "--"
    let duration = transaction.duration
      .map { $0 < 1 ? String(format: "%.0fms", $0 * 1000) : String(format: "%.2fs", $0) } ?? "--"
    let url = transaction.url.absoluteString.replacingOccurrences(of: "|", with: "\\|")
    return [
      "| Method | URL | Status | Size | Duration |",
      "|--------|-----|--------|------|----------|",
      "| \(transaction.method) | \(url) | \(status) | \(size) | \(duration) |",
    ].joined(separator: "\n")
  }

  private func csvOutput(for transaction: HttpTransaction) -> String {
    let status = transaction.statusCode.map(String.init) ?? ""
    let size = transaction.responseSize.map(String.init) ?? ""
    let duration = transaction.duration.map { String(format: "%.0f", $0 * 1000) } ?? ""
    let header = "Method,URL,Status,Size (bytes),Duration (ms)"
    let row =
      "\(TransactionCopyService.csvEscape(transaction.method)),\(TransactionCopyService.csvEscape(transaction.url.absoluteString)),\(status),\(size),\(duration)"
    return [header, row].joined(separator: "\n")
  }

  private func requestCookies(for transaction: HttpTransaction) -> String {
    let cookies = transaction.requestHeaders
      .filter { name, _ in name.lowercased() == "cookie" }
      .map { _, value in value }
      .joined(separator: "\n")
    return cookies.isEmpty ? "(no cookies)" : cookies
  }

  private func responseCookies(for transaction: HttpTransaction) -> String {
    let cookies = (transaction.responseHeaders ?? [])
      .filter { name, _ in name.lowercased() == "set-cookie" }
      .map { _, value in value }
      .joined(separator: "\n")
    return cookies.isEmpty ? "(no set-cookie)" : cookies
  }
}
