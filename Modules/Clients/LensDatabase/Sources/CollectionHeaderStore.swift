import Foundation
import LensFoundation
import SQLiteData

public nonisolated enum CollectionHeaderStore {
  public static func headers(forCollection collectionId: UUID, db: Database) throws -> [OrderedRequestHeader] {
    guard let record = try SavedRequestCollectionHeaderRecord.find(collectionId).fetchOne(db) else { return [] }
    return try JSONDecoder().decode([OrderedRequestHeader].self, from: record.headersData)
  }

  public static func headers(inSpace spaceId: UUID, db: Database) throws -> [UUID: [OrderedRequestHeader]] {
    let records = try SavedRequestCollectionHeaderRecord
      .join(SavedRequestCollection.all) { $0.id.eq($1.id) }
      .where { _, collections in collections.spaceId.eq(spaceId) }
      .select { headers, _ in headers }
      .fetchAll(db)
    var lists = [UUID: [OrderedRequestHeader]]()
    for record in records {
      lists[record.id] = try JSONDecoder().decode([OrderedRequestHeader].self, from: record.headersData)
    }
    return lists
  }

  public static func setHeaders(
    _ headers: [OrderedRequestHeader],
    forCollection collectionId: UUID,
    db: Database,
  ) throws {
    let headers = SharedHeaders.cleaned(headers)
    if let reserved = headers.first(where: { SharedHeaders.isReserved($0.name) }) {
      throw CollectionHeaderError.reservedName(reserved.name)
    }
    let existing = try? Self.headers(forCollection: collectionId, db: db)
    guard headers != existing else { return }
    guard !headers.isEmpty else {
      try SavedRequestCollectionHeaderRecord.find(collectionId).delete().execute(db)
      return
    }
    let record = try SavedRequestCollectionHeaderRecord(id: collectionId, headersData: JSONEncoder().encode(headers))
    try SavedRequestCollectionHeaderRecord.upsert { record }.execute(db)
  }

  public static func inherited(
    inCollection collectionId: UUID,
    ofSpace spaceId: UUID,
    db: Database,
  ) throws -> [InheritedHeader] {
    let lists = try headers(inSpace: spaceId, db: db)
    guard !lists.isEmpty else { return [] }
    return try inherited(inCollection: collectionId, tree: CollectionStore.tree(forSpace: spaceId, db: db), lists: lists)
  }

  public static func inherited(
    inCollection collectionId: UUID,
    tree: CollectionTree,
    lists: [UUID: [OrderedRequestHeader]],
  ) -> [InheritedHeader] {
    SharedHeaders.inherited(from: tree.path(to: collectionId).compactMap { id in
      lists[id].map { (id, $0) }
    })
  }

  public static func inherited(bySavedRequest requestId: UUID, db: Database) throws -> [InheritedHeader] {
    guard
      let request = try SavedRequest.find(requestId).fetchOne(db),
      let collection = try SavedRequestCollection.find(request.collectionId).fetchOne(db)
    else { return [] }
    return try inherited(inCollection: collection.id, ofSpace: collection.spaceId, db: db)
  }
}

public struct InheritedHeadersRequest: FetchKeyRequest {
  public enum Source: Hashable, Sendable {
    case savedRequest(UUID)
    case collection(UUID, spaceID: UUID)
  }

  public struct Row: Equatable, Sendable {
    public var header: InheritedHeader
    public var collectionName: String

    public init(header: InheritedHeader, collectionName: String) {
      self.header = header
      self.collectionName = collectionName
    }
  }

  public let source: Source

  public init(source: Source) {
    self.source = source
  }

  public func fetch(_ db: Database) throws -> [Row] {
    let inherited: [InheritedHeader] =
      switch source {
      case let .savedRequest(id):
        try CollectionHeaderStore.inherited(bySavedRequest: id, db: db)
      case let .collection(id, spaceID):
        try CollectionHeaderStore.inherited(inCollection: id, ofSpace: spaceID, db: db)
      }
    var names = [UUID: String]()
    for id in Set(inherited.map(\.collectionID)) {
      names[id] = try SavedRequestCollection.find(id).fetchOne(db)?.name
    }
    return inherited.map { Row(header: $0, collectionName: names[$0.collectionID] ?? "") }
  }
}

public enum CollectionHeaderError: CatalogError, Equatable, Codable, Sendable {
  case reservedName(String)
  case reservedAuthName(String)

  public func description(in locale: Locale) -> String {
    switch self {
    case let .reservedName(name):
      catalogText(
        "A collection can’t share “\(name)”: Lens sets Host, Content-Length, Transfer-Encoding and Connection for each request.",
        in: locale,
      )

    case let .reservedAuthName(name):
      catalogText(
        "An API key can’t be sent as the header “\(name)”: Lens sets Host, Content-Length, Transfer-Encoding and Connection for each request.",
        in: locale,
      )
    }
  }
}
