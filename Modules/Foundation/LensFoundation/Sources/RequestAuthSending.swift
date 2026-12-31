import Foundation
import ProxyEngine

public nonisolated struct InheritedAuth: Equatable, Sendable, Codable {
  public var auth: RequestAuth
  public var collectionID: UUID
  public var isReplacedByHeader: Bool

  public init(auth: RequestAuth, collectionID: UUID, isReplacedByHeader: Bool = false) {
    self.auth = auth
    self.collectionID = collectionID
    self.isReplacedByHeader = isReplacedByHeader
  }
}

public nonisolated struct RequestInheritance: Equatable, Sendable {
  public var headers: [InheritedHeader]
  public var auth: InheritedAuth?

  public init(headers: [InheritedHeader] = [], auth: InheritedAuth? = nil) {
    self.headers = headers
    self.auth = auth
  }

  public var isEmpty: Bool {
    headers.isEmpty && auth == nil
  }
}

nonisolated extension SharedHeaders {
  public struct Layer: Equatable, Sendable {
    public var collectionID: UUID
    public var headers: [OrderedRequestHeader]
    public var auth: RequestAuth?

    public init(collectionID: UUID, headers: [OrderedRequestHeader] = [], auth: RequestAuth? = nil) {
      self.collectionID = collectionID
      self.headers = headers
      self.auth = auth
    }
  }

  public static func inheritance(from layers: [Layer]) -> RequestInheritance {
    let headers = inherited(from: layers.map { ($0.collectionID, $0.headers) })
    guard let index = layers.lastIndex(where: { $0.auth != nil }), let auth = layers[index].auth else {
      return RequestInheritance(headers: headers)
    }
    let isReplaced = auth.headerName.map { name in
      layers[index...].contains { layer in layer.headers.contains { key($0.name) == key(name) } }
    }
    return RequestInheritance(
      headers: headers,
      auth: InheritedAuth(auth: auth, collectionID: layers[index].collectionID, isReplacedByHeader: isReplaced ?? false),
    )
  }
}

nonisolated extension RepeatableRequest {
  public func inheriting(_ inherited: RequestInheritance) -> RepeatableRequest {
    guard !inherited.isEmpty else { return self }
    let own = Set(headers.map { SharedHeaders.key($0.name) })
    var rows = inherited.headers.filter { !own.contains(SharedHeaders.key($0.name)) }
    var merged = self
    if auth == nil, let candidate = inherited.auth, !candidate.isReplacedByHeader {
      merged.auth = candidate.auth
    }
    if let name = merged.auth?.headerName.map(SharedHeaders.key) {
      if own.contains(name) {
        merged.auth = Optional.none
      } else {
        rows.removeAll { SharedHeaders.key($0.name) == name }
      }
    }
    merged.headers = rows.map { OrderedRequestHeader(name: $0.name, value: $0.value) } + headers
    return merged
  }

  public var attachedAuth: RequestAuth? {
    guard let name = auth?.headerName.map(SharedHeaders.key) else { return auth }
    return headers.contains { SharedHeaders.key($0.name) == name } ? nil : auth
  }

  func attachingAuth(_ values: [String: String]) -> RepeatableRequest {
    guard let auth = auth?.sent else { return self }
    var resolved = self
    resolved.auth = Optional.none
    guard auth.isComplete else { return resolved }
    let filled = auth.mapFields { RequestVariables.substitute($0, values: values) }
    switch filled.addition {
    case nil:
      break

    case let .header(name, value):
      let name = RequestVariables.singleLine(name)
      guard !SharedHeaders.isReserved(name) else { break }
      guard !resolved.headers.contains(where: { SharedHeaders.key($0.name) == SharedHeaders.key(name) }) else { break }
      resolved.headers.insert(OrderedRequestHeader(name: name, value: RequestVariables.singleLine(value)), at: 0)

    case let .query(name, value):
      resolved.urlString = RequestAuthQuery.adding(name: name, value: value, to: resolved.urlString)
    }
    return resolved
  }
}

nonisolated enum RequestAuthQuery {
  /// RFC 3986 2.3: the unreserved characters.
  private static let unreserved: CharacterSet = .init(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
  )

  static func adding(name: String, value: String, to urlString: String) -> String {
    let fragmentStart = urlString.firstIndex(of: "#") ?? urlString.endIndex
    let base = urlString[..<fragmentStart]
    let item = "\(encoded(name))=\(encoded(value))"
    guard let question = base.firstIndex(of: "?") else {
      return "\(base)?\(item)\(urlString[fragmentStart...])"
    }
    let query = base[base.index(after: question)...]
    guard !names(in: urlString).contains(name) else { return urlString }
    let separator = query.isEmpty || query.hasSuffix("&") ? "" : "&"
    return "\(base)\(separator)\(item)\(urlString[fragmentStart...])"
  }

  static func names(in urlString: String) -> [String] {
    let base = urlString.prefix { $0 != "#" }
    guard let question = base.firstIndex(of: "?") else { return [] }
    return base[base.index(after: question)...].split(separator: "&").map { part in
      let name = String(part.prefix { $0 != "=" })
      return name.removingPercentEncoding ?? name
    }
  }

  private static func encoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
  }
}
