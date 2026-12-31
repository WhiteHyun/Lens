import AppKit
import BreakpointEditorFeature
import ComposableArchitecture
import Foundation
import LensFoundation
import MapLocalEditorFeature
import ProxyEngine
import RewriteEditorFeature
import RuleEditorFeature
import RulesClient
import SwiftUI
import Testing
@testable import RulesFeature

@MainActor
@Suite(.serialized)
struct RuleEditorKeysTests {
  private static let breakpoint: BreakpointRule = .init(id: UUID(1), name: "Checkout", matchPattern: "*/checkout")
  private static let mapLocal: MapLocalRule = .init(
    id: UUID(2),
    name: "Orders",
    matchPattern: "*/orders",
    responseSource: .inlineBody,
  )
  private static let rewrite: RewriteRule = .init(
    id: UUID(3),
    name: "Staging",
    matchPattern: "*/login",
    actions: [RewriteAction(id: UUID(4), type: .setStatusCode, phase: .response, statusCode: 503)],
  )
  private static let folder: RuleTree.Folder = .init(id: UUID(5), name: "Payments", sortOrder: 3)

  @Test
  func `Esc in a field closes a rule without edits`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.open(.breakpoint)
    try await page.pressEscape(inFieldWith: "Checkout")

    #expect(page.store.editor == nil)
    #expect(page.store.exitQuestion == nil)
  }

  @Test
  func `Esc in a field asks about edits, once`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.open(.breakpoint)
    page.store.send(.editor(.breakpoint(.binding(.set(\.matchPattern, "*/checkout/v2")))))
    try await page.settle()
    try await page.pressEscape(inFieldWith: "*/checkout/v2")

    #expect(page.store.exitQuestion != nil)
    #expect(page.store.openRuleID == Self.breakpoint.id)
  }

  @Test
  func `⌘↩ saves and closes a rule that couldn't be saved when its editor opened`() async throws {
    let page = try await Page()
    defer { page.close() }

    page.store.send(.newRuleTapped(.mapLocal))
    try await page.settle()
    try page.pressReturn()
    try await page.settle()
    #expect(page.saved.value.isEmpty)
    #expect(page.store.isEditing)

    page.store.send(.editor(.mapLocal(.binding(.set(\.draft.matchPattern, "*/orders/1")))))
    page.store.send(.editor(.mapLocal(.binding(.set(\.draft.responseSource, .inlineBody)))))
    try await page.settle()
    #expect(page.store.editor?.saveBlockedReason == nil)
    try page.pressReturn()

    #expect(await page.eventually { page.store.editor == nil })
    expectNoDifference(page.saved.value.map(\.kind), [.mapLocal])
  }

  @Test
  func `⌘S on a rule that can't be saved brings the field in the way back into view`() async throws {
    let page = try await Page(height: 450)
    defer { page.close() }

    page.store.send(.newRuleTapped(.mapLocal))
    page.store.send(.editor(.mapLocal(.binding(.set(\.draft.responseSource, .inlineBody)))))
    try await page.settle()
    try page.scrollListToEnd()
    try page.pressSave()
    try await page.settle()
    #expect(try page.showsCaret())

    try page.scrollListToEnd()
    #expect(try !page.showsCaret())
    try page.pressSave()
    try await page.settle()
    #expect(try page.showsCaret())
  }

  @Test
  func `⌘S and ⌘↩ save the rule that is open, whatever was open before it`() async throws {
    let page = try await Page()
    defer { page.close() }

    let kinds: [RuleTree.Kind] = [.breakpoint, .mapLocal, .rewrite, .breakpoint]
    for (step, kind) in kinds.enumerated() {
      try await page.open(kind)
      page.rename(kind, to: "Step \(step)")
      try await page.settle()
      try page.pressSave()
      #expect(await page.eventually { page.store.editor?.hasChanges == false })
      #expect(page.store.isEditing)

      page.rename(kind, to: "Step \(step), then closed")
      try await page.settle()
      try page.pressReturn()
      #expect(await page.eventually { page.store.editor == nil })
    }

    expectNoDifference(page.saved.value.map(\.kind), kinds.flatMap { [$0, $0] })
  }

  @Test
  func `⌘S and ⌘↩ leave a rule alone while a dialog is over it`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.open(.breakpoint)
    page.rename(.breakpoint, to: "Checkout v2")
    page.store.send(.addTapped)
    try await page.settle()
    try page.pressSave()
    try page.pressReturn()
    try await page.settle()
    #expect(page.saved.value.isEmpty)
    #expect(page.store.openRuleID == Self.breakpoint.id)

    page.store.send(.newRuleCancelled)
    try await page.settle()
    try page.pressSave()
    #expect(await page.eventually { page.saved.value.count == 1 })
  }

  @Test
  func `Return leaves a rule alone while Lens asks whether to delete its folder`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.open(.mapLocal)
    page.rename(.mapLocal, to: "Orders v2")
    page.putMapLocalInFolder()
    page.store.send(.deleteFolderTapped(Self.folder.id))
    try await page.settle()
    #expect(page.store.alert != nil)
    try page.press("\r", keyCode: 36, with: [])
    try await page.settle()
    #expect(page.saved.value.isEmpty)
    #expect(page.store.openRuleID == Self.mapLocal.id)
  }

  @Test
  func `a folder's name takes the caret as it is renamed, even when the window lays out first`() async throws {
    let page = try await Page()
    defer { page.close() }

    page.store.send(.renameTapped(Self.folder.id))
    page.layOut()
    try await page.settle()

    #expect(page.editedText == "Payments")
  }

  private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool {
      true
    }
  }

  @MainActor
  private final class Page {
    let store: StoreOf<RulesFeature>
    let saved: LockIsolated<[RuleDraft]> = .init([])
    private let window: NSWindow

    init(height: CGFloat = 700) async throws {
      var state = RulesFeature.State()
      state.snapshot = RulesSnapshot(
        breakpoints: [breakpoint],
        mapLocal: [mapLocal],
        rewrite: [rewrite],
        tree: RuleTree(folders: [folder], rules: [
          .init(id: breakpoint.id, kind: .breakpoint, sortOrder: 0),
          .init(id: mapLocal.id, kind: .mapLocal, sortOrder: 1),
          .init(id: rewrite.id, kind: .rewrite, sortOrder: 2),
        ]),
      )
      store = Store(initialState: state) {
        RulesFeature()
      } withDependencies: { [saved] in
        $0.rules.deviceChoices = { .init() }
        $0.rules.saveRule = { draft, _, _ in
          saved.withValue { $0.append(draft) }
          return SavedRule()
        }
        $0.uuid = .init { UUID() }
      }
      let size = NSSize(width: 900, height: height)
      let root = NSHostingView(
        rootView: RulesPageView(store: store)
          .environment(TrafficStore())
          .frame(width: size.width, height: size.height)
          .onExitCommand {
          }
      )
      window = KeyWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false,
      )
      window.isReleasedWhenClosed = false
      window.contentView = root
      try await settle()
    }

    func open(_ kind: RuleTree.Kind) async throws {
      switch kind {
      case .breakpoint: store.send(.ruleTapped(breakpoint.id))
      case .mapLocal: store.send(.ruleTapped(mapLocal.id))
      case .rewrite: store.send(.ruleTapped(rewrite.id))
      }
      try await settle()
    }

    func putMapLocalInFolder() {
      var snapshot = store.snapshot
      snapshot.tree = RuleTree(folders: [folder], rules: [
        .init(id: breakpoint.id, kind: .breakpoint, sortOrder: 0),
        .init(id: mapLocal.id, kind: .mapLocal, folderID: folder.id, sortOrder: 0),
        .init(id: rewrite.id, kind: .rewrite, sortOrder: 1),
      ])
      store.send(.snapshotLoaded(snapshot))
    }

    func rename(_ kind: RuleTree.Kind, to name: String) {
      switch kind {
      case .breakpoint: store.send(.editor(.breakpoint(.binding(.set(\.name, name)))))
      case .mapLocal: store.send(.editor(.mapLocal(.binding(.set(\.draft.nameField, name)))))
      case .rewrite: store.send(.editor(.rewrite(.binding(.set(\.name, name)))))
      }
    }

    func pressEscape(inFieldWith text: String) async throws {
      let field = try #require(Self.field(with: text, in: window.contentView))
      try #require(window.makeFirstResponder(field))
      try await settle()
      let editor = try #require(window.firstResponder as? NSTextView)
      editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    }

    func pressSave() throws {
      try press("s", keyCode: 1, with: .command)
    }

    func pressReturn() throws {
      try press("\r", keyCode: 36, with: .command)
    }

    func press(_ characters: String, keyCode: UInt16, with modifiers: NSEvent.ModifierFlags) throws {
      let event = try #require(NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifiers,
        timestamp: 0,
        windowNumber: window.windowNumber,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode,
      ))
      NSApp.postEvent(event, atStart: true)
      let pressed = try #require(NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: true))
      #expect(window.performKeyEquivalent(with: pressed))
    }

    func scrollListToEnd() throws {
      layOut()
      let list = try #require(Self.first(NSScrollView.self, in: window.contentView))
      let rows = try #require(list.documentView)
      list.contentView.scroll(to: NSPoint(x: 0, y: rows.frame.height - list.contentView.bounds.height))
      list.reflectScrolledClipView(list.contentView)
      NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: list)
    }

    func showsCaret() throws -> Bool {
      layOut()
      let list = try #require(Self.first(NSScrollView.self, in: window.contentView))
      let field = try #require((window.firstResponder as? NSTextView)?.delegate as? NSTextField)
      return list.documentVisibleRect.contains(field.convert(field.bounds, to: list.documentView))
    }

    var editedText: String? {
      (window.firstResponder as? NSTextView)?.string
    }

    func layOut() {
      window.contentView?.needsLayout = true
      window.contentView?.layoutSubtreeIfNeeded()
    }

    func settle() async throws {
      layOut()
      try await Task.sleep(for: .milliseconds(500))
      layOut()
    }

    func eventually(_ condition: () -> Bool) async -> Bool {
      for _ in 0 ..< 100 {
        if condition() {
          return true
        }
        try? await Task.sleep(for: .milliseconds(20))
      }
      return condition()
    }

    func close() {
      window.contentView = nil
      window.close()
    }

    private static func field(with text: String, in view: NSView?) -> NSTextField? {
      first(NSTextField.self, in: view) { $0.isEditable && $0.stringValue == text }
    }

    private static func first<V: NSView>(_ type: V.Type, in view: NSView?, where isIt: (V) -> Bool = { _ in true }) -> V? {
      guard let view else { return nil }
      if let found = view as? V, isIt(found) {
        return found
      }
      for subview in view.subviews {
        if let found = first(type, in: subview, where: isIt) {
          return found
        }
      }
      return nil
    }
  }
}
