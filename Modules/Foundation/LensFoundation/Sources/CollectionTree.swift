import Foundation

public nonisolated struct CollectionTree: Sendable {
  public struct Collection: Sendable, Equatable {
    public var id: UUID
    public var parentID: UUID?
    public var name: String
    public var sortOrder: Int

    public init(id: UUID, parentID: UUID? = nil, name: String = "", sortOrder: Int) {
      self.id = id
      self.parentID = parentID
      self.name = name
      self.sortOrder = sortOrder
    }
  }

  public struct Request: Sendable, Equatable {
    public var id: UUID
    public var collectionID: UUID
    public var sortOrder: Int

    public init(id: UUID, collectionID: UUID, sortOrder: Int) {
      self.id = id
      self.collectionID = collectionID
      self.sortOrder = sortOrder
    }
  }

  public enum Item: Hashable, Sendable, Codable {
    case collection(UUID)
    case request(UUID)
  }

  private let children: [UUID?: [Item]]
  private let hierarchy: FolderHierarchy
  private let collectionsByID: [UUID: Collection]
  private let requestsByID: [UUID: Request]

  public init(collections: [Collection], requests: [Request]) {
    let hierarchy = FolderHierarchy(collections.map { ($0.id, $0.parentID) })
    var keyed = [UUID?: [(item: Item, key: (sortOrder: Int, id: UUID))]]()
    for collection in collections {
      keyed[hierarchy.parent(of: collection.id), default: []]
        .append((.collection(collection.id), (collection.sortOrder, collection.id)))
    }
    for request in requests where hierarchy.contains(request.collectionID) {
      keyed[request.collectionID, default: []].append((.request(request.id), (request.sortOrder, request.id)))
    }
    children = keyed.mapValues { entries in
      entries.sorted { FolderHierarchy.precedes($0.key, $1.key) }.map(\.item)
    }
    self.hierarchy = hierarchy
    collectionsByID = Dictionary(collections.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    requestsByID = Dictionary(requests.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
  }

  public func items(in collectionID: UUID?) -> [Item] {
    children[collectionID] ?? []
  }

  public func requestIDs(in collectionID: UUID) -> [UUID] {
    items(in: collectionID).flatMap { item -> [UUID] in
      switch item {
      case let .collection(id): requestIDs(in: id)
      case let .request(id): [id]
      }
    }
  }

  public func collectionIDs(in collectionID: UUID) -> [UUID] {
    items(in: collectionID).flatMap { item -> [UUID] in
      guard case let .collection(id) = item else {
        return []
      }
      return [id] + collectionIDs(in: id)
    }
  }

  public var collectionIDs: [UUID] {
    collectionsByID.keys.sorted { $0.uuidString < $1.uuidString }
  }

  public func nextSortOrder(in collectionID: UUID?) -> Int {
    (items(in: collectionID).compactMap(sortOrder(of:)).max() ?? -1) + 1
  }

  public func sortOrder(of item: Item) -> Int? {
    switch item {
    case let .collection(id): collectionsByID[id]?.sortOrder
    case let .request(id): requestsByID[id]?.sortOrder
    }
  }

  public func collection(_ id: UUID) -> Collection? {
    collectionsByID[id]
  }

  public func request(_ id: UUID) -> Request? {
    requestsByID[id]
  }

  public func parent(of item: Item) -> UUID? {
    switch item {
    case let .collection(id): hierarchy.parent(of: id)
    case let .request(id): hierarchy.resolved(requestsByID[id]?.collectionID)
    }
  }

  public func collection(_ collectionID: UUID, isInside ancestor: UUID) -> Bool {
    hierarchy.folder(collectionID, isInside: ancestor)
  }
}
