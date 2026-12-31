import AppKit
import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RuleEditorFeature
import RulesClient
import SwiftUI
import Testing
@testable import RulesFeature

@MainActor
@Suite(.serialized)
struct RuleMenuTests {
  private let pause: BreakpointRule = .init(id: UUID(1), name: "Checkout", matchPattern: "*/checkout")
  private let mock: MapLocalRule = .init(
    id: UUID(2),
    name: "Orders",
    matchPattern: "*/orders",
    responseSource: .localFile,
    localPath: "/tmp/orders.json",
    matchLimit: 3,
  )
  private let folder: RuleTree.Folder = .init(id: UUID(100), name: "Staging", sortOrder: 2)

  @Test
  func `a rule's menu goes from opening to copying, moving and deleting`() async throws {
    let store = makeStore()
    let opened = try await OpenMenu { menu(for: pause.id, in: store) }
    defer { opened.close() }

    expectNoDifference(opened.titles, [
      "Open Rule",
      "",
      "Duplicate Rule",
      "",
      "Move Up",
      "Move Down",
      "Move to Folder",
      "",
      "Delete Rule",
    ])
    expectNoDifference(opened.dimmed, ["Move Up"])
    let folders = opened.menu.items.first { $0.title == "Move to Folder" }?.submenu
    expectNoDifference(folders?.items.map(\.title), ["Staging"])
  }

  @Test
  func `a rule with a file and a match limit has both to set beside its copy`() async throws {
    let store = makeStore()
    let opened = try await OpenMenu { menu(for: mock.id, in: store) }
    defer { opened.close() }

    expectNoDifference(opened.titles, [
      "Open Rule",
      "",
      "Duplicate Rule",
      "Choose Local File…",
      "Reset Count",
      "",
      "Move Up",
      "Move Down",
      "Move to Folder",
      "",
      "Delete Rule",
    ])
    expectNoDifference(opened.dimmed, [])
  }

  @Test
  func `a right-click adds only what it does with the selected rules`() async throws {
    let store = makeStore()
    let own = try await OpenMenu { menu(for: pause.id, in: store) }
    defer { own.close() }
    let clicked = try await OpenMenu { menu(for: pause.id, in: store, selectedCount: 2) }
    defer { clicked.close() }

    var titles = own.titles
    titles.insert("New Folder with 2 Rules", at: 1)
    expectNoDifference(clicked.titles, titles)
    expectNoDifference(clicked.dimmed, own.dimmed)
  }

  @Test
  func `an open rule can be copied and deleted until it has edits`() async throws {
    let store = makeStore()
    store.send(.ruleTapped(pause.id))
    let clean = try await OpenMenu { menu(for: pause.id, in: store) }
    defer { clean.close() }
    #expect(clean.titles.first == "Close Rule")
    expectNoDifference(clean.dimmed, ["Move Up", "Move Down", "Move to Folder"])

    store.send(.editor(.breakpoint(.binding(.set(\.name, "Edited")))))
    let edited = try await OpenMenu { menu(for: pause.id, in: store) }
    defer { edited.close() }
    expectNoDifference(
      edited.dimmed,
      ["Duplicate Rule", "Move Up", "Move Down", "Move to Folder", "Delete Rule"],
    )
  }

  @Test
  func `a read-only Space leaves opening the rule, this Mac's file and its count`() async throws {
    let store = makeStore(access: .viewer)
    let opened = try await OpenMenu { menu(for: mock.id, in: store) }
    defer { opened.close() }

    let live = opened.menu.items.filter { !$0.isSeparatorItem && $0.isEnabled }
    expectNoDifference(live.map(\.title), ["Open Rule", "Choose Local File…", "Reset Count"])
  }

  @Test
  func `Duplicate Rule asks for a copy of that rule`() async throws {
    let asked = LockIsolated<[UUID]>([])
    let store = makeStore {
      $0.rules.duplicateRule = { id, _ in
        asked.withValue { $0.append(id) }
        return nil
      }
    }
    let opened = try await OpenMenu { menu(for: mock.id, in: store) }
    defer { opened.close() }

    let place = try #require(opened.menu.items.firstIndex { $0.title == "Duplicate Rule" })
    opened.menu.performActionForItem(at: place)
    for _ in 0 ..< 100 where asked.value.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    expectNoDifference(asked.value, [mock.id])
  }

  private func makeStore(
    access: SpaceAccess = .personal,
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> StoreOf<RulesFeature> {
    var state = RulesFeature.State()
    state.access = access
    state.snapshot = RulesSnapshot(
      breakpoints: [pause],
      mapLocal: [mock],
      tree: RuleTree(folders: [folder], rules: [
        .init(id: pause.id, kind: .breakpoint, sortOrder: 0),
        .init(id: mock.id, kind: .mapLocal, sortOrder: 1),
      ]),
    )
    return Store(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      dependencies(&$0)
    }
  }

  private func menu(for ruleID: UUID, in store: StoreOf<RulesFeature>, selectedCount: Int? = nil) -> RuleMenu {
    let model = store.model
    return RuleMenu(
      ruleID: ruleID,
      store: store,
      model: model,
      canReorder: model.canReorder(canEdit: store.canEdit, isEditing: store.isEditing || store.isSaving),
      selectedCount: selectedCount,
    )
  }
}

@MainActor
private final class OpenMenu {
  let menu: NSMenu
  private let window: NSWindow

  init(@ViewBuilder _ content: () -> some View) async throws {
    _ = NSApplication.shared
    let items = content()
    let host = NSHostingView(rootView: Color.white.frame(width: 200, height: 40).contextMenu { items })
    let window = NSWindow(
      contentRect: CGRect(x: -20000, y: -30000, width: 200, height: 40),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    self.window = window
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    let place = NSPoint(x: 100, y: 20)
    let click = try #require(NSEvent.mouseEvent(
      with: .rightMouseDown,
      location: place,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
    menu = try #require(host.hitTest(place)?.menu(for: click))
    let made = menu.items
    menu.delegate?.menuNeedsUpdate?(menu)
    menu.delegate?.menuWillOpen?(menu)
    for _ in 0 ..< 100 where menu.items.first === made.first {
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  var titles: [String] {
    menu.items.map(\.title)
  }

  var dimmed: [String] {
    menu.items.filter { !$0.isSeparatorItem && !$0.isEnabled }.map(\.title)
  }

  func close() {
    window.close()
  }
}
