import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import StructuredQueries

@Selection
public struct SavedRequestSummary: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var defaultName: String {
    RepeatableRequest.defaultName(method: method, urlString: urlString)
  }

  public var outlineName: String {
    name == defaultName ? String(name.dropFirst(method.count + 1)) : name
  }

  public let collectionId: UUID
  public let name: String
  public let method: String
  public let urlString: String
  public let sortOrder: Int
  public let createdAtTimeInterval: Double
  public let headersData: Data

  public var headerNames: [String] {
    ((try? JSONDecoder().decode([OrderedRequestHeader].self, from: headersData)) ?? []).map(\.name)
  }

  public func writesHeader(_ name: String) -> Bool {
    let isPlain = name.utf8
      .allSatisfy { $0 == 0x2D || $0 == 0x5F || (0x30 ... 0x39).contains($0) || ($0 | 0x20 >= 0x61 && $0 | 0x20 <= 0x7A) }
    if isPlain, String(decoding: headersData, as: UTF8.self).range(of: name, options: .caseInsensitive) == nil {
      return false
    }
    return SharedHeaders.isOverridden(name, by: headerNames)
  }
}

public struct CollectionsRequest: FetchKeyRequest {
  public struct Value: Equatable, Sendable {
    public var collections: [SavedRequestCollection] = []
    public var requests: [SavedRequestSummary] = []
    public var environmentNames: [String] = []
    public var headers: [UUID: [OrderedRequestHeader]] = [:]
    public var refreshRequests: [UUID: UnauthorizedRefresh.Setting] = [:]
    public var auths: [UUID: RequestAuth] = [:]
    public var requestAuths: [UUID: RequestAuth] = [:]
    public var requestsWithCaptures: Set<UUID> = []
    public var templateVariables: TemplateVariables?

    public init(
      collections: [SavedRequestCollection] = [],
      requests: [SavedRequestSummary] = [],
      environmentNames: [String] = [],
      headers: [UUID: [OrderedRequestHeader]] = [:],
      refreshRequests: [UUID: UnauthorizedRefresh.Setting] = [:],
      auths: [UUID: RequestAuth] = [:],
      requestAuths: [UUID: RequestAuth] = [:],
      requestsWithCaptures: Set<UUID> = [],
      templateVariables: TemplateVariables? = nil,
    ) {
      self.collections = collections
      self.requests = requests
      self.environmentNames = environmentNames
      self.headers = headers
      self.refreshRequests = refreshRequests
      self.auths = auths
      self.requestAuths = requestAuths
      self.requestsWithCaptures = requestsWithCaptures
      self.templateVariables = templateVariables
    }
  }

  public let spaceId: UUID

  public init(spaceId: UUID) {
    self.spaceId = spaceId
  }

  public func sidebarPreview(_ db: Database) throws -> Value {
    let folders = try SavedRequestCollection
      .where { $0.spaceId.eq(spaceId) }
      .order { ($0.sortOrder, $0.createdAtTimeInterval, $0.id) }
      .fetchAll(db)
    let rows = try SavedRequest
      .join(SavedRequestCollection.all) { $0.collectionId.eq($1.id) }
      .where { _, folder in folder.spaceId.eq(spaceId) }
      .order { row, _ in (row.sortOrder, row.createdAtTimeInterval, row.id) }
      .select { row, _ in (row.id, row.collectionId, row.name, row.method, row.sortOrder) }
      .fetchAll(db)
    return Value(collections: folders, requests: rows.map { row in
      SavedRequestSummary(
        id: row.0,
        collectionId: row.1,
        name: row.2,
        method: row.3,
        urlString: "",
        sortOrder: row.4,
        createdAtTimeInterval: 0,
        headersData: Data(),
      )
    })
  }

  public func fetch(_ db: Database) throws -> Value {
    try Value(
      collections: SavedRequestCollection
        .where { $0.spaceId.eq(spaceId) }
        .order { ($0.sortOrder, $0.createdAtTimeInterval, $0.id) }
        .fetchAll(db),
      requests: SavedRequest
        .join(SavedRequestCollection.all) { $0.collectionId.eq($1.id) }
        .where { _, savedRequestCollections in savedRequestCollections.spaceId.eq(spaceId) }
        .order { savedRequests, _ in
          (savedRequests.sortOrder, savedRequests.createdAtTimeInterval, savedRequests.id)
        }
        .select { savedRequests, _ in
          SavedRequestSummary.Columns(
            id: savedRequests.id,
            collectionId: savedRequests.collectionId,
            name: savedRequests.name,
            method: savedRequests.method,
            urlString: savedRequests.urlString,
            sortOrder: savedRequests.sortOrder,
            createdAtTimeInterval: savedRequests.createdAtTimeInterval,
            headersData: savedRequests.headersData,
          )
        }
        .fetchAll(db),
      environmentNames: RequestEnvironmentStore.environments(inSpace: spaceId, db: db).map(\.name),
      headers: (try? CollectionHeaderStore.headers(inSpace: spaceId, db: db)) ?? [:],
      refreshRequests: (try? CollectionRefreshStore.settings(inSpace: spaceId, db: db)) ?? [:],
      auths: (try? RequestAuthStore.collectionAuths(inSpace: spaceId, db: db)) ?? [:],
      requestAuths: (try? RequestAuthStore.requestAuths(inSpace: spaceId, db: db)) ?? [:],
      requestsWithCaptures: (try? CollectionRefreshStore.requestsWithCaptures(inSpace: spaceId, db: db)) ?? [],
      templateVariables: try? RequestVariableStore.templateVariables(inSpace: spaceId, db: db),
    )
  }
}

public struct CollectionEditor: Identifiable, Equatable, Sendable {
  public enum Mode: Equatable, Sendable {
    case create
    case rename
    case renameRequest
  }

  var selection: CollectionsSelection {
    mode == .renameRequest ? .request(id) : .collection(id)
  }

  public let id: UUID
  public let mode: Mode
  public var name: String
  public var parentID: UUID?
  public var originalName: String
  public var isSaving = false

  public init(id: UUID, mode: Mode, name: String, parentID: UUID? = nil, originalName: String = "") {
    self.id = id
    self.mode = mode
    self.name = name
    self.parentID = parentID
    self.originalName = originalName
  }
}

public enum CollectionsSelection: Hashable, Sendable {
  case collection(UUID)
  case request(UUID)
}
