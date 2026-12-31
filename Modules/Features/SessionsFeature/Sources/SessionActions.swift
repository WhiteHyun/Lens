import ComposableArchitecture
import LensDatabase
import SwiftUI

public struct SessionActions: View {
  let store: StoreOf<SessionsFeature>
  let run: CaptureRunSummary
  let isOpened: Bool

  public init(store: StoreOf<SessionsFeature>, run: CaptureRunSummary, isOpened: Bool = false) {
    self.store = store
    self.run = run
    self.isOpened = isOpened
  }

  public var body: some View {
    let canManage = store.state.canManage(run)
    if !isOpened {
      Button("Open") { store.send(.openButtonTapped(run.id)) }
        .disabled(!store.state.canOpen(run))
    }
    if canManage {
      if !isOpened {
        Button("Rename") { store.send(.renameButtonTapped(run.id)) }
      }
      Button("Edit Details…") { store.send(.editDetailsButtonTapped(run.id)) }
      Divider()
      Button(run.isPinned ? "Unpin" : "Pin") { store.send(.pinButtonTapped(run.id)) }
      Button(run.archivedAt == nil ? "Archive" : "Restore") { store.send(.archiveButtonTapped(run.id)) }
    }
    Button("Export HAR…") { store.send(.exportButtonTapped(run.id)) }
      .disabled(run.completedAt == nil)
    if canManage {
      Divider()
      Button(store.state.asksBeforeDeleting(run) ? "Delete…" : "Delete", role: .destructive) {
        store.send(.deleteButtonTapped(run.id))
      }
    }
  }
}
