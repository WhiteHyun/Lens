import AppKit
import BreakpointInterceptUI
import BreakpointQueueFeature
import ComposableArchitecture
import ProxyEngine
import SwiftUI
import TransactionDetailUI

struct TrafficListKeys: ViewModifier {
  let rows: [HttpTransaction]
  let store: StoreOf<TrafficFeature>
  let placement: TrafficListPlacement
  let selection: TrafficListSelection
  let selectionChanged: (Set<UUID>) -> Void
  @Environment(TrafficPeek.self) private var peek: TrafficPeek?
  @Environment(TrafficTools.self) private var tools: TrafficTools?
  @Environment(TrafficUndo.self) private var trafficUndo: TrafficUndo?

  private static let deleteKeys: Set<KeyEquivalent> = [.delete, "\u{7F}", .deleteForward]

  func body(content: Content) -> some View {
    content
      .onKeyPress(keys: [.escape], phases: [.down, .repeat], action: escapePressed)
      .modifier(DetailToggleKeys(store: store, belongsToRow: placement.belongsToRow))
      .onCommand(#selector(NSResponder.selectAll(_:))) { selectAllChosen() }
      .onCommand(#selector(NSText.copy(_:)), perform: selection.model.ids.isEmpty ? nil : { copyChosen() })
      .onKeyPress(keys: Self.deleteKeys, phases: .repeat, action: heldDeletePressed)
      .onDeleteCommand(perform: canDelete ? { deletePressed() } : nil)
  }

  private func escapePressed(_ press: KeyPress) -> KeyPress.Result {
    guard !placement.belongsToRow(press.key) else { return .ignored }
    guard press.phase == .down else { return .handled }
    if let peek, peek.item != nil {
      peek.dismiss()
    } else if store.isDockOpen {
      store.send(.detailDismissed, animation: DetailPresentation.dockSpring)
    } else if store.selectedTransactionId != nil {
      store.send(.selectionChanged(nil))
    } else if !selection.model.ids.isEmpty {
      selection.model.synchronize(with: nil)
      store.send(.selectionChanged(nil))
    } else {
      return .ignored
    }
    return .handled
  }

  private func selectAllChosen() {
    let listed = rows.lazy.map(\.id)
    selection.model.selectAll(listed, start: placement.startRow(in: listed))
    selectionChanged(selection.model.ids)
  }

  private func copyChosen() {
    TransactionCopyService.copyURLs(rows.filter { selection.model.ids.contains($0.id) })
  }

  private var canDelete: Bool {
    guard trafficUndo != nil, !selection.model.ids.isEmpty else { return false }
    return tools?.editingMarkerID == nil && peek?.item == nil && !store.queue.isPresented
  }

  private func heldDeletePressed(_ press: KeyPress) -> KeyPress.Result {
    placement.belongsToRow(press.key) ? .ignored : .handled
  }

  private func deletePressed() {
    guard NSApp.currentEvent?.isHeldKey != true else { return }
    let listed = rows.lazy.map(\.id)
    let chosen = Set(listed.filter(selection.model.ids.contains))
    selection.willDelete(chosen, from: listed)
    trafficUndo?.delete(chosen)
  }
}

public struct DetailToggleKeys: ViewModifier {
  private let store: StoreOf<TrafficFeature>
  private let belongsToRow: @MainActor (KeyEquivalent) -> Bool
  private static let keys: Set<KeyEquivalent> = [.return, .space, "\u{3}"]

  public init(
    store: StoreOf<TrafficFeature>,
    belongsToRow: @escaping @MainActor (KeyEquivalent) -> Bool = { _ in false },
  ) {
    self.store = store
    self.belongsToRow = belongsToRow
  }

  public func body(content: Content) -> some View {
    content.onKeyPress(keys: Self.keys, phases: [.down, .repeat], action: keyPressed)
  }

  private func keyPressed(_ press: KeyPress) -> KeyPress.Result {
    guard
      !belongsToRow(press.key), press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]),
      store.selectedTransactionId != nil
    else { return .ignored }
    if press.phase == .down {
      store.send(.openKeyPressed, animation: store.isDockOpen ? DetailPresentation.dockSpring : nil)
    }
    return .handled
  }
}
