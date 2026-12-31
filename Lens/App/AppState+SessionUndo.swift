import AppFeature
import ComposableArchitecture
import Foundation
import LensDatabase
import SessionsFeature
import ToastUI
import WorkspaceStoreClient

extension SessionUndoClient {
  static func live(_ owner: WeakAppState) -> Self {
    Self { owner.appState?.offerUndo($0, with: $1) }
  }
}

extension AppState {
  fileprivate func offerUndo(_ change: SessionChange, with workspaceStore: WorkspaceStoreClient) {
    let actionName =
      switch change.kind {
      case .archived(nil): String(localized: "Restore Session")
      case .archived: String(localized: "Archive Session")
      case .deleted: String(localized: "Delete Session")
      }
    sessionsUndo.deleted(
      in: change.spaceID,
      Self.message(for: change),
      actionName: actionName,
      restore: { [weak self] in await self?.undo(change, with: workspaceStore) ?? false },
      deleteAgain: { [weak self] in await self?.redo(change, with: workspaceStore) },
    )
  }

  private func undo(_ change: SessionChange, with workspaceStore: WorkspaceStoreClient) async -> Bool {
    do {
      if try await Self.write(change.undo, with: workspaceStore) == .captureRun(found: true) {
        appStore.send(.sessions(.changeUndone(change)))
      }
      return true
    } catch {
      appStore.send(.sessions(.failed(error.localizedDescription)))
      return false
    }
  }

  private func redo(
    _ change: SessionChange,
    with workspaceStore: WorkspaceStoreClient,
  ) async -> DeletionUndo.Restore? {
    guard appStore.sessions.canManage(change.run) else { return nil }
    appStore.send(.sessions(.changeRedone(change)))
    do {
      let result = try await Self.write(change.write, with: workspaceStore)
      if change.kind == .deleted {
        sessionDeleted(change.run.id)
      }
      guard result == .captureRun(found: true) else { return nil }
      return { [weak self] in await self?.undo(change, with: workspaceStore) ?? false }
    } catch {
      let message = error.localizedDescription
      let failure: SessionsFeature.Action =
        change.kind == .deleted ? .deleteFailed(id: change.run.id, message: message) : .failed(message)
      appStore.send(.sessions(failure))
      return nil
    }
  }

  @concurrent
  private static func write(
    _ change: WorkspaceWrite,
    with workspaceStore: WorkspaceStoreClient,
  ) async throws -> WorkspaceWriteResult {
    try await workspaceStore.write(change)
  }

  private static func message(for change: SessionChange) -> String {
    let name = change.run.name
    return switch change.kind {
    case .archived(nil): String(localized: "Restored “\(name)”")
    case .archived: String(localized: "Archived “\(name)”")
    case .deleted: String(localized: "Deleted “\(name)”")
    }
  }
}
