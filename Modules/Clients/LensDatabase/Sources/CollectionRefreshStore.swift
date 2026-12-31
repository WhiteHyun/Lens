import Foundation
import LensFoundation
import SQLiteData

public nonisolated enum CollectionRefreshStore {
  public struct Named: Equatable, Sendable {
    public let target: UnauthorizedRefresh.Target
    public let name: String
    public let loginName: String?

    public init(target: UnauthorizedRefresh.Target, name: String, loginName: String? = nil) {
      self.target = target
      self.name = name
      self.loginName = loginName
    }
  }

  public static func settings(inSpace spaceId: UUID, db: Database) throws -> [UUID: UnauthorizedRefresh.Setting] {
    let records = try SavedRequestCollectionRefreshRecord
      .join(SavedRequestCollection.all) { $0.id.eq($1.id) }
      .where { _, collections in collections.spaceId.eq(spaceId) }
      .select { refreshes, _ in refreshes }
      .fetchAll(db)
    return Dictionary(
      records.map { ($0.id, UnauthorizedRefresh.Setting(requestID: $0.requestId, loginID: $0.loginRequestId)) },
      uniquingKeysWith: { first, _ in first },
    )
  }

  public static func requestsWithCaptures(inSpace spaceId: UUID, db: Database) throws -> Set<UUID> {
    try Set(
      SavedRequestCaptureRecord
        .join(SavedRequest.all) { $0.id.eq($1.id) }
        .join(SavedRequestCollection.all) { _, requests, collections in requests.collectionId.eq(collections.id) }
        .where { _, _, collections in collections.spaceId.eq(spaceId) }
        .select { captures, _, _ in captures.id }
        .fetchAll(db)
    )
  }

  public static func setRequest(_ requestId: UUID?, forCollection collectionId: UUID, db: Database) throws {
    let existing = try SavedRequestCollectionRefreshRecord.find(collectionId).fetchOne(db)
    guard existing?.requestId != requestId else { return }
    guard let requestId else {
      try SavedRequestCollectionRefreshRecord.find(collectionId).delete().execute(db)
      return
    }
    let login = existing?.loginRequestId
    let record = SavedRequestCollectionRefreshRecord(
      id: collectionId,
      requestId: requestId,
      loginRequestId: login == requestId ? nil : login,
    )
    try SavedRequestCollectionRefreshRecord.upsert { record }.execute(db)
  }

  public static func setLogin(_ loginId: UUID?, forCollection collectionId: UUID, db: Database) throws {
    guard
      var record = try SavedRequestCollectionRefreshRecord.find(collectionId).fetchOne(db),
      record.loginRequestId != loginId, record.requestId != loginId
    else { return }
    record.loginRequestId = loginId
    try SavedRequestCollectionRefreshRecord.upsert { record }.execute(db)
  }

  public static func forget(requests requestIds: [UUID], db: Database) throws {
    guard !requestIds.isEmpty else { return }
    try SavedRequestCollectionRefreshRecord.where { $0.requestId.in(requestIds) }.delete().execute(db)
    let ids = requestIds.map(Optional.some)
    try SavedRequestCollectionRefreshRecord
      .where { $0.loginRequestId.in(ids) }
      .update { $0.loginRequestId = #bind(nil) }
      .execute(db)
  }

  public static func refresh(
    forRequest requestId: UUID?,
    inCollection collectionId: UUID,
    ofSpace spaceId: UUID,
    db: Database,
  ) throws -> Named? {
    let settings = try settings(inSpace: spaceId, db: db)
    guard !settings.isEmpty else { return nil }
    let tree = try CollectionStore.tree(forSpace: spaceId, db: db)
    return try refresh(forRequest: requestId, inCollection: collectionId, tree: tree, settings: settings, db: db)
  }

  public static func refresh(
    forRequest requestId: UUID?,
    inCollection collectionId: UUID,
    tree: CollectionTree,
    settings: [UUID: UnauthorizedRefresh.Setting],
    db: Database,
  ) throws -> Named? {
    let target = UnauthorizedRefresh.target(
      forRequest: requestId,
      path: tree.path(to: collectionId),
      settings: settings,
    )
    guard
      let target, tree.request(target.requestID) != nil,
      let saved = try SavedRequest.find(target.requestID).fetchOne(db)
    else { return nil }
    var loginName: String?
    if let login = target.loginID, tree.request(login) != nil {
      loginName = try SavedRequest.find(login).fetchOne(db)?.name
    }
    return Named(
      target: UnauthorizedRefresh.Target(
        requestID: target.requestID,
        loginID: loginName == nil ? nil : target.loginID,
        collectionID: target.collectionID,
      ),
      name: saved.name,
      loginName: loginName,
    )
  }

  public static func refresh(bySavedRequest requestId: UUID, db: Database) throws -> Named? {
    guard
      let request = try SavedRequest.find(requestId).fetchOne(db),
      let collection = try SavedRequestCollection.find(request.collectionId).fetchOne(db)
    else { return nil }
    return try refresh(forRequest: requestId, inCollection: collection.id, ofSpace: collection.spaceId, db: db)
  }
}

public struct InheritedRefreshRequest: FetchKeyRequest {
  public struct Row: Equatable, Sendable {
    public let requestID: UUID
    public let requestName: String
    public let loginName: String?
    public let collectionID: UUID
    public let collectionName: String

    public init(
      requestID: UUID,
      requestName: String,
      loginName: String? = nil,
      collectionID: UUID,
      collectionName: String,
    ) {
      self.requestID = requestID
      self.requestName = requestName
      self.loginName = loginName
      self.collectionID = collectionID
      self.collectionName = collectionName
    }
  }

  public let source: InheritedHeadersRequest.Source

  public init(source: InheritedHeadersRequest.Source) {
    self.source = source
  }

  public func fetch(_ db: Database) throws -> Row? {
    let named: CollectionRefreshStore.Named? =
      switch source {
      case let .savedRequest(id):
        try CollectionRefreshStore.refresh(bySavedRequest: id, db: db)
      case let .collection(id, spaceID):
        try CollectionRefreshStore.refresh(forRequest: nil, inCollection: id, ofSpace: spaceID, db: db)
      }
    guard let named else { return nil }
    return try Row(
      requestID: named.target.requestID,
      requestName: named.name,
      loginName: named.loginName,
      collectionID: named.target.collectionID,
      collectionName: SavedRequestCollection.find(named.target.collectionID).fetchOne(db)?.name ?? "",
    )
  }
}
