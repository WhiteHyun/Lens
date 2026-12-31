import Foundation

public nonisolated struct CollectionPath: Equatable, Sendable {
  public let collectionID: UUID
  public let names: [String]

  public init(collectionID: UUID, names: [String]) {
    self.collectionID = collectionID
    self.names = names
  }

  public var title: String {
    names.joined(separator: " › ")
  }
}

nonisolated extension CollectionTree {
  public func namedPath(to collectionID: UUID) -> CollectionPath? {
    let names = path(to: collectionID).compactMap { collection($0)?.name }
    return names.isEmpty ? nil : CollectionPath(collectionID: collectionID, names: names)
  }
}
