import AppKit
import ComposableArchitecture
import ProxyEngine
import SwiftUI
import WorkspaceChromeUI

struct TrafficPairSelection: ViewModifier {
  let store: StoreOf<TrafficFeature>
  let placement: TrafficListPlacement
  let selection: TrafficListSelection
  @Environment(TrafficStore.self) private var trafficStore
  @State private var heldArrow = 0

  func body(content: Content) -> some View {
    content
      .onChange(of: InDock(pair: store.isDockOpen ? pair : nil, isPassing: heldArrow > 0)) { _, new in
        pairChanged(new)
      }
      .task { pairChanged(InDock(pair: store.isDockOpen ? pair : nil, isPassing: false)) }
      .onKeyPress(keys: [.upArrow, .downArrow], phases: .all, action: arrowKeyChanged)
      .task(id: heldArrow) { await heldArrowMovedOn() }
      .onKeyPress(keys: [.return, .space, "\u{3}"], phases: [.down, .repeat], action: openKeyPressed)
  }

  private var pair: RequestPair? {
    let ids = selection.model.ids
    guard ids.count == 2 else { return nil }
    let rows = ids.compactMap { trafficStore.untrackedTransaction(byId: $0) }
    return rows.count == 2 ? RequestPair(rows[0], rows[1]) : nil
  }

  private struct InDock: Equatable {
    var pair: RequestPair?
    var isPassing: Bool
  }

  private func pairChanged(_ dock: InDock) {
    let pair = dock.isPassing && dock.pair != store.selectedPair ? nil : dock.pair
    if pair != store.selectedPair {
      store.send(.pairSelected(pair))
    }
  }

  private func arrowKeyChanged(_ press: KeyPress) -> KeyPress.Result {
    if press.phase == .up {
      heldArrow = 0
    } else if press.modifiers.contains(.shift) {
      heldArrow += 1
    }
    return .ignored
  }

  private func heldArrowMovedOn() async {
    guard heldArrow > 0 else { return }
    try? await Task.sleep(for: .seconds(NSEvent.keyRepeatDelay + 0.1))
    if !Task.isCancelled {
      heldArrow = 0
    }
  }

  private func openKeyPressed(_ press: KeyPress) -> KeyPress.Result {
    guard
      !placement.belongsToRow(press.key), press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]),
      !store.isDockOpen, let pair
    else { return .ignored }
    if press.phase == .down {
      let row = selection.model.cursorID.flatMap { pair.ids.contains($0) ? $0 : nil }
      store.send(.compareButtonTapped(pair, from: row ?? pair.newer))
    }
    return .handled
  }
}

struct CompareMenuItem: View {
  let rows: [HttpTransaction]
  let clicked: HttpTransaction
  let store: StoreOf<TrafficFeature>
  @Environment(PageKeyboard.self) private var keyboard: PageKeyboard?

  var body: some View {
    if rows.count == 2 {
      let pair = RequestPair(rows[0], rows[1])
      Button("Compare") { compareButtonTapped(pair) }
        .disabled(pair == nil)
      Divider()
    }
  }

  private func compareButtonTapped(_ pair: RequestPair?) {
    guard let pair else { return }
    store.send(.compareButtonTapped(pair, from: clicked.id))
    keyboard?.giveToList()
  }
}

struct CompareRowAction: ViewModifier {
  let rows: [HttpTransaction]
  let row: UUID
  let isSelected: Bool
  let store: StoreOf<TrafficFeature>

  func body(content: Content) -> some View {
    content.accessibilityActions {
      if isSelected, rows.count == 2, let pair = RequestPair(rows[0], rows[1]) {
        Button("Compare") { store.send(.compareButtonTapped(pair, from: row)) }
      }
    }
  }
}
