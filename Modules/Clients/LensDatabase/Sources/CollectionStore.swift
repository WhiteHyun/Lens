import Foundation
import LensFoundation
import SQLiteData

public nonisolated enum CollectionStore {
  public struct Removed: Equatable, Sendable, Codable {
    public var requests: Int
    public var collections: Int

    public init(requests: Int, collections: Int) {
      self.requests = requests
      self.collections = collections
    }
  }

  public static func tree(forSpace spaceId: UUID, db: Database) throws -> CollectionTree {
    let collections = try SavedRequestCollection.where { $0.spaceId.eq(spaceId) }.fetchAll(db).map {
      CollectionTree.Collection(id: $0.id, parentID: $0.parentCollectionId, name: $0.name, sortOrder: $0.sortOrder)
    }
    let collectionIDs = collections.map(\.id)
    let rows: [(UUID, UUID, Int)] = try SavedRequest
      .where { $0.collectionId.in(collectionIDs) }
      .select { ($0.id, $0.collectionId, $0.sortOrder) }
      .fetchAll(db)
    let requests = rows.map { CollectionTree.Request(id: $0.0, collectionID: $0.1, sortOrder: $0.2) }
    return CollectionTree(collections: collections, requests: requests)
  }

  public static func createCollection(
    id: UUID,
    name: String,
    parentID: UUID?,
    inSpace spaceId: UUID,
    createdAt: Double = Date.now.timeIntervalSinceReferenceDate,
    db: Database,
  ) throws {
    let tree = try tree(forSpace: spaceId, db: db)
    if let parentID, tree.collection(parentID) == nil {
      throw CollectionsError.collectionUnavailable
    }
    try SavedRequestCollection.insert {
      SavedRequestCollection(
        id: id,
        spaceId: spaceId,
        parentCollectionId: parentID,
        name: name,
        sortOrder: tree.nextSortOrder(in: parentID),
        createdAtTimeInterval: createdAt,
      )
    }
    .execute(db)
  }

  public static func move(
    _ item: CollectionTree.Item,
    toCollection collectionID: UUID?,
    at index: Int,
    inSpace spaceId: UUID,
    db: Database,
  ) throws {
    let tree = try tree(forSpace: spaceId, db: db)
    switch item {
    case let .collection(id):
      guard tree.collection(id) != nil else { throw CollectionsError.collectionUnavailable }
      if let collectionID, tree.collection(collectionID, isInside: id) {
        throw CollectionsError.collectionCannotContainItself
      }

    case let .request(id):
      guard tree.request(id) != nil else { throw CollectionsError.collectionUnavailable }
      guard collectionID != nil else { throw CollectionsError.requestNeedsCollection }
    }
    if let collectionID, tree.collection(collectionID) == nil {
      throw CollectionsError.collectionUnavailable
    }

    let source = tree.parent(of: item)
    var target = tree.items(in: collectionID).filter { $0 != item }
    target.insert(item, at: min(max(index, 0), target.count))
    try store(target, in: collectionID, tree: tree, db: db)
    if source != collectionID {
      try store(tree.items(in: source).filter { $0 != item }, in: source, tree: tree, db: db)
    }
  }

  @discardableResult
  public static func deleteCollection(id: UUID, inSpace spaceId: UUID, db: Database) throws -> Removed {
    let removed = try remove(.collection(id), inSpace: spaceId, db: db)
    return Removed(requests: removed.requests.count, collections: removed.collections.count - 1)
  }

  public static func remove(
    _ item: CollectionTree.Item,
    inSpace spaceId: UUID,
    db: Database,
  ) throws -> RemovedRequests {
    let tree = try tree(forSpace: spaceId, db: db)
    let collectionIDs: [UUID]
    let requestIDs: [UUID]
    switch item {
    case let .collection(id):
      guard tree.collection(id) != nil else { throw CollectionsError.collectionUnavailable }
      collectionIDs = [id] + tree.collectionIDs(in: id)
      requestIDs = tree.requestIDs(in: id)

    case let .request(id):
      guard tree.request(id) != nil else { throw CollectionsError.collectionUnavailable }
      collectionIDs = []
      requestIDs = [id]
    }
    let parent = tree.parent(of: item)
    let siblings = tree.items(in: parent)
    let removed = try RemovedRequests(
      item: item,
      spaceID: spaceId,
      parentCollectionID: parent,
      index: siblings.firstIndex(of: item) ?? 0,
      collections: SavedRequestCollection.where { $0.id.in(collectionIDs) }.fetchAll(db),
      requests: SavedRequest.where { $0.id.in(requestIDs) }.fetchAll(db),
      captures: SavedRequestCaptureRecord.where { $0.id.in(requestIDs) }.fetchAll(db),
      requestAuths: SavedRequestAuthRecord.where { $0.id.in(requestIDs) }.fetchAll(db),
      unchecked: SavedRequestUncheckedRecord.where { $0.id.in(requestIDs) }.fetchAll(db),
      headers: SavedRequestCollectionHeaderRecord.where { $0.id.in(collectionIDs) }.fetchAll(db),
      collectionAuths: SavedRequestCollectionAuthRecord.where { $0.id.in(collectionIDs) }.fetchAll(db),
      refreshes: SavedRequestCollectionRefreshRecord
        .where {
          $0.id.in(collectionIDs) || $0.requestId.in(requestIDs) || $0.loginRequestId.in(requestIDs.map(Optional.some))
        }
        .fetchAll(db),
    )
    try CollectionRefreshStore.forget(requests: requestIDs, db: db)
    try SavedRequest.where { $0.id.in(requestIDs) }.delete().execute(db)
    if !collectionIDs.isEmpty {
      try SavedRequestCollection.where { $0.id.in(collectionIDs) }.delete().execute(db)
      try store(siblings.filter { $0 != item }, in: parent, tree: tree, db: db)
    }
    return removed
  }

  public static func restore(_ removed: RemovedRequests, db: Database) throws {
    let before = try tree(forSpace: removed.spaceID, db: db)
    var parent = removed.parentCollectionID
    switch removed.item {
    case let .collection(id):
      guard before.collection(id) == nil else { return }
      if let collection = parent, before.collection(collection) == nil {
        parent = nil
      }

    case let .request(id):
      guard before.request(id) == nil else { return }
      guard let collection = parent, before.collection(collection) != nil else {
        throw CollectionsError.collectionUnavailable
      }
    }
    for collection in removed.collections {
      try SavedRequestCollection.upsert { collection }.execute(db)
    }
    for request in removed.requests {
      try SavedRequest.upsert { request }.execute(db)
    }
    for capture in removed.captures {
      try SavedRequestCaptureRecord.upsert { capture }.execute(db)
    }
    for auth in removed.requestAuths {
      try SavedRequestAuthRecord.upsert { auth }.execute(db)
    }
    for rows in removed.unchecked {
      try SavedRequestUncheckedRecord.upsert { rows }.execute(db)
    }
    for header in removed.headers {
      try SavedRequestCollectionHeaderRecord.upsert { header }.execute(db)
    }
    for auth in removed.collectionAuths {
      try SavedRequestCollectionAuthRecord.upsert { auth }.execute(db)
    }

    let tree = try tree(forSpace: removed.spaceID, db: db)
    for refresh in removed.refreshes where tree.collection(refresh.id) != nil {
      if let kept = try SavedRequestCollectionRefreshRecord.find(refresh.id).fetchOne(db) {
        guard kept.requestId == refresh.requestId, kept.loginRequestId == nil else { continue }
      }
      try SavedRequestCollectionRefreshRecord.upsert { refresh }.execute(db)
    }
    var items = tree.items(in: parent).filter { $0 != removed.item }
    let isInItsPlace = parent == removed.parentCollectionID
    items.insert(removed.item, at: isInItsPlace ? min(max(removed.index, 0), items.count) : items.count)
    try store(items, in: parent, tree: tree, db: db)
  }

  public static func normalizeSortOrders(inSpace spaceId: UUID, db: Database) throws {
    let tree = try tree(forSpace: spaceId, db: db)
    for parent in [nil] + tree.collectionIDs.map(Optional.some) {
      for (position, item) in tree.items(in: parent).enumerated() where tree.sortOrder(of: item) != position {
        switch item {
        case let .collection(id):
          try SavedRequestCollection.find(id).update { $0.sortOrder = position }.execute(db)
        case let .request(id):
          try SavedRequest.find(id).update { $0.sortOrder = position }.execute(db)
        }
      }
    }
  }

  private static func store(
    _ items: [CollectionTree.Item],
    in collectionID: UUID?,
    tree: CollectionTree,
    db: Database,
  ) throws {
    for (position, item) in items.enumerated() {
      switch item {
      case let .collection(id):
        guard
          let collection = tree.collection(id),
          collection.parentID != collectionID || collection.sortOrder != position
        else { continue }
        try SavedRequestCollection.find(id)
          .update {
            $0.parentCollectionId = collectionID
            $0.sortOrder = position
          }
          .execute(db)

      case let .request(id):
        guard
          let collectionID,
          let request = tree.request(id),
          request.collectionID != collectionID || request.sortOrder != position
        else { continue }
        try SavedRequest.find(id)
          .update {
            $0.collectionId = collectionID
            $0.sortOrder = position
          }
          .execute(db)
      }
    }
  }

  public static func nextCollectionSortOrder(spaceId: UUID, db: Database) throws -> Int {
    try tree(forSpace: spaceId, db: db).nextSortOrder(in: nil)
  }

  public static func nextRequestSortOrder(collectionId: UUID, db: Database) throws -> Int {
    let lastRequest = try SavedRequest
      .where { $0.collectionId.eq(collectionId) }
      .select { $0.sortOrder.max() }
      .fetchOne(db) ?? nil
    let lastCollection = try SavedRequestCollection
      .where { $0.parentCollectionId.eq(collectionId) }
      .select { $0.sortOrder.max() }
      .fetchOne(db) ?? nil
    return max(lastRequest ?? -1, lastCollection ?? -1) + 1
  }
}

public enum CollectionsError: CatalogError, Equatable, Codable, Sendable {
  case collectionUnavailable
  case collectionCannotContainItself
  case requestNeedsCollection
  case invalidRequest

  public func description(in locale: Locale) -> String {
    switch self {
    case .collectionUnavailable:
      catalogText("The selected collection is no longer available in this Space.", in: locale)
    case .collectionCannotContainItself:
      catalogText("A collection can't move into itself or a collection inside it.", in: locale)
    case .requestNeedsCollection:
      catalogText("Requests are saved in a collection. Choose a collection to move it into.", in: locale)
    case .invalidRequest:
      catalogText("Enter a name and a valid HTTP or HTTPS URL.", in: locale)
    }
  }
}
