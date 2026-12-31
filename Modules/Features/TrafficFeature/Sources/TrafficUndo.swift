import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import SwiftUI
import ToastUI

struct RemovedTrafficSelection: Equatable {
  let spaceID: UUID
  let row: UUID?
  let isOpen: Bool
  let rows: TrafficListSelectionModel?
  var comparison: RequestPair?

  var someRequest: UUID? {
    row ?? rows?.ids.first
  }
}

@MainActor
@Observable
public final class TrafficUndo {
  struct Core {
    var clear: @MainActor (_ ids: Set<UUID>?, _ removal: UUID) async -> TrafficRemovalResult?
    var delete: @MainActor (_ ids: Set<UUID>, _ removal: UUID) async -> TrafficRemovalResult?
    var restore: @MainActor (_ removal: UUID) async -> Bool
  }

  private final class Removal {
    enum Kind {
      case clear
      case delete
    }

    let kind: Kind
    let emptiesCapture: Bool
    var requests: [UUID]
    var count: Int
    var id: UUID = .init()
    var expires: ContinuousClock.Instant = .now
    var selection: RemovedTrafficSelection?

    init(_ kind: Kind, of requests: [UUID], emptiesCapture: Bool) {
      self.kind = kind
      self.emptiesCapture = emptiesCapture
      self.requests = requests
      count = requests.count
    }

    var actionName: String {
      switch kind {
      case .clear: String(localized: "Clear Traffic")
      case .delete: requests.count == 1 ? String(localized: "Delete Request") : String(localized: "Delete Requests")
      }
    }
  }

  private let capture: TrafficStore
  private let store: StoreOf<TrafficFeature>
  private let core: Core
  private let toasts: ToastCenter
  private let lifetime: Duration
  private let showsCapture: @MainActor () -> Bool

  private var removals: [Removal] = []
  @ObservationIgnored private var undone: [Removal] = []
  @ObservationIgnored private var offered: UUID?
  @ObservationIgnored private var expiry: Task<Void, Never>?

  @ObservationIgnored private var page: UUID?
  @ObservationIgnored private weak var undoManager: UndoManager?
  @ObservationIgnored private weak var tools: TrafficTools?

  @ObservationIgnored public var isPageCovered = false {
    didSet {
      guard isPageCovered != oldValue else { return }
      if isPageCovered {
        takeStepsBack()
      } else {
        addSteps()
      }
    }
  }

  init(
    capture: TrafficStore,
    store: StoreOf<TrafficFeature>,
    core: Core,
    toasts: ToastCenter,
    lifetime: Duration = TrafficStore.removedLifetime,
    showsCapture: @escaping @MainActor () -> Bool = { true },
  ) {
    self.capture = capture
    self.store = store
    self.core = core
    self.toasts = toasts
    self.lifetime = lifetime
    self.showsCapture = showsCapture
  }

  public convenience init(
    capture: TrafficStore,
    store: StoreOf<TrafficFeature>,
    core: @escaping @MainActor () -> (any CoreClient)?,
    showsCapture: @escaping @MainActor () -> Bool,
  ) {
    self.init(
      capture: capture,
      store: store,
      core: Core(
        clear: { await core()?.clearTraffic($0, removal: $1) },
        delete: { await core()?.deleteTransactions($0, removal: $1) },
        restore: { await core()?.restoreTraffic($0) ?? false },
      ),
      toasts: .shared,
      showsCapture: showsCapture,
    )
  }

  public var keepsRequests: Bool {
    !removals.isEmpty
  }

  public func clear(_ page: TrafficPage = .wholeCapture) {
    let requests = capture.transactions.filter(page.holds).map(\.id)
    guard !requests.isEmpty || keepsRequests else { return }
    dropAll()
    guard !requests.isEmpty else {
      clearForGood()
      return
    }
    let removal = Removal(.clear, of: requests, emptiesCapture: requests.count == capture.transactions.count)
    addStep(for: removal)
    let ids = page.isWholeCapture ? nil : Set(requests)
    remove(removal) { [core] id in await core.clear(ids, id) }
  }

  public func delete(_ requests: Set<UUID>) {
    let requests = capture.transactions.map(\.id).filter(requests.contains)
    guard !requests.isEmpty else { return }
    forgetUndone()
    let removal = Removal(.delete, of: requests, emptiesCapture: requests.count == capture.transactions.count)
    addStep(for: removal)
    remove(removal) { [core] id in await core.delete(Set(requests), id) }
  }

  public func forget() {
    dropAll()
    closeStaleToast()
  }

  private func clearForGood() {
    Task.immediate {
      if await core.clear([], UUID()) != nil {
        show(String(localized: "Cleared for good"))
      }
      closeStaleToast()
    }
  }

  private func remove(_ removal: Removal, by call: @escaping @MainActor (UUID) async -> TrafficRemovalResult?) {
    let id = UUID()
    removal.id = id
    removal.expires = .now + lifetime
    removal.selection = selection(in: removal.requests)
    tools?.returningSelection = nil
    removals.append(removal)
    scheduleExpiry()
    deselect(removal)
    Task.immediate {
      let result = await call(id)
      guard removal.id == id else { return }
      if let result {
        removal.count = result.requests + result.connections
      }
      if removals.contains(where: { $0 === removal }) {
        removed(removal, result)
      }
      closeStaleToast()
    }
  }

  private func removed(_ removal: Removal, _ result: TrafficRemovalResult?) {
    guard let result, removal.count > 0 else {
      drop(removal)
      return
    }
    let index = removals.firstIndex { $0 === removal } ?? removals.startIndex
    removals[...index].filter { !result.restorable.contains($0.id) }.forEach(drop)
    let isKept = removals.contains { $0 === removal }
    show(Self.message(for: removal.kind, result), offering: isKept ? removal : nil)
  }

  private func stepTaken(_ removal: Removal, in undoManager: UndoManager) {
    register(removal, in: undoManager)
    if removals.contains(where: { $0 === removal }) {
      undone.append(removal)
      bringBack(removal)
    } else {
      undone.removeAll { $0 === removal }
      removeAgain(removal)
    }
  }

  private func undoButtonTapped(_ removal: Removal) {
    guard removals.contains(where: { $0 === removal }) else { return }
    if let undoManager, removals.last === removal, undoManager.undoActionName == removal.actionName {
      undoManager.undo()
    }
    if removals.contains(where: { $0 === removal }) {
      undoManager?.removeAllActions(withTarget: removal)
      bringBack(removal)
    }
  }

  private func bringBack(_ removal: Removal) {
    removals.removeAll { $0 === removal }
    scheduleExpiry()
    closeStaleToast()
    if removal.selection?.spaceID == store.activeSpaceId {
      tools?.returningSelection = removal.selection
    }
    let id = removal.id
    Task.immediate {
      guard await !core.restore(id), removal.id == id else { return }
      undone.removeAll { $0 === removal }
      undoManager?.removeAllActions(withTarget: removal)
      tools?.returningSelection = nil
      tools?.forget(removal.requests)
      show(String(localized: "These requests are gone for good"), kind: .failure)
    }
  }

  private func removeAgain(_ removal: Removal) {
    let restored = capture.transactions.prefix(removal.count)
    if removal.emptiesCapture, let first = restored.first, let last = restored.last, first.id == removal.requests.first {
      removal.requests = restored.map(\.id)
      tools?.willClearAgain(from: first.id, upTo: last.sequenceNumber)
    }
    let ids = Set(removal.requests)
    switch removal.kind {
    case .clear: remove(removal) { [core] id in await core.clear(ids, id) }
    case .delete: remove(removal) { [core] id in await core.delete(ids, id) }
    }
  }

  private func drop(_ removal: Removal) {
    removals.removeAll { $0 === removal }
    undoManager?.removeAllActions(withTarget: removal)
    tools?.forget(removal.requests)
    scheduleExpiry()
  }

  private func dropAll() {
    removals.forEach(drop)
    forgetUndone()
  }

  private func forgetUndone() {
    for removal in undone {
      undoManager?.removeAllActions(withTarget: removal)
    }
    undone = []
  }

  private func scheduleExpiry() {
    expiry?.cancel()
    expiry = removals.first.map { oldest in
      let time = oldest.expires
      return Task { [weak self] in
        try? await Task.sleep(until: time, clock: .continuous)
        guard !Task.isCancelled, let self else { return }
        removals.filter { $0.expires <= .now }.forEach(drop)
        closeStaleToast()
      }
    }
  }

  private func selection(in requests: [UUID]) -> RemovedTrafficSelection? {
    guard showsCapture() else { return nil }
    var rows = tools?.listSelection
    if let selected = rows, selected.ids.count < 2 || !selected.ids.isSubset(of: requests) {
      rows = nil
    }
    let comparison = store.comparison.flatMap { $0.ids == rows?.ids ? $0 : nil }
    let row = store.selectedTransactionId.flatMap { requests.contains($0) ? $0 : comparison?.newer }
    guard row != nil || rows != nil else { return nil }
    return RemovedTrafficSelection(
      spaceID: store.activeSpaceId,
      row: row,
      isOpen: store.isDockOpen && row != nil,
      rows: rows,
      comparison: comparison,
    )
  }

  private func deselect(_ removal: Removal) {
    guard showsCapture() else { return }
    if let pair = store.comparison, !pair.ids.isSubset(of: removal.requests) {
      return
    }
    let selected = store.selectedTransactionId
    if let selected, !removal.requests.contains(selected) {
      return
    }
    switch removal.kind {
    case .clear:
      store.send(.selectionChanged(nil))

    case .delete:
      if selected != nil {
        store.send(.selectionChanged(nil), animation: DetailPresentation.dockSpring)
      }
    }
  }

  func pageShown(_ page: UUID, undoManager: UndoManager?, tools: TrafficTools?) {
    takeStepsBack()
    self.page = page
    self.undoManager = undoManager
    self.tools = tools
    tools?.canComeBack = { [weak self] request in
      guard let self else { return false }
      return (removals + undone).contains { $0.requests.contains(request) }
    }
    addSteps()
  }

  func pageLeft(_ page: UUID) {
    guard self.page == page else { return }
    takeStepsBack()
    self.page = nil
    undoManager = nil
  }

  private func addSteps() {
    removals.forEach(addStep)
  }

  private func takeStepsBack() {
    for removal in removals {
      undoManager?.removeAllActions(withTarget: removal)
    }
    forgetUndone()
  }

  private func addStep(for removal: Removal) {
    guard let undoManager, !isPageCovered else { return }
    let groupsByEvent = undoManager.groupsByEvent
    undoManager.groupsByEvent = false
    undoManager.beginUndoGrouping()
    register(removal, in: undoManager)
    undoManager.endUndoGrouping()
    undoManager.groupsByEvent = groupsByEvent
  }

  private func register(_ removal: Removal, in undoManager: UndoManager) {
    undoManager.registerUndo(withTarget: removal) { [weak self, weak undoManager, removal] _ in
      if let self, let undoManager {
        stepTaken(removal, in: undoManager)
      }
    }
    undoManager.setActionName(removal.actionName)
  }

  private func show(_ message: String, kind: Toast.Kind = .success, offering removal: Removal? = nil) {
    offered = removal?.id
    if let removal {
      toasts.show(message, kind: kind, topic: .removedTraffic, action: String(localized: "Undo")) { [weak self] in
        self?.undoButtonTapped(removal)
      }
    } else {
      toasts.show(message, kind: kind, topic: .removedTraffic)
    }
    AccessibilityNotification.Announcement(message).post()
  }

  private func closeStaleToast() {
    guard let offered, !removals.contains(where: { $0.id == offered }) else { return }
    self.offered = nil
    for toast in toasts.queue.toasts where toast.topic == .removedTraffic {
      toasts.dismiss(toast.id)
    }
  }

  private static func message(for kind: Removal.Kind, _ result: TrafficRemovalResult) -> String {
    let requests = TrafficListView.requestsLabel(result.requests)
    let connections = UninspectedHostsGuide.connectionsLabel(result.connections)
    guard result.requests == 0 || result.connections == 0 else {
      return switch kind {
      case .clear: String(localized: "Cleared \(requests) and \(connections)")
      case .delete: String(localized: "Deleted \(requests) and \(connections)")
      }
    }
    let removed = result.connections == 0 ? requests : connections
    return switch kind {
    case .clear: String(localized: "Cleared \(removed)")
    case .delete: String(localized: "Deleted \(removed)")
    }
  }
}

struct TrafficUndoSteps: View {
  private struct Place: Equatable {
    let undoManager: ObjectIdentifier?
    let isCovered: Bool
  }

  let isCovered: Bool
  @Environment(TrafficUndo.self) private var trafficUndo: TrafficUndo?
  @Environment(TrafficTools.self) private var tools: TrafficTools?
  @Environment(\.undoManager) private var undoManager
  @State private var page: UUID = .init()

  var body: some View {
    let place = Place(undoManager: undoManager.map { ObjectIdentifier($0) }, isCovered: isCovered)
    Color.clear
      .onChange(of: place, initial: true) { placeChanged() }
      .onDisappear { trafficUndo?.pageLeft(page) }
  }

  private func placeChanged() {
    trafficUndo?.pageShown(page, undoManager: isCovered ? nil : undoManager, tools: tools)
  }
}
