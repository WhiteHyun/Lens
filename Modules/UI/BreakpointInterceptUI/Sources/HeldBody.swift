import CodeEditorUI
import Foundation
import ProxyEngine

nonisolated struct HeldBody: Sendable {
  enum Content: Equatable, Sendable {
    case text(String.Encoding)
    case binary
    case compressed(encodings: String)
  }

  let content: Content
  let text: String
  let format: CodeEditorFormat
  let isDecompressed: Bool

  var isText: Bool {
    if case .text = content {
      return true
    }
    return false
  }

  static let shortLength = 256 * 1024

  init?(short data: Data?, headers: [(String, String)]) {
    guard (data?.count ?? 0) <= Self.shortLength else { return nil }
    self.init(data, headers: headers, maxLength: Self.shortLength)
    if case .compressed = content {
      return nil
    }
  }

  @concurrent
  static func read(_ data: Data?, headers: [(String, String)]) async -> Self {
    Self(data, headers: headers, maxLength: ContentEncodingDecoder.defaultMaxOutputSize)
  }

  private init(_ data: Data?, headers: [(String, String)], maxLength: Int) {
    let contentType = HTTPBodyText.header("content-type", in: headers)
    let decoded = HTTPBodyDecoder.inspect(
      bodyData: data,
      contentType: .binary,
      contentTypeHeader: contentType,
      contentEncodingHeader: HTTPBodyText.header("content-encoding", in: headers),
      maxDecodedSize: maxLength,
    )
    var read: (text: String, encoding: String.Encoding)?
    var isDecompressed = false
    switch decoded?.status {
    case nil:
      read = ("", .utf8)
      content = .text(.utf8)

    case let .unsupported(encodings), let .failed(encodings):
      if let data, HTTPBodyDecoder.isProbablyText(data), let plain = String(data: data, encoding: .utf8) {
        read = (plain, .utf8)
      }
      content = read.map { .text($0.encoding) } ?? .compressed(encodings: encodings.joined(separator: ", "))

    case .identity, .decoded:
      isDecompressed = decoded?.status != .identity
      read = decoded.flatMap { Self.text(of: $0.renderedData, contentTypeHeader: contentType) }
      content = read.map { .text($0.encoding) } ?? .binary
    }
    text = read?.text ?? ""
    format = Self.format(of: text, headers: headers)
    self.isDecompressed = isDecompressed
  }

  static func format(of text: String, headers: [(String, String)]) -> CodeEditorFormat {
    let contentType = HTTPBodyText.header("content-type", in: headers)
    return CodeEditorFormat.detect(body: text, contentType: contentType) == .json ? .json : .text
  }

  private static func text(
    of bytes: Data,
    contentTypeHeader: String?,
  ) -> (text: String, encoding: String.Encoding)? {
    let isTextual = HTTPBodyText.isTextual(ContentType(from: contentTypeHeader))
    let looksLikeText = HTTPBodyDecoder.isProbablyText(bytes)
    guard isTextual || looksLikeText else { return nil }
    let read = HTTPCharset.decoded(bytes, contentTypeHeader: contentTypeHeader)
    if
      read?.encoding == .isoLatin1, !(isTextual && looksLikeText),
      HTTPCharset.encoding(forContentTypeHeader: contentTypeHeader) != .isoLatin1 {
      return nil
    }
    return read
  }
}
