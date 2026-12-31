import AppKit
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct VariablesPopoverTests {
  @Test
  func `a row that was being typed comes up with the caret in its first empty field`() async throws {
    let popover = Popover(typed(value: ""))
    try await popover.until("the value has the caret") { popover.caret == 1 }
    popover.type("abc")
    #expect(popover.store.draft?.name == "session")
    #expect(popover.store.draft?.value == "abc")
  }

  @Test
  func `a row that was being typed is in sight under many variables`() async throws {
    var state = typed(value: "")
    state.variables = (0 ..< 30).map { variable(id: UUID(100 + $0), name: "name\($0)") }
    let popover = Popover(state)
    try await popover.until("the value has the caret, in sight") { popover.caret == 1 && popover.isCaretInSight }
  }

  @Test(arguments: [false, true])
  func `a value typed before is typed on, a secret one too`(isSecret: Bool) async throws {
    let popover = Popover(typed(value: "abc", isSecret: isSecret))
    try await popover.until("the caret is after it") {
      popover.caret == 1 && popover.selection == NSRange(location: 3, length: 0)
    }
    popover.type("d")
    #expect(popover.store.draft?.value == "abcd")
  }

  @Test
  func `a stored value comes up selected, for a new one to be pasted over it`() async throws {
    let popover = Popover(stored())
    popover.store.send(.editButtonTapped(id: UUID(7)))
    try await popover.until("the value is selected") {
      popover.caret == 1 && popover.selection == NSRange(location: 0, length: 3)
    }
    popover.type("new")
    #expect(popover.store.draft?.value == "new")
  }

  @Test
  func `Delete asks in the variable's row, and Cancel puts the row back`() throws {
    let popover = Popover(stored())
    let row = try popover.buttons()
    #expect(row.contains("Edit") && !row.contains("Cancel"))
    try popover.press("Delete")
    #expect(popover.store.deletingID == UUID(7))
    let question = try popover.buttons()
    #expect(question.contains("Delete") && question.contains("Cancel") && !question.contains("Edit"))
    try popover.press("Cancel")
    #expect(popover.store.deletingID == nil)
    #expect(try popover.buttons() == row)
  }

  private func typed(value: String, isSecret: Bool = false) -> VariablesEditor.State {
    var state = VariablesEditor.State()
    state.draft = VariablesEditor.Draft(id: UUID(0), isNew: true, name: "", value: "", isSecret: false)
    state.draft?.name = "session"
    state.draft?.value = value
    state.draft?.isSecret = isSecret
    return state
  }

  private func stored() -> VariablesEditor.State {
    var state = VariablesEditor.State()
    state.showSpace(Space.defaultID)
    state.variables = [variable(id: UUID(7), name: "token")]
    return state
  }

  private func variable(id: UUID, name: String) -> RequestVariableRecord {
    RequestVariableRecord(
      id: id,
      spaceId: Space.defaultID,
      name: name,
      value: "old",
      isSecret: false,
      updatedAtTimeInterval: 0,
    )
  }
}

@MainActor
private final class Popover {
  let store: StoreOf<VariablesEditor>
  private let window: NSWindow

  init(_ state: VariablesEditor.State) {
    _ = NSApplication.shared
    store = Store(initialState: state) { VariablesEditor() }
    window = NSWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: 380, height: 400),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: VariablesPopover(store: store))
    window.orderFrontRegardless()
    window.contentView?.layoutSubtreeIfNeeded()
  }

  isolated deinit {
    window.orderOut(nil)
  }

  private var editor: NSTextView? {
    window.firstResponder as? NSTextView
  }

  var caret: Int? {
    var views = [window.contentView].compactMap(\.self)
    var fields = [NSTextField]()
    while let view = views.popLast() {
      if let field = view as? NSTextField, field.isEditable {
        fields.append(field)
      }
      views += view.subviews
    }
    return fields
      .sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
      .firstIndex { $0.currentEditor() != nil && $0.currentEditor() === editor }
  }

  var selection: NSRange? {
    editor?.selectedRange()
  }

  var isCaretInSight: Bool {
    guard let field = editor?.delegate as? NSView else { return false }
    return field.visibleRect.contains(field.bounds)
  }

  func type(_ text: String) {
    editor?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
  }

  func buttons() throws -> [String] {
    try elements().compactMap { $0.accessibilityLabel?() ?? nil }
  }

  func press(_ name: String) throws {
    let button = try #require(elements().first { ($0.accessibilityLabel?() ?? nil) == name })
    #expect(button.accessibilityPerformPress?() == true)
  }

  private func elements() throws -> [AnyObject] {
    let content = try #require(window.contentView)
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    content.layoutSubtreeIfNeeded()
    func buttons(in element: AnyObject) -> [AnyObject] {
      let children = (element.accessibilityChildren?() ?? nil) ?? []
      let found = children.flatMap { buttons(in: $0 as AnyObject) }
      return element.accessibilityRole?() == .button ? [element] + found : found
    }
    return buttons(in: content)
  }

  func until(_ what: Comment, _ isReached: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while !isReached() {
      guard ContinuousClock.now < end else {
        Issue.record(what)
        return
      }
      try await Task.sleep(for: .milliseconds(10))
      window.contentView?.layoutSubtreeIfNeeded()
    }
  }
}
