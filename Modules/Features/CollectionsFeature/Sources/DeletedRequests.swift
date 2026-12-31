import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SpaceAccessClient
import WorkspaceStoreClient

public struct DeletedRequests: Equatable, Sendable {
  public struct Shown: Equatable, Sendable {
    public var selection: CollectionsSelection?
    public var expanded: Set<UUID> = []
  }

  public var removed: RemovedRequests
  public var shown: Shown

  public init(_ removed: RemovedRequests, shown: Shown) {
    self.removed = removed
    self.shown = shown
  }
}

extension CollectionsFeature.State {
  public func shown(in item: CollectionTree.Item) -> DeletedRequests.Shown {
    let tree = tree
    var inside = Set<UUID>()
    if case let .collection(id) = item {
      inside = Set([id] + tree.collectionIDs(in: id))
    }
    var shown = DeletedRequests.Shown(expanded: expandedCollectionIDs.intersection(inside))
    switch selection {
    case let .collection(id) where inside.contains(id): shown.selection = selection
    case let .request(id) where item == .request(id) || request(id).map { inside.contains($0.collectionId) } == true:
      shown.selection = selection
    default: break
    }
    return shown
  }
}

public struct RequestDeletion: Sendable {
  private let workspaceStore: WorkspaceStoreClient
  private let spaceAccess: SpaceAccessClient

  public init(workspaceStore: WorkspaceStoreClient, spaceAccess: SpaceAccessClient) {
    self.workspaceStore = workspaceStore
    self.spaceAccess = spaceAccess
  }

  public func writing(with workspaceStore: WorkspaceStoreClient) -> Self {
    Self(workspaceStore: workspaceStore, spaceAccess: spaceAccess)
  }

  @MainActor
  public func delete(
    _ item: CollectionTree.Item,
    inSpace spaceID: UUID,
  ) async throws -> (RemovedRequests, WorkspaceMutationCommit) {
    guard case let .requestsRemoved(removed) = try await write(.removeRequests(item, spaceID: spaceID), spaceID) else {
      throw CollectionsError.collectionUnavailable
    }
    return await (removed, spaceAccess.commit(in: spaceID))
  }

  @MainActor
  public func restore(_ removed: RemovedRequests) async throws -> WorkspaceMutationCommit {
    _ = try await write(.restoreRequests(removed), removed.spaceID)
    return await spaceAccess.commit(in: removed.spaceID)
  }

  @MainActor
  public func failureMessage(for error: any Error, inSpace spaceID: UUID) -> String {
    spaceAccess.failureMessage(for: error, in: spaceID)
  }

  @MainActor
  private func write(_ change: WorkspaceWrite, _ spaceID: UUID) async throws -> WorkspaceWriteResult {
    let access = spaceAccess.access(spaceID)
    guard access.canPersistWorkspaceChanges else { throw WorkspaceMutationError(access: access) }
    return try await workspaceStore.write(change)
  }
}

public struct DeletedRequestsClient: Sendable {
  public var offerUndo: @MainActor @Sendable (_ deleted: DeletedRequests, _ deletion: RequestDeletion) -> Void

  public init(offerUndo: @escaping @MainActor @Sendable (DeletedRequests, RequestDeletion) -> Void) {
    self.offerUndo = offerUndo
  }
}

extension DeletedRequestsClient: TestDependencyKey {
  public static let testValue: Self = .init { _, _ in }
}

extension DependencyValues {
  public var deletedRequests: DeletedRequestsClient {
    get { self[DeletedRequestsClient.self] }
    set { self[DeletedRequestsClient.self] = newValue }
  }
}
