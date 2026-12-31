import Foundation
import ProxyEngine

public nonisolated struct TrafficValueSelection: Equatable, Sendable {
  public var kind: TrafficVariableSource.Kind
  public var expression: String?
  public var suggestedName: String
  public var value: String

  public init(kind: TrafficVariableSource.Kind, expression: String?, suggestedName: String, value: String) {
    self.kind = kind
    self.expression = expression
    self.suggestedName = suggestedName
    self.value = value
  }

  public init(kind: TrafficVariableSource.Kind, name: String, value: String) {
    var value = value
    let isCookie = kind == .requestCookie || kind == .responseCookie
    if isCookie, value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
      value = String(value.dropFirst().dropLast())
    }
    self.init(
      kind: kind,
      expression: name,
      suggestedName: TrafficVariablePick.suggestedName(for: kind, named: name),
      value: value,
    )
  }

  public init?(kind: TrafficVariableSource.Kind, location: JSONLocation, in json: Data) {
    guard let value = location.value(in: json) else { return nil }
    self.init(
      kind: kind,
      expression: location.expression,
      suggestedName: TrafficVariablePick.suggestedName(for: kind, named: location.lastKey ?? ""),
      value: value,
    )
  }
}

public nonisolated struct TrafficVariablePick: Equatable, Sendable, Identifiable {
  public let id: UUID
  public var selection: TrafficValueSelection
  public var host: String
  public var path: String
  public var isSentByLens: Bool
  public var completedAt: Double?

  public init(
    id: UUID,
    selection: TrafficValueSelection,
    host: String,
    path: String,
    isSentByLens: Bool = false,
    completedAt: Double? = nil,
  ) {
    self.id = id
    self.selection = selection
    self.host = host
    self.path = path
    self.isSentByLens = isSentByLens
    self.completedAt = completedAt
  }

  public var scheme: (scheme: String, credentials: String)? {
    selection.kind.isHeader ? TrafficVariableSource.schemeAndCredentials(of: selection.value) : nil
  }

  public static func suggestedName(for kind: TrafficVariableSource.Kind, named name: String) -> String {
    if kind.isHeader, name.caseInsensitiveCompare("Authorization") == .orderedSame {
      return "token"
    }
    let cleaned = String(name.map { RequestVariables.isValidName(String($0)) ? $0 : "_" })
      .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    return cleaned.isEmpty ? "value" : cleaned
  }
}

public nonisolated struct JSONLocation: Hashable, Sendable {
  public enum Component: Hashable, Sendable {
    case key(String)
    case index(Int)
  }

  public var components: [Component]

  public init(_ components: [Component]) {
    self.components = components
  }

  public var expression: String? {
    var path = "$"
    for component in components {
      switch component {
      case let .index(index):
        path += "[\(index)]"

      case let .key(key):
        if !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) {
          path += ".\(key)"
        } else if !key.contains("\"") {
          path += "[\"\(key)\"]"
        } else if !key.contains("'") {
          path += "['\(key)']"
        } else {
          return nil
        }
      }
    }
    return path
  }

  public var lastKey: String? {
    for component in components.reversed() {
      if case let .key(key) = component {
        return key
      }
    }
    return nil
  }

  public func value(in json: Data) -> String? {
    JSONPath(components: components.map {
      switch $0 {
      case let .key(key): .key(key)
      case let .index(index): .index(index)
      }
    })
    .value(in: json)
  }

  public static func lines(ofPrettyJSON lines: [String]) -> [JSONLocation?] {
    var result = [JSONLocation?](repeating: nil, count: lines.count)
    var containers = [Int?]()
    var prefix = [Component]()
    for (number, raw) in lines.enumerated() {
      var line = Substring(raw.trimmingCharacters(in: .whitespaces))
      guard let first = line.first else { continue }
      if first == "}" || first == "]" {
        guard !containers.isEmpty else { return unreadable(lines) }
        containers.removeLast()
        if !prefix.isEmpty {
          prefix.removeLast()
        }
        continue
      }
      var location: [Component]?
      if let innermost = containers.last {
        if let index = innermost {
          containers[containers.count - 1] = index + 1
          location = prefix + [.index(index)]
        } else {
          guard let member = member(of: line) else { return unreadable(lines) }
          line = member.value
          location = prefix + [.key(member.key)]
        }
        result[number] = location.map(JSONLocation.init)
      }
      if line.last == "," {
        line = line.dropLast()
      }
      if line == "{" || line == "[" {
        containers.append(line == "[" ? 0 : nil)
        prefix = location ?? []
      }
    }
    return result
  }

  private static func unreadable(_ lines: [String]) -> [JSONLocation?] {
    [JSONLocation?](repeating: nil, count: lines.count)
  }

  public static func member(of line: Substring) -> (key: String, value: Substring)? {
    guard line.first == "\"" else { return nil }
    let start = line.index(after: line.startIndex)
    var index = start
    var isEscaped = false
    var hasEscape = false
    while index < line.endIndex {
      let character = line[index]
      if isEscaped {
        isEscaped = false
      } else if character == "\\" {
        isEscaped = true
        hasEscape = true
      } else if character == "\"" {
        break
      }
      index = line.index(after: index)
    }
    guard index < line.endIndex else { return nil }
    let key: String
    if hasEscape {
      let literal = Data(line[...index].utf8)
      guard let read = try? JSONSerialization.jsonObject(with: literal, options: .fragmentsAllowed) as? String else {
        return nil
      }
      key = read
    } else {
      key = String(line[start ..< index])
    }
    let rest = line[line.index(after: index)...].drop { $0 == " " }
    guard rest.first == ":" else { return nil }
    return (key, rest.dropFirst().drop { $0 == " " })
  }
}

nonisolated extension CapturedExchange {
  public init(_ row: TrafficRow) {
    self.init(row, requestBody: nil, response: row.statusCode.map { _ in
      CapturedResponse(
        statusCode: row.modifiedResponse?.statusCode ?? row.statusCode,
        headers: (row.modifiedResponse?.headers ?? row.responseHeaders ?? [])
          .map { OrderedRequestHeader(name: $0.0, value: $0.1) },
        body: nil,
      )
    })
  }

  public init(_ bodies: TrafficBodies) {
    let row = bodies.row
    func header(_ name: String) -> String? {
      row.requestHeaders.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
    }
    let contentType = header("Content-Type")
    let decoded = HTTPBodyDecoder.inspect(
      bodyData: bodies.requestBody,
      contentType: ContentType(from: contentType),
      contentTypeHeader: contentType,
      contentEncodingHeader: header("Content-Encoding"),
    )
    self.init(
      row,
      requestBody: decoded?.renderableData ?? bodies.requestBody,
      response: CapturedResponse(bodies) ?? CapturedExchange(row).response,
    )
  }

  private init(_ row: TrafficRow, requestBody: Data?, response: CapturedResponse?) {
    self.init(
      host: row.host,
      url: row.url,
      requestHeaders: row.requestHeaders.map { OrderedRequestHeader(name: $0.0, value: $0.1) },
      requestBody: requestBody,
      response: response,
      isSentByLens: row.isSentByLens,
      completedAt: row.completionTime?.timeIntervalSinceReferenceDate,
    )
  }
}
