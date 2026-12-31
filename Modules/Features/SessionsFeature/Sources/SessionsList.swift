import AppKit
import ComposableArchitecture
import DesignTokens
import LensDatabase
import SwiftUI
import WorkspaceChromeUI

struct SessionsList: View {
  let store: StoreOf<SessionsFeature>
  let runs: [CaptureRunSummary]
  let isCompact: Bool
  @Environment(PageKeyboard.self) private var keyboard: PageKeyboard?
  @FocusState private var isFocused: Bool
  @State private var now: Date = .init()
  @State private var position: ScrollPosition = .init()
  @State private var standing: ListStanding = .init()

  private static let moves: [KeyEquivalent: SessionsFeature.Move] = [
    .upArrow: .up,
    .downArrow: .down,
    .home: .first,
    .end: .last,
  ]
  private static let openKeys: Set<KeyEquivalent> = [.return, "\u{3}"]

  var body: some View {
    let revealed = runs.first { $0.id == store.revealingRunID }.map(RevealedRun.init)
    ScrollViewReader { list in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
          ForEach(SessionDay.days(of: runs)) { day in
            Section {
              ForEach(day.runs) { run in
                SessionRow(store: store, run: run, isCompact: isCompact, standing: standing)
                  .id(run.id)
              }
            } header: {
              Text(day.title(now: now))
                .font(.appCaption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, AppLayout.Padding.md)
                .padding(.top, SessionsListMetrics.dayTop)
                .padding(.bottom, AppLayout.Padding.xxs)
                .accessibilityAddTraits(.isHeader)
                .id(day.id)
            }
          }
        }
        .padding(.horizontal, AppLayout.Padding.md)
        .padding(.bottom, AppLayout.Padding.md)
      }
      .scrollPosition($position)
      .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in standing.geometry = geometry }
      .focusable()
      .holdsKeyboard($isFocused)
      .focusEffectDisabled()
      .pageList(.sessions, focus: $isFocused, enter: listEntered)
      .onKeyPress(keys: Set(Self.moves.keys), phases: [.down, .repeat]) { moveKeyPressed($0, in: list) }
      .onKeyPress(keys: [.pageUp, .pageDown], phases: [.down, .repeat], action: pageKeyPressed)
      .onKeyPress(keys: Self.openKeys, phases: .down) { openKeyPressed($0, in: list) }
      .modifier(SessionDeleteKeys(store: store, runs: runs) { bringIntoSight($0, in: list) })
      .onCommand(#selector(NSResponder.showContextMenuForSelection(_:))) { openMenu(in: list) }
      .onAppear {
        if revealed == nil, let id = store.selectedRunID {
          list.scrollTo(id)
        }
      }
      .task(id: revealed) { await reveal(revealed, in: list) }
      .onChange(of: store.renamingRunID) { old, new in
        if old != nil, new == nil {
          keyboard?.giveToListOnceFree()
        }
      }
      .followsDays($now)
      .accessibilityLabel("Saved sessions")
    }
  }

  private func listEntered() {
    if !runs.contains(where: { $0.id == store.selectedRunID }) {
      store.send(.moveKeyPressed(.first))
    }
  }

  private func moveKeyPressed(_ press: KeyPress, in list: ScrollViewProxy) -> KeyPress.Result {
    guard isForList(press), let move = Self.moves[press.key] else { return .ignored }
    store.send(.moveKeyPressed(move))
    if let id = store.selectedRunID {
      bringIntoSight(id, in: list)
    }
    return .handled
  }

  private func pageKeyPressed(_ press: KeyPress) -> KeyPress.Result {
    guard isForList(press), let geometry = standing.geometry else { return .ignored }
    let page = max(geometry.containerSize.height - SessionsListMetrics.rowHeight, SessionsListMetrics.rowHeight)
    let end = max(geometry.contentSize.height - geometry.containerSize.height, 0)
    let offset = geometry.contentOffset.y + (press.key == .pageUp ? -page : page)
    position.scrollTo(y: min(max(offset, 0), end))
    return .handled
  }

  private func openKeyPressed(_ press: KeyPress, in list: ScrollViewProxy) -> KeyPress.Result {
    if press.modifiers == .control, store.renamingRunID == nil {
      openMenu(in: list)
      return .handled
    }
    guard isForList(press), let id = store.selectedRunID, runs.contains(where: { $0.id == id }) else { return .ignored }
    store.send(.openButtonTapped(id))
    return .handled
  }

  private func openMenu(in list: ScrollViewProxy) {
    guard let run = runs.first(where: { $0.id == store.selectedRunID }) else { return }
    bringIntoSight(run.id, in: list)
    Task {
      try? await Task.sleep(for: .milliseconds(30))
      guard let selected = standing.selected, selected.id == run.id, let view = keyboard?.window?.contentView else { return }
      let menu = NSHostingMenu(rootView: SessionActions(store: store, run: run))
      menu.popUp(
        positioning: nil,
        at: CGPoint(x: selected.frame.minX + SessionsListMetrics.nameInset, y: selected.frame.maxY),
        in: view,
      )
    }
  }

  private func isForList(_ press: KeyPress) -> Bool {
    store.renamingRunID == nil && press.modifiers.isDisjoint(with: [.command, .option, .control, .shift])
  }

  private func bringIntoSight(_ id: UUID, in list: ScrollViewProxy) {
    if let first = runs.first, first.id == id {
      list.scrollTo(Calendar.current.startOfDay(for: first.savedAt), anchor: .top)
    } else {
      list.scrollTo(id)
    }
  }

  private func reveal(_ run: RevealedRun?, in list: ScrollViewProxy) async {
    guard let run else { return }
    if run.isRecording {
      try? await Task.sleep(for: .milliseconds(300))
    } else {
      await Task.yield()
    }
    guard !Task.isCancelled else { return }
    list.scrollTo(run.id, anchor: .center)
    store.send(.runRevealed(run.id))
  }
}

private struct SessionDeleteKeys: ViewModifier {
  let store: StoreOf<SessionsFeature>
  let runs: [CaptureRunSummary]
  let selectionMoved: (UUID) -> Void

  private static let keys: Set<KeyEquivalent> = [.delete, "\u{7F}", .deleteForward]

  func body(content: Content) -> some View {
    let delete: (() -> Void)? = chosenRun.map { run in { deletePressed(run) } }
    content
      .onKeyPress(keys: Self.keys, phases: .repeat, action: heldDeletePressed)
      .onDeleteCommand(perform: delete)
  }

  private var chosenRun: CaptureRunSummary? {
    guard store.renamingRunID == nil, store.alert == nil else { return nil }
    return runs.first { $0.id == store.selectedRunID && store.state.canManage($0) }
  }

  private func heldDeletePressed(_: KeyPress) -> KeyPress.Result {
    store.renamingRunID == nil ? .handled : .ignored
  }

  private func deletePressed(_ run: CaptureRunSummary) {
    if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat {
      return
    }
    store.send(.deleteButtonTapped(run.id))
    if let id = store.selectedRunID {
      selectionMoved(id)
    }
  }
}

@MainActor
enum SessionsListMetrics {
  static let dayTop: CGFloat = 18
  static let rowHeight: CGFloat = 52
  static let rowRadius: CGFloat = 10
  static let iconSlot: CGFloat = 28
  static let nameInset: CGFloat = AppLayout.Padding.md + iconSlot + AppLayout.Padding.md
}

@MainActor
final class ListStanding {
  var geometry: ScrollGeometry?
  var selected: (id: UUID, frame: CGRect)?
}

extension View {
  public func followsDays(_ now: Binding<Date>) -> some View {
    task {
      now.wrappedValue = Date()
      for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged).map({ _ in }) {
        now.wrappedValue = Date()
      }
    }
  }
}

private struct RevealedRun: Equatable {
  let id: UUID
  let isRecording: Bool

  init(_ run: CaptureRunSummary) {
    id = run.id
    isRecording = run.completedAt == nil
  }
}
