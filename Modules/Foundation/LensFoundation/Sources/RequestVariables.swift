import Foundation
import ProxyEngine

public nonisolated struct VariableCapture: Identifiable, Codable, Equatable, Sendable {
  public enum Kind: String, Codable, CaseIterable, Sendable {
    case jsonPath = "json"
    case header
    case cookie
  }

  public let id: UUID
  public var variable: String
  public var kind: Kind
  public var expression: String

  public init(id: UUID, variable: String = "", kind: Kind = .jsonPath, expression: String = "") {
    self.id = id
    self.variable = variable
    self.kind = kind
    self.expression = expression
  }

  public var isComplete: Bool {
    RequestVariables.isValidName(variable.trimmingCharacters(in: .whitespaces))
      && !expression.trimmingCharacters(in: .whitespaces).isEmpty
  }

  public var hasReadableExpression: Bool {
    kind != .jsonPath || JSONPath(expression) != nil
  }

  public func value(in response: CapturedResponse) -> String? {
    let expression = expression.trimmingCharacters(in: .whitespaces)
    guard !expression.isEmpty else { return nil }
    switch kind {
    case .jsonPath:
      return response.body.flatMap { JSONPath(expression)?.value(in: $0) }
    case .header:
      return response.headers.first { $0.name.caseInsensitiveCompare(expression) == .orderedSame }?.value
    case .cookie:
      return response.cookie(named: expression)
    }
  }
}

public nonisolated struct CapturedResponse: Equatable, Sendable {
  public var statusCode: Int?
  public var headers: [OrderedRequestHeader]
  public var body: Data?

  public init(statusCode: Int?, headers: [OrderedRequestHeader], body: Data?) {
    self.statusCode = statusCode
    self.headers = headers
    self.body = body
  }

  func cookie(named name: String) -> String? {
    var found: String?
    for header in headers where header.name.caseInsensitiveCompare("Set-Cookie") == .orderedSame {
      let pair = header.value.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
      guard let equals = pair.firstIndex(of: "=") else { continue }
      guard pair[..<equals].trimmingCharacters(in: .whitespaces) == name else { continue }
      var value = pair[pair.index(after: equals)...].trimmingCharacters(in: .whitespaces)
      if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
        value = String(value.dropFirst().dropLast())
      }
      found = value
    }
    return found
  }
}

public nonisolated enum RequestVariables {
  public static func isValidName(_ name: String) -> Bool {
    !name.isEmpty && name.allSatisfy(isNameCharacter)
  }

  static func isNameCharacter(_ character: Character) -> Bool {
    character.isLetter || character.isNumber || character == "_" || character == "-" || character == "."
  }

  public static func names(in text: String) -> [String] {
    var seen = Set<String>()
    return tokens(in: text).compactMap { seen.insert($0.name).inserted ? $0.name : nil }
  }

  public static func variableTokens(in text: String) -> [VariableToken] {
    guard text.contains("{{") else { return [] }
    return tokens(in: text).map { VariableToken(name: $0.name, range: NSRange($0.range, in: text)) }
  }

  public static func substitute(_ text: String, values: [String: String]) -> String {
    substitute(text, values: values) { _, value in value }
  }

  fileprivate static func substitute(
    _ text: String,
    values: [String: String],
    transform: (String.Index, String) -> String,
  ) -> String {
    let tokens = tokens(in: text)
    guard !tokens.isEmpty else { return text }
    var result = ""
    var position = text.startIndex
    for token in tokens {
      guard let value = values[token.name] else { continue }
      result += text[position ..< token.range.lowerBound]
      result += transform(token.range.lowerBound, value)
      position = token.range.upperBound
    }
    result += text[position...]
    return result
  }

  private static let secretNameParts = [
    "token",
    "secret",
    "password",
    "passwd",
    "key",
    "auth",
    "cookie",
    "session",
    "credential",
    "jwt",
  ]

  public static func looksSecret(_ name: String) -> Bool {
    let lower = name.lowercased()
    return secretNameParts.contains { lower.contains($0) }
  }

  static func singleLine(_ value: String) -> String {
    let breaks: Set<Unicode.Scalar> = ["\r", "\n", "\0"]
    return String(String.UnicodeScalarView(value.unicodeScalars.filter { !breaks.contains($0) }))
  }

  fileprivate static func tokens(in text: String) -> [(range: Range<String.Index>, name: String)] {
    var tokens = [(range: Range<String.Index>, name: String)]()
    var searchStart = text.startIndex
    while let open = text.range(of: "{{", range: searchStart ..< text.endIndex) {
      guard let close = text.range(of: "}}", range: open.upperBound ..< text.endIndex) else { break }
      let name = text[open.upperBound ..< close.lowerBound].trimmingCharacters(in: .whitespaces)
      if isValidName(name) {
        tokens.append((open.lowerBound ..< close.upperBound, name))
        searchStart = close.upperBound
      } else {
        searchStart = text.index(after: open.lowerBound)
      }
    }
    return tokens
  }
}

public nonisolated enum RequestFieldEncoding {
  case query
  case form

  private static let queryCharacters: CharacterSet = .init(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
  )
  private static let formCharacters: CharacterSet = .init(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._*"
  )

  public func template(_ text: String, preservingEscapes: Bool = false) -> String {
    func literal(_ value: String) -> String {
      preservingEscapes ? replacement(value) : encode(value)
    }
    guard text.contains("{{") else { return literal(text) }
    var output = ""
    var position = text.startIndex
    for token in RequestVariables.tokens(in: text) {
      output += literal(String(text[position ..< token.range.lowerBound]))
      output += text[token.range]
      position = token.range.upperBound
    }
    return output + literal(String(text[position...]))
  }

  func encode(_ text: String) -> String {
    let allowed = self == .query ? Self.queryCharacters : Self.formCharacters
    let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    return self == .form ? encoded.replacingOccurrences(of: "%20", with: "+") : encoded
  }

  fileprivate func replacement(_ value: String) -> String {
    let encoded = encode(value)
    guard value.contains("%") else { return encoded }
    return encoded.replacingOccurrences(of: "%25([0-9a-fA-F]{2})", with: "%$1", options: .regularExpression)
  }
}

nonisolated extension RepeatableRequest {
  public var variableNames: [String] {
    var parts = [urlString]
    for header in headers {
      parts.append(header.name)
      parts.append(header.value)
    }
    parts += auth?.sent.fields ?? []
    if let text = textBody {
      parts.append(text)
    }
    var seen = Set<String>()
    return parts.flatMap(RequestVariables.names(in:)).filter { seen.insert($0).inserted }
  }

  public func resolvingVariables(_ values: [String: String]) -> RepeatableRequest {
    fillingVariables(values).attachingAuth(values)
  }

  private func fillingVariables(_ values: [String: String]) -> RepeatableRequest {
    guard !values.isEmpty else { return self }
    var resolved = self
    resolved.urlString = fillingURL(values)
    let headerValues = values.mapValues(RequestVariables.singleLine)
    resolved.headers = headers.map {
      OrderedRequestHeader(
        name: RequestVariables.substitute($0.name, values: headerValues),
        value: RequestVariables.substitute($0.value, values: headerValues),
      )
    }
    if let text = textBody, text.contains("{{") {
      let form = text.contains("=") && resolved.hasFormContentType
      let body = RequestVariables.substitute(text, values: values) { _, value in
        form ? RequestFieldEncoding.form.replacement(value) : value
      }
      resolved.body = Data(body.utf8)
    }
    return resolved
  }

  private var hasFormContentType: Bool {
    let header = headers.first { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame }
    let type = header?.value.split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces)
    return type?.lowercased() == "application/x-www-form-urlencoded"
  }

  private func fillingURL(_ values: [String: String]) -> String {
    let end = urlString.firstIndex(of: "#") ?? urlString.endIndex
    guard let start = urlString[..<end].firstIndex(of: "?"), urlString[start ..< end].contains("=") else {
      return RequestVariables.substitute(urlString, values: values)
    }
    return RequestVariables.substitute(urlString, values: values) { index, value in
      (start ..< end).contains(index) ? RequestFieldEncoding.query.replacement(value) : value
    }
  }

  private var textBody: String? {
    body.flatMap { String(data: $0, encoding: .utf8) }
  }
}

nonisolated struct JSONPath: Equatable {
  enum Component: Equatable {
    case key(String)
    case index(Int)
  }

  let components: [Component]

  init(components: [Component]) {
    self.components = components
  }

  init?(_ expression: String) {
    var components = [Component]()
    var rest = Substring(expression.trimmingCharacters(in: .whitespaces))
    if rest.hasPrefix("$") {
      rest = rest.dropFirst()
    } else if !rest.isEmpty, !rest.hasPrefix("."), !rest.hasPrefix("[") {
      rest = "." + rest
    }
    while let first = rest.first {
      if first == "." {
        rest = rest.dropFirst()
        if rest.first == "[" {
          continue
        }
        let key = rest.prefix { $0 != "." && $0 != "[" }
        guard !key.isEmpty else { return nil }
        components.append(.key(String(key)))
        rest = rest.dropFirst(key.count)
      } else if first == "[" {
        rest = rest.dropFirst().drop { $0 == " " }
        if let quote = rest.first, quote == "\"" || quote == "'" {
          rest = rest.dropFirst()
          guard let end = rest.firstIndex(of: quote) else { return nil }
          components.append(.key(String(rest[..<end])))
          rest = rest[rest.index(after: end)...].drop { $0 == " " }
          guard rest.first == "]" else { return nil }
          rest = rest.dropFirst()
        } else {
          guard let close = rest.firstIndex(of: "]"), let index = Int(rest[..<close].trimmingCharacters(in: .whitespaces))
          else { return nil }
          components.append(.index(index))
          rest = rest[rest.index(after: close)...]
        }
      } else {
        return nil
      }
    }
    self.components = components
  }

  func value(in json: Data) -> String? {
    let numbers = JSONNumberSpelling()
    guard
      var node = try? JSONSerialization.jsonObject(with: numbers.protecting(json), options: .fragmentsAllowed)
    else { return nil }
    for component in components {
      switch component {
      case let .key(key):
        guard let object = node as? [String: Any], let next = object[key] else { return nil }
        node = next

      case let .index(index):
        guard let array = node as? [Any] else { return nil }
        let position = index < 0 ? array.count + index : index
        guard array.indices.contains(position) else { return nil }
        node = array[position]
      }
    }
    return Self.text(node, numbers: numbers)
  }

  private static func text(_ node: Any, numbers: JSONNumberSpelling) -> String? {
    switch node {
    case is NSNull:
      return nil

    case let string as String:
      return numbers.number(string) ?? string

    case let number as NSNumber:
      if CFGetTypeID(number) == CFBooleanGetTypeID() {
        return number.boolValue ? "true" : "false"
      }
      return number.stringValue

    default:
      guard
        JSONSerialization.isValidJSONObject(node),
        let data = try? JSONSerialization.data(withJSONObject: node, options: [.sortedKeys, .withoutEscapingSlashes])
      else { return nil }
      return String(data: numbers.restoring(data), encoding: .utf8)
    }
  }
}
