import Foundation

/// RFC 7578: `multipart/form-data`.
public struct MultipartFormData: Equatable, Sendable {
  public struct Part: Equatable, Sendable {
    public var name: String?
    public var filename: String?
    public var contentType: String?
    public var range: Range<Int>

    public init(name: String? = nil, filename: String? = nil, contentType: String? = nil, range: Range<Int>) {
      self.name = name
      self.filename = filename
      self.contentType = contentType
      self.range = range
    }

    public func isTextual(_ content: Data) -> Bool {
      if let contentType {
        return HTTPBodyText.isTextual(ContentType(from: contentType))
      }
      return HTTPBodyDecoder.isProbablyText(content)
    }
  }

  public var parts: [Part]
  public var isComplete: Bool

  public init(parts: [Part], isComplete: Bool) {
    self.parts = parts
    self.isComplete = isComplete
  }

  public init?(_ body: Data, contentTypeHeader: String?) {
    guard let boundary = Self.boundary(inContentTypeHeader: contentTypeHeader) else { return nil }
    let parsed = body.withUnsafeBytes { BoundaryScanner(bytes: $0, delimiter: Array("--\(boundary)".utf8)).parse() }
    guard let parsed else { return nil }
    self = parsed
  }

  public static func boundary(inContentTypeHeader header: String?) -> String? {
    guard let header, let boundary = HeaderParameters.parse(header)["boundary"], !boundary.isEmpty else { return nil }
    return boundary
  }
}

extension MultipartFormData {
  private struct BoundaryScanner {
    struct Delimiter {
      var contentEnd: Int
      var start: Int
      var next: Int?
      var isClosing: Bool
    }

    let bytes: UnsafeRawBufferPointer
    let delimiter: [UInt8]

    private static let carriageReturn: UInt8 = .init(ascii: "\r")
    private static let lineFeed: UInt8 = .init(ascii: "\n")
    private static let hyphen: UInt8 = .init(ascii: "-")

    func parse() -> MultipartFormData? {
      guard var current = nextDelimiter(from: 0) else { return nil }
      var parts = [Part]()
      while !current.isClosing {
        guard let partStart = current.next else {
          return MultipartFormData(parts: parts, isComplete: false)
        }
        let following = nextDelimiter(from: partStart)
        if let following, following.start == partStart {
          current = following
          continue
        }
        guard let contentStart = headersEnd(from: partStart, before: following?.start ?? bytes.count) else {
          return following == nil ? MultipartFormData(parts: parts, isComplete: false) : nil
        }
        let contentEnd = max(contentStart, following?.contentEnd ?? bytes.count)
        var part = Part(range: contentStart ..< contentEnd)
        for (name, value) in headers(in: partStart ..< contentStart) {
          switch name.lowercased() {
          case "content-disposition":
            let parameters = HeaderParameters.parse(value)
            part.name = parameters["name"]
            part.filename = parameters["filename*"].flatMap(HeaderParameters.decodeExtended) ?? parameters["filename"]

          case "content-type":
            part.contentType = value

          default:
            break
          }
        }
        parts.append(part)
        guard let following else {
          return MultipartFormData(parts: parts, isComplete: false)
        }
        current = following
      }
      return MultipartFormData(parts: parts, isComplete: true)
    }

    private func nextDelimiter(from offset: Int) -> Delimiter? {
      var searchStart = offset
      while let start = firstIndex(of: delimiter, from: searchStart) {
        searchStart = start + 1
        guard start == 0 || bytes[start - 1] == Self.lineFeed else { continue }
        var contentEnd = start
        if start >= 1 {
          contentEnd = start >= 2 && bytes[start - 2] == Self.carriageReturn ? start - 2 : start - 1
        }
        var end = start + delimiter.count
        if end + 1 < bytes.count, bytes[end] == Self.hyphen, bytes[end + 1] == Self.hyphen {
          return Delimiter(contentEnd: contentEnd, start: start, next: nil, isClosing: true)
        }
        // RFC 2046 5.1.1: padding after the boundary is allowed.
        while end < bytes.count, bytes[end] == UInt8(ascii: " ") || bytes[end] == UInt8(ascii: "\t") {
          end += 1
        }
        if end == bytes.count {
          return Delimiter(contentEnd: contentEnd, start: start, next: nil, isClosing: false)
        }
        if let lineBreak = lineBreakLength(at: end) {
          return Delimiter(contentEnd: contentEnd, start: start, next: end + lineBreak, isClosing: false)
        }
      }
      return nil
    }

    private func headersEnd(from start: Int, before limit: Int) -> Int? {
      var index = start
      while index < limit {
        guard let lineBreak = lineBreakLength(at: index) else {
          index += 1
          continue
        }
        let lineEnd = index + lineBreak
        if index == start {
          return min(lineEnd, limit)
        }
        if lineEnd < limit, let empty = lineBreakLength(at: lineEnd) {
          return min(lineEnd + empty, limit)
        }
        index = lineEnd
      }
      return nil
    }

    private func lineBreakLength(at index: Int) -> Int? {
      guard index < bytes.count else { return nil }
      if bytes[index] == Self.lineFeed {
        return 1
      }
      if bytes[index] == Self.carriageReturn, index + 1 < bytes.count, bytes[index + 1] == Self.lineFeed {
        return 2
      }
      return nil
    }

    private func firstIndex(of needle: [UInt8], from offset: Int) -> Int? {
      guard offset <= bytes.count - needle.count, let base = bytes.baseAddress else { return nil }
      let found = needle.withUnsafeBytes { needle in
        memmem(base + offset, bytes.count - offset, needle.baseAddress, needle.count)
      }
      return found.map { base.distance(to: UnsafeRawPointer($0)) }
    }

    private func headers(in range: Range<Int>) -> [(String, String)] {
      let block = UnsafeRawBufferPointer(rebasing: bytes[range])
      let text = String(bytes: block, encoding: .utf8) ?? String(bytes: block, encoding: .isoLatin1) ?? ""
      var lines = [String]()
      for line in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
        if line.first == " " || line.first == "\t", !lines.isEmpty {
          lines[lines.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
        } else {
          lines.append(String(line))
        }
      }
      return lines.compactMap { line in
        guard let colon = line.firstIndex(of: ":") else { return nil }
        return (
          line[..<colon].trimmingCharacters(in: .whitespaces),
          line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces),
        )
      }
    }
  }
}

enum HeaderParameters {
  static func parse(_ value: String) -> [String: String] {
    var parameters = [String: String]()
    var rest = value[...]
    rest = rest.drop { $0 != ";" }
    while !rest.isEmpty {
      rest = rest.drop { $0 == ";" || $0.isWhitespace }
      let key = rest.prefix { $0 != "=" && $0 != ";" }
      rest = rest.dropFirst(key.count)
      guard rest.first == "=" else { continue }
      rest = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
      let parsed: String
      if rest.first == "\"" {
        let (text, remainder) = quoted(rest.dropFirst())
        parsed = text
        rest = remainder
      } else {
        let token = rest.prefix { $0 != ";" }
        rest = rest.dropFirst(token.count)
        parsed = token.trimmingCharacters(in: .whitespaces)
      }
      let name = key.trimmingCharacters(in: .whitespaces).lowercased()
      if !name.isEmpty, parameters[name] == nil {
        parameters[name] = parsed
      }
    }
    return parameters
  }

  private static func quoted(_ text: Substring) -> (String, Substring) {
    var value = ""
    var index = text.startIndex
    while index < text.endIndex {
      let character = text[index]
      let next = text.index(after: index)
      if character == "\"" {
        return (value, text[next...])
      }
      if character == "\\", next < text.endIndex, text[next] == "\"" || text[next] == "\\" {
        value.append(text[next])
        index = text.index(after: next)
        continue
      }
      value.append(character)
      index = next
    }
    return (value, text[text.endIndex...])
  }

  /// RFC 5987: `UTF-8''%EC%82%AC.png`.
  static func decodeExtended(_ value: String) -> String? {
    let pieces = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
    guard pieces.count == 3 else { return nil }
    let encoding: String.Encoding = pieces[0].lowercased() == "iso-8859-1" ? .isoLatin1 : .utf8
    var bytes = [UInt8]()
    var rest = pieces[2].utf8[...]
    while let byte = rest.first {
      rest = rest.dropFirst()
      if
        byte == UInt8(ascii: "%"),
        rest.count >= 2,
        let decoded = UInt8(String(decoding: rest.prefix(2), as: UTF8.self), radix: 16) {
        bytes.append(decoded)
        rest = rest.dropFirst(2)
      } else {
        bytes.append(byte)
      }
    }
    return String(bytes: bytes, encoding: encoding)
  }
}
