import Foundation
@preconcurrency import NIOHTTP1

struct RewrittenBody {
  private(set) var data: Data?
  private let received: HTTPHeaders
  private var content: Content?
  private var writtenType: [String]?

  private struct Content {
    let text: String
    let encoding: String.Encoding
  }

  init(_ data: Data?, headers: HTTPHeaders) {
    self.data = data
    received = headers
  }

  mutating func replace(with text: String, headers: inout HTTPHeaders) {
    write(Content(text: text, encoding: .utf8), headers: &headers)
  }

  mutating func modify(headers: inout HTTPHeaders, _ change: (String) -> String) {
    guard let held = content ?? read() else { return }
    content = held
    let text = change(held.text)
    guard Data(text.utf8) != Data(held.text.utf8) else { return }
    write(Content(text: text, encoding: held.encoding), headers: &headers)
  }

  mutating func finish(headers: inout HTTPHeaders) {
    guard let content, let data, let writtenType, writtenType != headers["Content-Type"] else { return }
    let body = message(content, under: headers).body
    if headers["Content-Length"] == ["\(data.count)"] {
      headers.replaceOrAdd(name: "Content-Length", value: "\(body.count)")
    }
    self.data = body
  }

  private mutating func write(_ written: Content, headers: inout HTTPHeaders) {
    let sent = message(written, under: headers)
    headers = HTTPHeaders(sent.headers)
    headers.remove(name: "Transfer-Encoding")
    headers.replaceOrAdd(name: "Content-Length", value: "\(sent.body.count)")
    data = sent.body
    content = written
    writtenType = headers["Content-Type"]
  }

  private func message(_ content: Content, under headers: HTTPHeaders) -> (headers: [(String, String)], body: Data) {
    let current = headers.map { ($0.name, $0.value) }
    return EditedBodyText.message(
      content.text,
      headers: current,
      heldEncoding: content.encoding,
      keepsCharset: content.encoding != .utf8,
      isSetByHand: { !received[current[$0].0].contains(current[$0].1) },
    )
  }

  private func read() -> Content? {
    guard let data else { return nil }
    let plain = decompressed(data)
    if let text = String(data: plain ?? data, encoding: .utf8) {
      return Content(text: text, encoding: .utf8)
    }
    let declared = HTTPCharset.encoding(forContentTypeHeader: received.first(name: "Content-Type"))
    guard
      let plain, declared != .utf8, HTTPBodyDecoder.isProbablyText(plain),
      let text = String(data: plain, encoding: declared)
    else { return nil }
    return Content(text: text, encoding: declared)
  }

  private func decompressed(_ data: Data) -> Data? {
    let encodings = HTTPBodyDecoder.parseContentEncodings(received["Content-Encoding"].joined(separator: ","))
    return try? encodings.reversed().reduce(data) { try ContentEncodingDecoder.decode($0, using: $1) }
  }
}
