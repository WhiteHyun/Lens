import Foundation

public nonisolated enum CurlCommandParser {
  public struct Header: Equatable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
      self.name = name
      self.value = value
    }
  }

  public struct Request: Equatable, Sendable {
    public var method: String
    public var url: String
    public var headers: [Header]
    public var body: Data?
    public var ignoredOptions: [String]
  }

  public enum ParseError: Error, Equatable, LocalizedError {
    case notCurl
    case unterminatedQuote
    case missingURL
    case missingValue(String)
    case unsupportedOption(String)

    public var errorDescription: String? {
      switch self {
      case .notCurl: String(localized: "The text doesn’t start with a curl command.")
      case .unterminatedQuote: String(localized: "The command has an unterminated quote.")
      case .missingURL: String(localized: "The command doesn’t include a URL.")
      case let .missingValue(option): String(localized: "\(option) is missing its value.")
      case let .unsupportedOption(option): String(localized: "\(option) isn’t supported yet. Remove it and paste again.")
      }
    }
  }

  public static func looksLikeCurl(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("curl") else { return false }
    let next = trimmed.dropFirst(4).first
    return next == nil || next!.isWhitespace
  }

  public static func parse(_ command: String) throws(ParseError) -> Request {
    var words = try ShellWords.split(command)
    guard words.first == "curl" else { throw .notCurl }
    words.removeFirst()
    var state = State()
    var index = 0

    func value(for option: String) throws(ParseError) -> String {
      index += 1
      guard index < words.count else { throw .missingValue(option) }
      return words[index]
    }

    while index < words.count {
      let word = words[index]
      if word.hasPrefix("--") {
        let option = word
        if let kind = longOptions[option] {
          try state.apply(kind, option: option, value: kind.takesValue ? value(for: option) : nil)
        } else {
          state.ignore(option)
        }
      } else if word.hasPrefix("-"), word.count > 1 {
        var characters = Substring(word.dropFirst())
        while let flag = characters.first {
          characters = characters.dropFirst()
          let option = "-\(flag)"
          guard let kind = shortOptions[flag] else {
            state.ignore(option)
            continue
          }
          if kind.takesValue {
            let attached = String(characters)
            characters = ""
            try state.apply(kind, option: option, value: attached.isEmpty ? value(for: option) : attached)
          } else {
            try state.apply(kind, option: option, value: nil)
          }
        }
      } else if state.url == nil, !word.allSatisfy(\.isWhitespace) {
        state.url = word
      }
      index += 1
    }
    return try state.request()
  }

  private enum Option {
    case method
    case header
    case data
    case dataRaw
    case dataBinary
    case dataURLEncode
    case json
    case user
    case cookie
    case userAgent
    case referer
    case range
    case bearer
    case url
    case head
    case get
    case compressed
    case ignoredFlag
    case ignoredValue
    case unsupportedValue

    var takesValue: Bool {
      switch self {
      case .head, .get, .compressed, .ignoredFlag: false
      default: true
      }
    }
  }

  private static let shortOptions: [Character: Option] = [
    "X": .method,
    "H": .header,
    "d": .data,
    "u": .user,
    "b": .cookie,
    "A": .userAgent,
    "e": .referer,
    "r": .range,
    "I": .head,
    "G": .get,
    "F": .unsupportedValue,
    "T": .unsupportedValue,
    "K": .unsupportedValue,
    "k": .ignoredFlag,
    "L": .ignoredFlag,
    "s": .ignoredFlag,
    "S": .ignoredFlag,
    "v": .ignoredFlag,
    "i": .ignoredFlag,
    "f": .ignoredFlag,
    "g": .ignoredFlag,
    "N": .ignoredFlag,
    "O": .ignoredFlag,
    "4": .ignoredFlag,
    "6": .ignoredFlag,
    "#": .ignoredFlag,
    "j": .ignoredFlag,
    "n": .ignoredFlag,
    "o": .ignoredValue,
    "m": .ignoredValue,
    "w": .ignoredValue,
    "x": .ignoredValue,
    "U": .ignoredValue,
    "c": .ignoredValue,
    "D": .ignoredValue,
    "E": .ignoredValue,
    "z": .ignoredValue,
    "y": .ignoredValue,
    "Y": .ignoredValue,
  ]

  private static let longOptions: [String: Option] = {
    var options: [String: Option] = [
      "--request": .method,
      "--header": .header,
      "--data": .data,
      "--data-ascii": .data,
      "--data-raw": .dataRaw,
      "--data-binary": .dataBinary,
      "--data-urlencode": .dataURLEncode,
      "--json": .json,
      "--user": .user,
      "--cookie": .cookie,
      "--user-agent": .userAgent,
      "--referer": .referer,
      "--range": .range,
      "--oauth2-bearer": .bearer,
      "--url": .url,
      "--head": .head,
      "--get": .get,
      "--compressed": .compressed,
      "--form": .unsupportedValue,
      "--form-string": .unsupportedValue,
      "--upload-file": .unsupportedValue,
      "--config": .unsupportedValue,
    ]
    for flag in [
      "--insecure",
      "--location",
      "--location-trusted",
      "--silent",
      "--show-error",
      "--verbose",
      "--include",
      "--fail",
      "--fail-with-body",
      "--globoff",
      "--no-buffer",
      "--remote-name",
      "--progress-bar",
      "--http0.9",
      "--http1.0",
      "--http1.1",
      "--http2",
      "--http2-prior-knowledge",
      "--http3",
      "--http3-only",
      "--ipv4",
      "--ipv6",
      "--raw",
      "--no-keepalive",
      "--tr-encoding",
      "--path-as-is",
      "--junk-session-cookies",
      "--netrc",
      "--netrc-optional",
      "--no-progress-meter",
      "--compressed-ssh",
      "--ssl",
      "--ssl-reqd",
      "--tlsv1",
      "--tlsv1.0",
      "--tlsv1.1",
      "--tlsv1.2",
      "--tlsv1.3",
      "--proxy-insecure",
      "--no-alpn",
      "--no-npn",
      "--no-sessionid",
      "--styled-output",
      "--no-styled-output",
    ] {
      options[flag] = .ignoredFlag
    }
    for option in [
      "--output",
      "--max-time",
      "--connect-timeout",
      "--retry",
      "--retry-delay",
      "--retry-max-time",
      "--write-out",
      "--max-redirs",
      "--resolve",
      "--connect-to",
      "--cacert",
      "--capath",
      "--cert",
      "--key",
      "--cert-type",
      "--key-type",
      "--pass",
      "--proxy",
      "--proxy-user",
      "--limit-rate",
      "--cookie-jar",
      "--interface",
      "--dump-header",
      "--trace",
      "--trace-ascii",
      "--stderr",
      "--time-cond",
      "--speed-limit",
      "--speed-time",
      "--keepalive-time",
      "--ciphers",
      "--tls-max",
      "--dns-servers",
      "--unix-socket",
      "--abstract-unix-socket",
      "--output-dir",
      "--create-dirs",
      "--expect100-timeout",
      "--max-filesize",
      "--happy-eyeballs-timeout-ms",
      "--noproxy",
      "--preproxy",
      "--local-port",
      "--sasl-authzid",
    ] {
      options[option] = .ignoredValue
    }
    return options
  }()

  private struct State {
    var method: String?
    var url: String?
    var headers: [Header] = []
    var dataParts: [String] = []
    var isHead = false
    var movesDataToQuery = false
    var isJSON = false
    var user: String?
    var cookies: [String] = []
    var ignoredOptions: [String] = []

    mutating func ignore(_ option: String) {
      if !ignoredOptions.contains(option) {
        ignoredOptions.append(option)
      }
    }

    mutating func apply(_ kind: Option, option: String, value: String?) throws(ParseError) {
      let value = value ?? ""
      switch kind {
      case .method: method = value

      case .url: url = value

      case .header: try addHeader(value, option: option)

      case .data:
        guard !value.hasPrefix("@") else { throw .unsupportedOption("\(option) @file") }
        dataParts.append(value)

      case .dataRaw: dataParts.append(value)

      case .dataBinary:
        guard !value.hasPrefix("@") else { throw .unsupportedOption("\(option) @file") }
        dataParts.append(value)

      case .dataURLEncode: try dataParts.append(Self.urlEncodedPart(value, option: option))

      case .json:
        guard !value.hasPrefix("@") else { throw .unsupportedOption("\(option) @file") }
        isJSON = true
        dataParts.append(value)

      case .user: user = value

      case .cookie:
        guard value.contains("=") else { throw .unsupportedOption("\(option) file") }
        cookies.append(value)

      case .userAgent: setDerivedHeader("User-Agent", value)

      case .referer: setDerivedHeader("Referer", value)

      case .range: setDerivedHeader("Range", "bytes=\(value)")

      case .bearer: setDerivedHeader("Authorization", "Bearer \(value)")

      case .head: isHead = true

      case .get: movesDataToQuery = true

      case .compressed: setDerivedHeader("Accept-Encoding", "gzip, deflate, br")

      case .ignoredFlag, .ignoredValue: ignore(option)

      case .unsupportedValue: throw .unsupportedOption(option)
      }
    }

    private mutating func addHeader(_ raw: String, option: String) throws(ParseError) {
      guard !raw.hasPrefix("@") else { throw .unsupportedOption("\(option) @file") }
      if let colon = raw.firstIndex(of: ":") {
        let name = raw[..<colon].trimmingCharacters(in: .whitespaces)
        let value = raw[raw.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !value.isEmpty else { return }
        headers.append(Header(name: name, value: value))
      } else if raw.hasSuffix(";") {
        let name = raw.dropLast().trimmingCharacters(in: .whitespaces)
        if !name.isEmpty {
          headers.append(Header(name: name, value: ""))
        }
      }
    }

    private func hasHeader(_ name: String) -> Bool {
      headers.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    private mutating func setDerivedHeader(_ name: String, _ value: String) {
      guard !hasHeader(name) else { return }
      headers.append(Header(name: name, value: value))
    }

    func request() throws(ParseError) -> Request {
      guard var url, !url.isEmpty else { throw .missingURL }
      if !url.contains("://") {
        url = "http://\(url)"
      }
      var state = self
      if let user {
        let credentials = user.contains(":") ? user : "\(user):"
        state.setDerivedHeader("Authorization", "Basic \(Data(credentials.utf8).base64EncodedString())")
      }
      if !cookies.isEmpty {
        state.setDerivedHeader("Cookie", cookies.joined(separator: "; "))
      }

      var body: Data?
      let hasData = !dataParts.isEmpty
      if hasData {
        let joined = dataParts.joined(separator: "&")
        if movesDataToQuery {
          url += (url.contains("?") ? "&" : "?") + joined
        } else {
          body = Data(joined.utf8)
          if isJSON {
            state.setDerivedHeader("Content-Type", "application/json")
            state.setDerivedHeader("Accept", "application/json")
          } else {
            state.setDerivedHeader("Content-Type", "application/x-www-form-urlencoded")
          }
        }
      }

      let defaultMethod =
        if isHead {
          "HEAD"
        } else if hasData, !movesDataToQuery {
          "POST"
        } else {
          "GET"
        }
      return Request(
        method: method ?? defaultMethod,
        url: url,
        headers: state.headers,
        body: body,
        ignoredOptions: ignoredOptions,
      )
    }

    private static func urlEncodedPart(_ value: String, option: String) throws(ParseError) -> String {
      if let equals = value.firstIndex(of: "=") {
        let name = value[..<equals]
        let content = escape(String(value[value.index(after: equals)...]))
        return name.isEmpty ? content : "\(name)=\(content)"
      }
      guard !value.contains("@") else { throw .unsupportedOption("\(option) @file") }
      return escape(value)
    }

    private static let unreserved: CharacterSet = .init(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func escape(_ value: String) -> String {
      value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
  }
}

private nonisolated enum ShellWords {
  static func split(_ command: String) throws(CurlCommandParser.ParseError) -> [String] {
    let bytes = Array(command.utf8)
    var words = [String]()
    var current = [UInt8]()
    var inWord = false
    var index = 0

    func finishWord() {
      if inWord {
        words.append(String(decoding: current, as: UTF8.self))
      }
      current = []
      inWord = false
    }

    while index < bytes.count {
      let byte = bytes[index]
      switch byte {
      case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "\r"):
        finishWord()
        index += 1

      case UInt8(ascii: "#") where !inWord:
        while index < bytes.count, bytes[index] != UInt8(ascii: "\n") {
          index += 1
        }

      case UInt8(ascii: "\\"):
        index += 1
        guard index < bytes.count else { break }
        if bytes[index] == UInt8(ascii: "\n") {
          index += 1
        } else if bytes[index] == UInt8(ascii: "\r"), index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "\n") {
          index += 2
        } else {
          current.append(bytes[index])
          inWord = true
          index += 1
        }

      case UInt8(ascii: "'"):
        inWord = true
        index += 1
        guard let end = bytes[index...].firstIndex(of: UInt8(ascii: "'")) else { throw .unterminatedQuote }
        current += bytes[index ..< end]
        index = end + 1

      case UInt8(ascii: "\""):
        inWord = true
        index += 1
        var closed = false
        while index < bytes.count {
          let next = bytes[index]
          if next == UInt8(ascii: "\"") {
            closed = true
            index += 1
            break
          }
          if next == UInt8(ascii: "\\"), index + 1 < bytes.count {
            let escaped = bytes[index + 1]
            if escaped == UInt8(ascii: "\n") {
              index += 2
              continue
            }
            if [UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "$"), UInt8(ascii: "`")].contains(escaped) {
              current.append(escaped)
              index += 2
              continue
            }
          }
          current.append(next)
          index += 1
        }
        guard closed else { throw .unterminatedQuote }

      case UInt8(ascii: "$") where index + 1 < bytes.count && bytes[index + 1] == UInt8(ascii: "'"):
        inWord = true
        index = try appendANSIC(bytes, from: index + 2, into: &current)

      default:
        current.append(byte)
        inWord = true
        index += 1
      }
    }
    finishWord()
    return words
  }

  private static func appendANSIC(
    _ bytes: [UInt8],
    from start: Int,
    into current: inout [UInt8],
  ) throws(CurlCommandParser.ParseError) -> Int {
    var index = start
    while index < bytes.count {
      let byte = bytes[index]
      if byte == UInt8(ascii: "'") {
        return index + 1
      }
      guard byte == UInt8(ascii: "\\"), index + 1 < bytes.count else {
        current.append(byte)
        index += 1
        continue
      }
      let escape = bytes[index + 1]
      index += 2
      switch escape {
      case UInt8(ascii: "n"): current.append(0x0A)

      case UInt8(ascii: "t"): current.append(0x09)

      case UInt8(ascii: "r"): current.append(0x0D)

      case UInt8(ascii: "a"): current.append(0x07)

      case UInt8(ascii: "b"): current.append(0x08)

      case UInt8(ascii: "e"), UInt8(ascii: "E"): current.append(0x1B)

      case UInt8(ascii: "f"): current.append(0x0C)

      case UInt8(ascii: "v"): current.append(0x0B)

      case UInt8(ascii: "x"):
        let (value, length) = hexValue(bytes, from: index, maxDigits: 2)
        if length == 0 {
          current += [UInt8(ascii: "\\"), escape]
        } else {
          current.append(UInt8(value))
          index += length
        }

      case UInt8(ascii: "u"), UInt8(ascii: "U"):
        let (value, length) = hexValue(bytes, from: index, maxDigits: escape == UInt8(ascii: "u") ? 4 : 8)
        if length > 0, let scalar = Unicode.Scalar(value) {
          current += Array(String(Character(scalar)).utf8)
          index += length
        } else {
          current += [UInt8(ascii: "\\"), escape]
        }

      case UInt8(ascii: "0") ... UInt8(ascii: "7"):
        var value = UInt32(escape - UInt8(ascii: "0"))
        var length = 0
        while length < 2, index < bytes.count, (UInt8(ascii: "0") ... UInt8(ascii: "7")).contains(bytes[index]) {
          value = value * 8 + UInt32(bytes[index] - UInt8(ascii: "0"))
          index += 1
          length += 1
        }
        current.append(UInt8(truncatingIfNeeded: value))

      case UInt8(ascii: "\\"), UInt8(ascii: "'"), UInt8(ascii: "\""), UInt8(ascii: "?"):
        current.append(escape)

      default:
        current += [UInt8(ascii: "\\"), escape]
      }
    }
    throw .unterminatedQuote
  }

  private static func hexValue(_ bytes: [UInt8], from start: Int, maxDigits: Int) -> (UInt32, Int) {
    var value: UInt32 = 0
    var length = 0
    while length < maxDigits, start + length < bytes.count {
      guard let digit = hexDigit(bytes[start + length]) else { break }
      value = value * 16 + digit
      length += 1
    }
    return (value, length)
  }

  private static func hexDigit(_ byte: UInt8) -> UInt32? {
    switch byte {
    case UInt8(ascii: "0") ... UInt8(ascii: "9"): UInt32(byte - UInt8(ascii: "0"))
    case UInt8(ascii: "a") ... UInt8(ascii: "f"): UInt32(byte - UInt8(ascii: "a") + 10)
    case UInt8(ascii: "A") ... UInt8(ascii: "F"): UInt32(byte - UInt8(ascii: "A") + 10)
    default: nil
    }
  }
}
