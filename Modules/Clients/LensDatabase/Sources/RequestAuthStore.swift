import Foundation
import LensFoundation
import ProxyEngine
import SQLiteData

public nonisolated enum RequestAuthStore {
  public static func auth(forCollection collectionId: UUID, db: Database) throws -> RequestAuth? {
    try SavedRequestCollectionAuthRecord.find(collectionId).fetchOne(db).flatMap { decoded($0.authData) }
  }

  public static func auth(forRequest requestId: UUID, db: Database) throws -> RequestAuth? {
    try SavedRequestAuthRecord.find(requestId).fetchOne(db).flatMap { decoded($0.authData) }
  }

  public static func collectionAuths(inSpace spaceId: UUID, db: Database) throws -> [UUID: RequestAuth] {
    let records = try SavedRequestCollectionAuthRecord
      .join(SavedRequestCollection.all) { $0.id.eq($1.id) }
      .where { _, collections in collections.spaceId.eq(spaceId) }
      .select { auths, _ in auths }
      .fetchAll(db)
    var auths = [UUID: RequestAuth]()
    for record in records {
      auths[record.id] = decoded(record.authData)
    }
    return auths
  }

  public static func requestAuths(inSpace spaceId: UUID, db: Database) throws -> [UUID: RequestAuth] {
    let records = try SavedRequestAuthRecord
      .join(SavedRequest.all) { $0.id.eq($1.id) }
      .join(SavedRequestCollection.all) { _, requests, collections in requests.collectionId.eq(collections.id) }
      .where { _, _, collections in collections.spaceId.eq(spaceId) }
      .select { auths, _, _ in auths }
      .fetchAll(db)
    var auths = [UUID: RequestAuth]()
    for record in records {
      auths[record.id] = decoded(record.authData)
    }
    return auths
  }

  public static func setAuth(_ auth: RequestAuth?, forCollection collectionId: UUID, db: Database) throws {
    let existing = try SavedRequestCollectionAuthRecord.find(collectionId).fetchOne(db)
    guard let data = try change(to: auth, from: existing?.authData) else { return }
    if let data {
      try SavedRequestCollectionAuthRecord.upsert { SavedRequestCollectionAuthRecord(id: collectionId, authData: data) }
        .execute(db)
    } else {
      try SavedRequestCollectionAuthRecord.find(collectionId).delete().execute(db)
    }
  }

  public static func setAuth(_ auth: RequestAuth?, forRequest requestId: UUID, db: Database) throws {
    let existing = try SavedRequestAuthRecord.find(requestId).fetchOne(db)
    guard let data = try change(to: auth, from: existing?.authData) else { return }
    if let data {
      try SavedRequestAuthRecord.upsert { SavedRequestAuthRecord(id: requestId, authData: data) }.execute(db)
    } else {
      try SavedRequestAuthRecord.find(requestId).delete().execute(db)
    }
  }

  public static func inheritance(
    inCollection collectionId: UUID,
    ofSpace spaceId: UUID,
    db: Database,
  ) throws -> RequestInheritance {
    let lists = try CollectionHeaderStore.headers(inSpace: spaceId, db: db)
    let auths = try collectionAuths(inSpace: spaceId, db: db)
    guard !lists.isEmpty || !auths.isEmpty else { return RequestInheritance() }
    return try inheritance(
      inCollection: collectionId,
      tree: CollectionStore.tree(forSpace: spaceId, db: db),
      lists: lists,
      auths: auths,
    )
  }

  public static func inheritance(
    inCollection collectionId: UUID,
    tree: CollectionTree,
    lists: [UUID: [OrderedRequestHeader]],
    auths: [UUID: RequestAuth],
  ) -> RequestInheritance {
    SharedHeaders.inheritance(from: tree.path(to: collectionId).map { id in
      SharedHeaders.Layer(collectionID: id, headers: lists[id] ?? [], auth: auths[id])
    })
  }

  public static func inheritance(bySavedRequest requestId: UUID, db: Database) throws -> RequestInheritance {
    guard
      let request = try SavedRequest.find(requestId).fetchOne(db),
      let collection = try SavedRequestCollection.find(request.collectionId).fetchOne(db)
    else { return RequestInheritance() }
    return try inheritance(inCollection: collection.id, ofSpace: collection.spaceId, db: db)
  }

  fileprivate static func name(ofCollection id: UUID, db: Database) throws -> String {
    try SavedRequestCollection.find(id).fetchOne(db)?.name ?? ""
  }

  private static func decoded(_ data: Data) -> RequestAuth? {
    try? JSONDecoder().decode(RequestAuth.self, from: data)
  }

  private static func change(to auth: RequestAuth?, from existing: Data?) throws -> Data?? {
    let current = existing.flatMap(decoded)
    guard let auth else {
      return existing != nil && current != nil ? .some(nil) : nil
    }
    if case let .apiKey(name, _, .header) = auth, SharedHeaders.isReserved(name) {
      throw CollectionHeaderError.reservedAuthName(name.trimmingCharacters(in: .whitespaces))
    }
    guard auth != current else { return nil }
    return try .some(JSONEncoder.sorted.encode(auth))
  }
}

public struct InheritedAuthRequest: FetchKeyRequest {
  public struct Row: Equatable, Sendable {
    public var auth: InheritedAuth
    public var collectionName: String

    public init(auth: InheritedAuth, collectionName: String) {
      self.auth = auth
      self.collectionName = collectionName
    }
  }

  public let source: InheritedHeadersRequest.Source

  public init(source: InheritedHeadersRequest.Source) {
    self.source = source
  }

  public func fetch(_ db: Database) throws -> Row? {
    let inheritance =
      switch source {
      case let .savedRequest(id):
        try RequestAuthStore.inheritance(bySavedRequest: id, db: db)
      case let .collection(id, spaceID):
        try RequestAuthStore.inheritance(inCollection: id, ofSpace: spaceID, db: db)
      }
    guard let auth = inheritance.auth else { return nil }
    return try Row(auth: auth, collectionName: RequestAuthStore.name(ofCollection: auth.collectionID, db: db))
  }
}
