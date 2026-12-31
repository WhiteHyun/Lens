import CoreTransferable
import Foundation
import ProxyEngine
import UniformTypeIdentifiers

public nonisolated struct OrderedRequestHeader: Codable, Equatable, Sendable {
  public var name: String
  public var value: String

  public init(name: String, value: String) {
    self.name = name
    self.value = value
  }
}

public nonisolated struct RepeatableRequest: Identifiable, Equatable, Sendable, Codable {
  public enum Source: Equatable, Sendable, Codable {
    case new
    case transaction
    case saved(UUID)
  }

  public let id: UUID
  public var source: Source
  public var name: String
  public var method: String
  public var urlString: String
  public var headers: [OrderedRequestHeader]
  public var body: Data?
  public var captures: [VariableCapture]
  public var auth: RequestAuth?
  public var unchecked: UncheckedRows

  public init(
    id: UUID,
    source: Source,
    name: String,
    method: String,
    urlString: String,
    headers: [OrderedRequestHeader] = [],
    body: Data? = nil,
    captures: [VariableCapture] = [],
    auth: RequestAuth? = nil,
    unchecked: UncheckedRows = .init(),
  ) {
    self.id = id
    self.source = source
    self.name = name
    self.method = method
    self.urlString = urlString
    self.headers = headers
    self.body = body
    self.captures = captures
    self.auth = auth
    self.unchecked = unchecked
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case source
    case name
    case method
    case urlString
    case headers
    case body
    case captures
    case auth
    case unchecked
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      id: container.decode(UUID.self, forKey: .id),
      source: container.decode(Source.self, forKey: .source),
      name: container.decode(String.self, forKey: .name),
      method: container.decode(String.self, forKey: .method),
      urlString: container.decode(String.self, forKey: .urlString),
      headers: container.decode([OrderedRequestHeader].self, forKey: .headers),
      body: container.decodeIfPresent(Data.self, forKey: .body),
      captures: container.decodeIfPresent([VariableCapture].self, forKey: .captures) ?? [],
      auth: try? container.decodeIfPresent(RequestAuth.self, forKey: .auth),
      unchecked: (try? container.decodeIfPresent(UncheckedRows.self, forKey: .unchecked)) ?? UncheckedRows(),
    )
  }

  public init(from transaction: HttpTransaction) {
    let path = transaction.url.path.isEmpty ? "/" : transaction.url.path
    self.init(
      id: transaction.id,
      source: .transaction,
      name: "\(transaction.method) \(path)",
      method: transaction.method,
      urlString: transaction.url.absoluteString,
      headers: transaction.requestHeaders.map(OrderedRequestHeader.init),
      body: transaction.requestBody,
    )
  }

  public init(curl: CurlCommandParser.Request, id: UUID) {
    self.init(
      id: id,
      source: .new,
      name: Self.defaultName(method: curl.method, urlString: curl.url),
      method: curl.method,
      urlString: curl.url,
      headers: curl.headers.map { OrderedRequestHeader(name: $0.name, value: $0.value) },
      body: curl.body,
    )
  }

  public static func defaultName(method: String, urlString: String) -> String {
    let path = URLComponents(string: urlString)?.path ?? ""
    return "\(method) \(path.isEmpty ? "/" : path)"
  }

  public static func hasAddress(_ urlString: String) -> Bool {
    !["", "http://", "https://"].contains(urlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
  }

  public var url: URL? {
    guard
      let url = URL(string: urlString),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = url.host() ?? url.host,
      !host.isEmpty
    else { return nil }
    return url
  }

  public var requestHeaderPairs: [(String, String)] {
    headers.map { ($0.name, $0.value) }
  }
}

public typealias EditRepeatRequest = RepeatableRequest

public nonisolated struct HeaderField: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var name: String
  public var value: String
  public var enabled: Bool

  public init(id: UUID, name: String = "", value: String = "", enabled: Bool = true) {
    self.id = id
    self.name = name
    self.value = value
    self.enabled = enabled
  }
}

extension OrderedRequestHeader {
  fileprivate init(_ name: String, _ value: String) {
    self.init(name: name, value: value)
  }
}

public nonisolated struct CapturedRequestDrag: Codable, Transferable {
  public let id: UUID
  public let ids: [UUID]
  public let spaceID: UUID

  public init(id: UUID, ids: [UUID], spaceID: UUID) {
    self.id = id
    self.ids = ids
    self.spaceID = spaceID
  }

  public static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(contentType: UTType(exportedAs: "com.whitehyun.lens.chat-request"))
      .visibility(.ownProcess)
  }
}
