import SwiftUI

@MainActor
public final class DeletionUndo {
  public typealias Restore = @MainActor () async -> Bool

  private final class Deletion {
    let scope: UUID
    let message: String?
    let actionName: String
    var restore: Restore
    let deleteAgain: @MainActor () async -> Restore?

    init(
      scope: UUID,
      message: String?,
      actionName: String,
      restore: @escaping Restore,
      deleteAgain: @escaping @MainActor () async -> Restore?,
    ) {
      self.scope = scope
      self.message = message
      self.actionName = actionName
      self.restore = restore
      self.deleteAgain = deleteAgain
    }
  }

  static let limit = 20

  public private(set) var scope: UUID?

  private let topic: Toast.Topic
  private let toasts: ToastCenter
  private var deletions: [Deletion] = []
  private var undone: [Deletion] = []
  private weak var offered: Deletion?

  private var page: UUID?
  private weak var undoManager: UndoManager?

  public init(topic: Toast.Topic, toasts: ToastCenter = .shared) {
    self.topic = topic
    self.toasts = toasts
  }

  public func deleted(
    in scope: UUID,
    _ message: String?,
    actionName: String,
    restore: @escaping Restore,
    deleteAgain: @escaping @MainActor () async -> Restore?,
  ) {
    forgetUndone()
    let deletion = Deletion(
      scope: scope,
      message: message,
      actionName: actionName,
      restore: restore,
      deleteAgain: deleteAgain,
    )
    addStep(for: deletion)
    keep(deletion)
  }

  public func scopeChanged(to scope: UUID) {
    guard scope != self.scope else { return }
    takeStepsBack()
    closeToast()
    self.scope = scope
    addSteps()
  }

  private func keep(_ deletion: Deletion) {
    deletions.append(deletion)
    if
      deletions.count(where: { $0.scope == deletion.scope }) > Self.limit,
      let oldest = deletions.firstIndex(where: { $0.scope == deletion.scope }) {
      undoManager?.removeAllActions(withTarget: deletions.remove(at: oldest))
    }
    guard let message = deletion.message, scope == nil || deletion.scope == scope else { return }
    offered = deletion
    toasts.show(message, topic: topic, action: String(localized: "Undo")) { [weak self] in
      self?.undoButtonTapped(deletion)
    }
    AccessibilityNotification.Announcement(message).post()
  }

  private func stepTaken(_ deletion: Deletion, in undoManager: UndoManager) {
    register(deletion, in: undoManager)
    if deletions.contains(where: { $0 === deletion }) {
      undone.append(deletion)
      restore(deletion)
    } else {
      undone.removeAll { $0 === deletion }
      deleteAgain(deletion)
    }
  }

  private func undoButtonTapped(_ deletion: Deletion) {
    guard deletions.contains(where: { $0 === deletion }) else { return }
    if let undoManager, deletions.last === deletion, undoManager.undoActionName == deletion.actionName {
      undoManager.undo()
    }
    if deletions.contains(where: { $0 === deletion }) {
      undoManager?.removeAllActions(withTarget: deletion)
      restore(deletion)
    }
  }

  private func restore(_ deletion: Deletion) {
    deletions.removeAll { $0 === deletion }
    if offered === deletion {
      closeToast()
    }
    Task.immediate {
      guard await !deletion.restore() else { return }
      await Task.yield()
      undone.removeAll { $0 === deletion }
      undoManager?.removeAllActions(withTarget: deletion)
      deletions.append(deletion)
      addStep(for: deletion)
    }
  }

  private func deleteAgain(_ deletion: Deletion) {
    Task.immediate {
      if let restore = await deletion.deleteAgain() {
        deletion.restore = restore
        keep(deletion)
      } else {
        undoManager?.removeAllActions(withTarget: deletion)
      }
    }
  }

  func pageShown(_ page: UUID, undoManager: UndoManager?) {
    takeStepsBack()
    self.page = page
    self.undoManager = undoManager
    addSteps()
  }

  func pageLeft(_ page: UUID) {
    guard self.page == page else { return }
    takeStepsBack()
    self.page = nil
    undoManager = nil
  }

  private func addSteps() {
    deletions.forEach(addStep)
  }

  private func takeStepsBack() {
    for deletion in deletions {
      undoManager?.removeAllActions(withTarget: deletion)
    }
    forgetUndone()
  }

  private func forgetUndone() {
    for deletion in undone {
      undoManager?.removeAllActions(withTarget: deletion)
    }
    undone = []
  }

  private func addStep(for deletion: Deletion) {
    guard let undoManager, deletion.scope == scope else { return }
    let groupsByEvent = undoManager.groupsByEvent
    undoManager.groupsByEvent = false
    undoManager.beginUndoGrouping()
    register(deletion, in: undoManager)
    undoManager.endUndoGrouping()
    undoManager.groupsByEvent = groupsByEvent
  }

  private func register(_ deletion: Deletion, in undoManager: UndoManager) {
    undoManager.registerUndo(withTarget: deletion) { [weak self, weak undoManager, deletion] _ in
      if let self, let undoManager {
        stepTaken(deletion, in: undoManager)
      }
    }
    undoManager.setActionName(deletion.actionName)
  }

  private func closeToast() {
    guard offered != nil else { return }
    offered = nil
    for toast in toasts.queue.toasts where toast.topic == topic {
      toasts.dismiss(toast.id)
    }
  }
}

public struct DeletionUndoSteps: View {
  private let undo: DeletionUndo
  private let isCovered: Bool

  private struct Place: Equatable {
    let undoManager: ObjectIdentifier?
    let isCovered: Bool
  }

  @Environment(\.undoManager) private var undoManager
  @State private var page: UUID = .init()

  public init(_ undo: DeletionUndo, isCovered: Bool) {
    self.undo = undo
    self.isCovered = isCovered
  }

  public var body: some View {
    let place = Place(undoManager: undoManager.map { ObjectIdentifier($0) }, isCovered: isCovered)
    Color.clear
      .onChange(of: place, initial: true) { undo.pageShown(page, undoManager: isCovered ? nil : undoManager) }
      .onDisappear { undo.pageLeft(page) }
  }
}
