import AppKit
import ButtonsUI
import LensFoundation
import ProxyEngine
import ToastUI

public enum TransactionCopyService {
  public static func copyURL(_ transaction: HttpTransaction) {
    paste(transaction.url.absoluteString, String(localized: "Copied URL"))
  }

  public static func copyURLs(_ transactions: [HttpTransaction]) {
    if transactions.count == 1 {
      copyURL(transactions[0])
      return
    }
    guard !transactions.isEmpty else { return }
    paste(
      transactions.map(\.url.absoluteString).joined(separator: "\n"),
      String(localized: "Copied \(transactions.count.formatted()) URLs"),
    )
  }

  public static func copyCURL(_ transaction: HttpTransaction) {
    paste(curlCommand(for: transaction), String(localized: "Copied cURL command"))
  }

  public static func copyCURL(_ request: RepeatableRequest, notSet: [String] = []) {
    var message = String(localized: "Copied cURL command")
    if !notSet.isEmpty {
      message += " · " + String(localized: "Not set: \(notSet.formatted(.list(type: .and)))")
    }
    paste(curlCommand(for: request), message)
  }

  public static func copyCURLs(_ transactions: [HttpTransaction]) {
    if transactions.count == 1 {
      copyCURL(transactions[0])
      return
    }
    guard !transactions.isEmpty else { return }
    paste(
      transactions.map(curlCommand).joined(separator: "\n\n"),
      String(localized: "Copied \(transactions.count.formatted()) cURL commands"),
    )
  }

  public static func curlCommand(for transaction: HttpTransaction) -> String {
    CurlCommandBuilder.command(
      method: transaction.method,
      url: transaction.url.absoluteString,
      headers: transaction.requestHeaders,
      body: transaction.requestBody,
    )
  }

  public static func curlCommand(for request: RepeatableRequest) -> String {
    let isFilled = RequestVariables.names(in: request.urlString).isEmpty
    return CurlCommandBuilder.command(
      method: request.method,
      url: isFilled ? request.url?.absoluteString ?? request.urlString : request.urlString,
      headers: request.requestHeaderPairs.filter { !ProxyRequestClient.writesItself($0.0) },
      body: request.body,
    )
  }

  public static func copyMethodAndPath(_ transaction: HttpTransaction) {
    paste(methodAndPath(for: transaction), String(localized: "Copied method and path"))
  }

  public static func copyMethodsAndPaths(_ transactions: [HttpTransaction], idPlaceholder: String? = nil) {
    if transactions.count == 1 {
      idPlaceholder == nil ? copyMethodAndPath(transactions[0]) : copyMethodAndPathPattern(transactions[0])
      return
    }
    guard !transactions.isEmpty else { return }
    paste(
      transactions.map { methodAndPath(for: $0, idPlaceholder: idPlaceholder) }.joined(separator: "\n"),
      String(localized: "Copied \(transactions.count.formatted()) methods and paths"),
    )
  }

  public static func copyMethodAndPathPattern(_ transaction: HttpTransaction) {
    let pattern = methodAndPath(for: transaction, idPlaceholder: idPlaceholder)
    let foundID = pattern != methodAndPath(for: transaction)
    paste(
      pattern,
      foundID
        ? String(localized: "Copied method and path")
        : String(localized: "Copied method and path (no ids found)"),
    )
  }

  public static let idPlaceholder = ":id"

  public static func methodAndPath(for transaction: HttpTransaction, idPlaceholder: String? = nil) -> String {
    let method = transaction.method.uppercased()
    guard !transaction.isUninspectedTunnel else { return "\(method) \(transaction.host)" }
    let path = transaction.url.path(percentEncoded: true)
    guard !path.isEmpty else { return "\(method) /" }
    guard let idPlaceholder else { return "\(method) \(path)" }
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    let pattern = parts.map { pathPart($0, idPlaceholder: idPlaceholder) }.joined(separator: "/")
    return "\(method) \(pattern)"
  }

  private static func pathPart(_ part: Substring, idPlaceholder: String) -> String {
    if NPlusOneDetector.isID(part) {
      return idPlaceholder
    }
    guard let dot = part.lastIndex(of: ".") else { return String(part) }
    let fileExtension = part[part.index(after: dot)...]
    guard
      (1 ... 5).contains(fileExtension.count),
      fileExtension.allSatisfy({ $0.isASCII && $0.isLetter }),
      NPlusOneDetector.isID(part[..<dot])
    else { return String(part) }
    return idPlaceholder + part[dot...]
  }

  public static func copyRequestHeaders(_ transaction: HttpTransaction) {
    paste(headersText(transaction.requestHeaders), String(localized: "Copied request headers"))
  }

  public static func copyResponseHeaders(_ transaction: HttpTransaction) {
    paste(headersText(transaction.responseHeaders ?? []), String(localized: "Copied response headers"))
  }

  public static func copyRequestBody(_ transaction: HttpTransaction, to pasteboard: NSPasteboard? = nil) async {
    await pasteBody(String(localized: "Copied request body"), to: pasteboard) { await requestBody(transaction) }
  }

  public static func copyResponseBody(_ transaction: HttpTransaction, to pasteboard: NSPasteboard? = nil) async {
    await pasteBody(String(localized: "Copied response body"), to: pasteboard) { await responseBody(transaction) }
  }

  private static func pasteBody(
    _ confirmation: String,
    to other: NSPasteboard?,
    body: @MainActor () async -> CopyContent?,
  ) async {
    let pasteboard = other ?? Self.pasteboard
    let changeCount = pasteboard.changeCount
    guard let content = await body(), pasteboard.changeCount == changeCount else { return }
    content.write(to: pasteboard)
    ToastCenter.shared.show(confirmation, topic: .copied)
  }

  static func requestBody(_ transaction: HttpTransaction) async -> CopyContent? {
    let headers = transaction.requestHeaders
    let type = ContentType(from: HTTPBodyText.header("content-type", in: headers))
    return await contentOrExplain(
      HTTPBodyInput(transaction.requestBody, headers: headers, contentType: type),
      empty: String(localized: "No request body"),
      notText: String(localized: "The request body isn't text, so nothing was copied"),
    )
  }

  static func responseBody(_ transaction: HttpTransaction) async -> CopyContent? {
    await contentOrExplain(
      HTTPBodyInput(
        transaction.responseBody,
        headers: transaction.responseHeaders ?? [],
        contentType: transaction.contentType,
        isOver: BodyArrival.isResponseOver(transaction),
      ),
      empty: String(localized: "No response body"),
      notText: String(localized: "The response body isn't text, so nothing was copied"),
    )
  }

  static func modifiedBody(_ response: ModifiedResponse) async -> CopyContent? {
    let type = ContentType(from: HTTPBodyText.header("content-type", in: response.headers))
    return await contentOrExplain(
      HTTPBodyInput(response.body, headers: response.headers, contentType: type),
      empty: String(localized: "No response body"),
      notText: String(localized: "The response body isn't text, so nothing was copied"),
    )
  }

  private static func contentOrExplain(_ body: HTTPBodyInput, empty: String, notText: String) async -> CopyContent? {
    await contentOrExplain(read(body), empty: empty, notText: notText)
  }

  private static func contentOrExplain(_ body: CopiedBody, empty: String, notText: String) -> CopyContent? {
    switch body {
    case let .content(content):
      return content
    case .empty:
      ToastCenter.shared.show(empty, kind: .info)
    case .notText:
      ToastCenter.shared.show(notText, kind: .failure)
    }
    return nil
  }

  nonisolated enum CopiedBody: Equatable, Sendable {
    case content(CopyContent)
    case empty
    case notText
  }

  @concurrent
  private nonisolated static func read(_ body: HTTPBodyInput) async -> CopiedBody {
    copiedBody(body)
  }

  nonisolated static func copiedBody(_ body: HTTPBodyInput) -> CopiedBody {
    guard let data = body.data, !data.isEmpty else { return .empty }
    guard let decoded = body.decode(), let bytes = decoded.renderableData else { return .notText }
    if HTTPBodyString.isText(bytes, type: decoded.contentType, contentTypeHeader: body.contentTypeHeader) {
      let text = HTTPBodyString.text(of: bytes, contentTypeHeader: body.contentTypeHeader)
      return text.map { .content(.text($0)) } ?? .notText
    }
    guard case .image = decoded.contentType, body.isWhole else { return .notText }
    return BodyImage.copy(of: bytes).map { .content($0) } ?? .notText
  }

  public static func copyText(_ text: String, confirmation: String = String(localized: "Copied to Clipboard")) {
    paste(text, confirmation)
  }

  public static func copyRequestCookies(_ transaction: HttpTransaction) {
    let cookies = transaction.requestHeaders
      .filter { name, _ in name.lowercased() == "cookie" }
      .map { _, value in value }
      .joined(separator: "\n")
    paste(cookies.isEmpty ? "(no cookies)" : cookies, String(localized: "Copied request cookies"))
  }

  public static func copyResponseCookies(_ transaction: HttpTransaction) {
    paste(
      responseCookiesText(transaction.responseHeaders ?? []),
      String(localized: "Copied Set-Cookie headers"),
    )
  }

  static func responseCookiesText(_ headers: [(String, String)]) -> String {
    let cookies = headers
      .filter { name, _ in name.lowercased() == "set-cookie" }
      .map { _, value in value }
      .joined(separator: "\n")
    return cookies.isEmpty ? "(no set-cookie)" : cookies
  }

  public static func copyAsMarkdownTable(_ transactions: [HttpTransaction]) {
    guard !transactions.isEmpty else { return }
    let lines = [
      "| Method | URL | Status | Size | Duration |",
      "|--------|-----|--------|------|----------|",
    ]
    paste(
      (lines + transactions.map(markdownRow)).joined(separator: "\n"),
      transactions.count == 1
        ? String(localized: "Copied as Markdown table")
        : String(localized: "Copied \(transactions.count.formatted()) requests as Markdown table"),
    )
  }

  private static func markdownRow(for transaction: HttpTransaction) -> String {
    let status = transaction.statusCode.map(String.init) ?? "--"
    let size = transaction.responseSize
      .map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "--"
    let duration = transaction.duration
      .map { $0 < 1 ? String(format: "%.0fms", $0 * 1000) : String(format: "%.2fs", $0) } ?? "--"
    let url = transaction.url.absoluteString.replacingOccurrences(of: "|", with: "\\|")
    return "| \(transaction.method) | \(url) | \(status) | \(size) | \(duration) |"
  }

  public static func copyAsCSV(_ transactions: [HttpTransaction]) {
    guard !transactions.isEmpty else { return }
    let header = "Method,URL,Status,Size (bytes),Duration (ms)"
    paste(
      ([header] + transactions.map(csvRow)).joined(separator: "\n"),
      transactions.count == 1
        ? String(localized: "Copied as CSV")
        : String(localized: "Copied \(transactions.count.formatted()) requests as CSV"),
    )
  }

  private static func csvRow(for transaction: HttpTransaction) -> String {
    let status = transaction.statusCode.map(String.init) ?? ""
    let size = transaction.responseSize.map(String.init) ?? ""
    let duration = transaction.duration.map { String(format: "%.0f", $0 * 1000) } ?? ""
    return "\(csvEscape(transaction.method)),\(csvEscape(transaction.url.absoluteString)),\(status),\(size),\(duration)"
  }

  static func copyMessage(_ message: WebSocketMessage) {
    guard let text = messageText(message) else { return }
    paste(text, String(localized: "Copied message"))
  }

  static func messageText(_ message: WebSocketMessage) -> String? {
    let body: CopiedBody =
      if message.payload.isEmpty {
        .empty
      } else if let text = message.text {
        .content(.text(text))
      } else {
        .notText
      }
    let content = contentOrExplain(
      body,
      empty: String(localized: "Empty payload"),
      notText: String(localized: "The message isn't text, so nothing was copied"),
    )
    guard case let .text(text)? = content else { return nil }
    return text
  }

  static var pasteboard: NSPasteboard = .general

  private static func paste(_ string: String, _ confirmation: String) {
    pasteboard.clearContents()
    pasteboard.setString(string, forType: .string)
    ToastCenter.shared.show(confirmation, topic: .copied)
  }

  public static func headersText(_ headers: [(String, String)]) -> String {
    headers.map { name, value in "\(name): \(value)" }.joined(separator: "\n")
  }

  public static func csvEscape(_ value: String) -> String {
    "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
  }
}
