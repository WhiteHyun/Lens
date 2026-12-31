import Foundation
import LensFoundation

public nonisolated struct RemovedRequests: Codable, Equatable, Sendable {
  public var item: CollectionTree.Item
  public var spaceID: UUID
  public var parentCollectionID: UUID?
  public var index: Int
  public var collections: [SavedRequestCollection]
  public var requests: [SavedRequest]
  public var captures: [SavedRequestCaptureRecord]
  public var requestAuths: [SavedRequestAuthRecord]
  public var unchecked: [SavedRequestUncheckedRecord]
  public var headers: [SavedRequestCollectionHeaderRecord]
  public var collectionAuths: [SavedRequestCollectionAuthRecord]
  public var refreshes: [SavedRequestCollectionRefreshRecord]

  public init(
    item: CollectionTree.Item,
    spaceID: UUID,
    parentCollectionID: UUID? = nil,
    index: Int = 0,
    collections: [SavedRequestCollection] = [],
    requests: [SavedRequest] = [],
    captures: [SavedRequestCaptureRecord] = [],
    requestAuths: [SavedRequestAuthRecord] = [],
    unchecked: [SavedRequestUncheckedRecord] = [],
    headers: [SavedRequestCollectionHeaderRecord] = [],
    collectionAuths: [SavedRequestCollectionAuthRecord] = [],
    refreshes: [SavedRequestCollectionRefreshRecord] = [],
  ) {
    self.item = item
    self.spaceID = spaceID
    self.parentCollectionID = parentCollectionID
    self.index = index
    self.collections = collections
    self.requests = requests
    self.captures = captures
    self.requestAuths = requestAuths
    self.unchecked = unchecked
    self.headers = headers
    self.collectionAuths = collectionAuths
    self.refreshes = refreshes
  }
}
