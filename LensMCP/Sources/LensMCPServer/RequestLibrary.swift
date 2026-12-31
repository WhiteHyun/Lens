import Foundation
import ProxyEngine

public struct RequestLibrary: Sendable, Equatable {
  public var spaceName: String
  public var canEdit: Bool
  public var collections: [RequestCollection]
  public var environments: [RequestEnvironment]
  public var activeEnvironmentID: UUID?

  public init(
    spaceName: String,
    canEdit: Bool,
    collections: [RequestCollection] = [],
    environments: [RequestEnvironment] = [],
    activeEnvironmentID: UUID? = nil,
  ) {
    self.spaceName = spaceName
    self.canEdit = canEdit
    self.collections = collections
    self.environments = environments
    self.activeEnvironmentID = activeEnvironmentID
  }

  public var activeEnvironment: RequestEnvironment? {
    activeEnvironmentID.flatMap { id in environments.first { $0.id == id } }
  }

  public func environment(named name: String) -> RequestEnvironment? {
    environments
      .filter { $0.name.compare(name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }
      .min { $0.id.uuidString < $1.id.uuidString }
  }

  public func request(id: UUID) -> SavedRequestRecord? {
    collections.lazy.flatMap(\.requests).first { $0.id == id }
  }

  public func collection(id: UUID) -> RequestCollection? {
    collections.first { $0.id == id }
  }
}

public struct RequestCollection: Sendable, Equatable {
  public var id: UUID
  public var parentID: UUID?
  public var name: String
  public var requests: [SavedRequestRecord]
  public var headers: [OrderedHeader]
  public var inheritedHeaders: [InheritedRequestHeader]
  public var refreshRequestID: UUID?
  public var loginRequestID: UUID?
  public var inheritedRefresh: InheritedRefreshRequest?
  public var auth: RequestAuth?
  public var inheritedAuth: InheritedRequestAuth?

  public init(
    id: UUID,
    parentID: UUID? = nil,
    name: String,
    requests: [SavedRequestRecord],
    headers: [OrderedHeader] = [],
    inheritedHeaders: [InheritedRequestHeader] = [],
    refreshRequestID: UUID? = nil,
    loginRequestID: UUID? = nil,
    inheritedRefresh: InheritedRefreshRequest? = nil,
    auth: RequestAuth? = nil,
    inheritedAuth: InheritedRequestAuth? = nil,
  ) {
    self.id = id
    self.parentID = parentID
    self.name = name
    self.requests = requests
    self.headers = headers
    self.inheritedHeaders = inheritedHeaders
    self.refreshRequestID = refreshRequestID
    self.loginRequestID = loginRequestID
    self.inheritedRefresh = inheritedRefresh
    self.auth = auth
    self.inheritedAuth = inheritedAuth
  }
}

public struct InheritedRefreshRequest: Sendable, Equatable {
  public var requestID: UUID
  public var loginRequestID: UUID?
  public var collectionID: UUID

  public init(requestID: UUID, loginRequestID: UUID? = nil, collectionID: UUID) {
    self.requestID = requestID
    self.loginRequestID = loginRequestID
    self.collectionID = collectionID
  }
}

public struct InheritedRequestAuth: Sendable, Equatable {
  public var auth: RequestAuth
  public var collectionID: UUID
  public var isReplacedByHeader: Bool

  public init(auth: RequestAuth, collectionID: UUID, isReplacedByHeader: Bool = false) {
    self.auth = auth
    self.collectionID = collectionID
    self.isReplacedByHeader = isReplacedByHeader
  }
}

public struct InheritedRequestHeader: Sendable, Equatable {
  public var name: String
  public var value: String
  public var collectionID: UUID

  public init(name: String, value: String, collectionID: UUID) {
    self.name = name
    self.value = value
    self.collectionID = collectionID
  }
}

public enum CollectionItemRef: Sendable, Equatable {
  case request(UUID)
  case collection(UUID)
}

public struct RequestEnvironment: Sendable, Equatable {
  public var id: UUID
  public var name: String

  public init(id: UUID, name: String) {
    self.id = id
    self.name = name
  }
}

public struct DeletedEnvironment: Sendable, Equatable {
  public var environment: RequestEnvironment
  public var valueCount: Int

  public init(environment: RequestEnvironment, valueCount: Int) {
    self.environment = environment
    self.valueCount = valueCount
  }
}

public struct DeletedCollection: Sendable, Equatable {
  public var collection: RequestCollection
  public var requestCount: Int
  public var collectionCount: Int

  public init(collection: RequestCollection, requestCount: Int, collectionCount: Int) {
    self.collection = collection
    self.requestCount = requestCount
    self.collectionCount = collectionCount
  }
}

public struct SavedRequestRecord: Sendable, Equatable {
  public var id: UUID
  public var collectionID: UUID
  public var name: String
  public var method: String
  public var url: String
  public var headers: [OrderedHeader]
  public var body: Data?
  public var auth: RequestAuth?
  public var saveFromResponse: [SaveFromResponseRule]
  public var unchecked: UncheckedRequestRows

  public init(
    id: UUID,
    collectionID: UUID,
    name: String,
    method: String,
    url: String,
    headers: [OrderedHeader] = [],
    body: Data? = nil,
    auth: RequestAuth? = nil,
    saveFromResponse: [SaveFromResponseRule] = [],
    unchecked: UncheckedRequestRows = .init(),
  ) {
    self.id = id
    self.collectionID = collectionID
    self.name = name
    self.method = method
    self.url = url
    self.headers = headers
    self.body = body
    self.auth = auth
    self.saveFromResponse = saveFromResponse
    self.unchecked = unchecked
  }
}

public struct UncheckedRequestRows: Sendable, Equatable {
  public var query: [OrderedHeader]
  public var headers: [OrderedHeader]
  public var form: [OrderedHeader]

  public init(query: [OrderedHeader] = [], headers: [OrderedHeader] = [], form: [OrderedHeader] = []) {
    self.query = query
    self.headers = headers
    self.form = form
  }
}

public struct SaveFromResponseRule: Sendable, Equatable {
  public enum Source: String, Sendable, CaseIterable {
    case json
    case header
    case cookie
  }

  public var id: UUID
  public var variable: String
  public var source: Source
  public var expression: String

  public init(id: UUID, variable: String, source: Source, expression: String) {
    self.id = id
    self.variable = variable
    self.source = source
    self.expression = expression
  }
}
