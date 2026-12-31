import AppFeature
import CollectionsFeature
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import ToastUI

extension DeletedRequestsClient {
  static func live(_ owner: WeakAppState) -> Self {
    Self { owner.appState?.offerUndo($0, by: $1) }
  }
}

extension AppState {
  fileprivate func offerUndo(_ deleted: DeletedRequests, by deletion: RequestDeletion) {
    let removed = deleted.removed
    let actionName =
      switch removed.item {
      case .collection: String(localized: "Delete Collection")
      case .request: String(localized: "Delete Request")
      }
    collectionsUndo.deleted(
      in: removed.spaceID,
      Self.message(for: removed),
      actionName: actionName,
      restore: { [weak self] in await self?.restore(deleted, by: deletion) ?? false },
      deleteAgain: { [weak self] in await self?.deleteAgain(removed.item, inSpace: removed.spaceID, by: deletion) },
    )
  }

  private func current(_ deletion: RequestDeletion, inSpace spaceID: UUID) -> RequestDeletion {
    guard let teamWorkspace, teamWorkspace.id == spaceID else { return deletion }
    return deletion.writing(with: teamWorkspace.writer)
  }

  private func restore(_ deleted: DeletedRequests, by deletion: RequestDeletion) async -> Bool {
    let deletion = current(deletion, inSpace: deleted.removed.spaceID)
    do {
      let commit = try await deletion.restore(deleted.removed)
      appStore.send(.collections(.restored(deleted, commit)))
      return commit.isSaved
    } catch {
      let message = deletion.failureMessage(for: error, inSpace: deleted.removed.spaceID)
      appStore.send(.collections(.mutationFailed(message)))
      return (error as? CollectionsError) == .collectionUnavailable
    }
  }

  private func deleteAgain(
    _ item: CollectionTree.Item,
    inSpace spaceID: UUID,
    by deletion: RequestDeletion,
  ) async -> DeletionUndo.Restore? {
    let deletion = current(deletion, inSpace: spaceID)
    let shown = appStore.collections.shown(in: item)
    do {
      let (removed, commit) = try await deletion.delete(item, inSpace: spaceID)
      let collections = removed.collections.map(\.id)
      appStore.send(.collections(.mutationFinished(.deleted(collections), commit, spaceId: spaceID)))
      guard commit.isSaved else { return nil }
      let deleted = DeletedRequests(removed, shown: shown)
      return { [weak self] in await self?.restore(deleted, by: deletion) ?? false }
    } catch CollectionsError.collectionUnavailable {
      return nil
    } catch {
      appStore.send(.collections(.mutationFailed(deletion.failureMessage(for: error, inSpace: spaceID))))
      return nil
    }
  }

  private static func message(for removed: RemovedRequests) -> String {
    switch removed.item {
    case let .request(id):
      let name = removed.requests.first { $0.id == id }?.name ?? ""
      return String(localized: "Deleted “\(name)”")

    case let .collection(id):
      let name = removed.collections.first { $0.id == id }?.name ?? ""
      return switch removed.requests.count {
      case 0: String(localized: "Deleted “\(name)”")
      case 1: String(localized: "Deleted “\(name)” and 1 request")
      default: String(localized: "Deleted “\(name)” and \(String(removed.requests.count)) requests")
      }
    }
  }
}
