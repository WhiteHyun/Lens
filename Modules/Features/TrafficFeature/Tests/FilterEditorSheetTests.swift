import AppKit
import ComposableArchitecture
import ProxyEngine
import SwiftUI
import Testing
@testable import TrafficFeature

struct FilterEditorSheetTests {
  @Test
  func `without a condition the editor opens on one empty row`() throws {
    var filter = TrafficFilter()
    filter.contentTypeFilter = .json
    let draft = filter.editorDraft
    let row = try #require(draft.rules.first)
    #expect(draft.rules.count == 1)
    #expect(row.property == .url)
    #expect(row.operator == .contains)
    #expect(row.isBlank)
    #expect(row.validationMessage == nil)
    #expect(draft.contentTypeFilter == .json)
  }

  @Test
  func `conditions that are there open as they are`() {
    var filter = TrafficFilter()
    filter.rules = [FilterRule(property: .host, operator: .is, value: "example.com")]
    expectNoDifference(filter.editorDraft, filter)
  }

  @Test
  func `applying a draft that nothing was typed in adds no condition`() {
    var filter = TrafficFilter()
    var draft = filter.editorDraft
    draft.contentTypeFilter = .json
    expectDifference(filter) {
      filter.apply(draft)
    } changes: {
      $0.contentTypeFilter = .json
    }
  }

  @Test
  func `a row left empty goes with the word before it`() {
    var host = FilterRule(property: .host, operator: .is, value: " example.com ")
    host.combinator = .and
    var empty = FilterRule(property: .path, operator: .contains, value: "  ")
    empty.combinator = .or
    let status = FilterRule(property: .status, operator: .is, value: "404")
    var draft = TrafficFilter()
    draft.rules = [host, empty, status]

    var filter = TrafficFilter()
    filter.apply(draft)
    host.value = "example.com"
    host.combinator = .or
    expectNoDifference(filter.rules, [host, status])
  }

  @Test
  func `a pattern keeps the spaces at its ends`() {
    var draft = TrafficFilter()
    draft.rules = [FilterRule(property: .path, operator: .matchesRegex, value: #"a\ "#)]
    var filter = TrafficFilter()
    filter.apply(draft)
    expectNoDifference(filter.rules, draft.rules)
  }

  @Test
  func `the search and the scope stay`() {
    var filter = TrafficFilter()
    filter.searchText = "users"
    let draft = filter.editorDraft
    filter.searchText = "orders"
    filter.apply(draft)
    #expect(filter.searchText == "orders")
  }
}

@MainActor
@Suite(.serialized)
struct FilterEditorCaretTests {
  @Test
  func `the caret starts in the empty row, and what is typed is its value`() async throws {
    let editor = Editor(TrafficFilter())
    defer { editor.close() }
    let field = try await editor.caret()
    field.insertText("/users", replacementRange: field.selectedRange())
    try editor.press("applyAdvancedFilters")
    #expect(editor.filter.rules.map(\.value) == ["/users"])
  }

  @Test
  func `another condition takes the caret`() async throws {
    var filter = TrafficFilter()
    filter.rules = [FilterRule(property: .host, operator: .is, value: "example.com")]
    let editor = Editor(filter)
    defer { editor.close() }
    #expect(try await editor.caret().string == "example.com")

    try editor.press("addFilterCondition")
    let field = try await editor.caret { $0.string.isEmpty }
    field.insertText("/users", replacementRange: field.selectedRange())
    try editor.press("applyAdvancedFilters")
    #expect(editor.filter.rules.map(\.value) == ["example.com", "/users"])
  }

  @Test
  func `a preset takes the place of the row nothing was typed in`() async throws {
    let editor = Editor(TrafficFilter())
    defer { editor.close() }
    _ = try await editor.caret()
    try editor.press("addHTTPSFilter")
    try await editor.wait { editor.element("filterValue-0") == nil }
    try editor.press("applyAdvancedFilters")
    #expect(editor.filter.rules.map(\.property) == [.isHTTPS])
  }
}

@MainActor
private final class Editor {
  private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool {
      true
    }

    override var canBecomeKey: Bool {
      true
    }
  }

  @Observable
  final class Model {
    var filter: TrafficFilter

    init(_ filter: TrafficFilter) {
      self.filter = filter
    }
  }

  private struct Sheet: View {
    @Bindable var model: Model

    var body: some View {
      FilterEditorSheet(filter: $model.filter)
    }
  }

  private let model: Model
  private let window: NSWindow
  private let host: NSView

  var filter: TrafficFilter {
    model.filter
  }

  init(_ filter: TrafficFilter) {
    model = Model(filter)
    host = NSHostingView(rootView: Sheet(model: model))
    window = KeyWindow(
      contentRect: CGRect(x: -20000, y: -36000, width: 620, height: 560),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
  }

  func close() {
    window.close()
  }

  func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 250 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
      host.layoutSubtreeIfNeeded()
    }
  }

  func caret(where passes: (NSTextView) -> Bool = { _ in true }) async throws -> NSTextView {
    try await wait { (window.firstResponder as? NSTextView).map(passes) == true }
    let field = try #require(window.firstResponder as? NSTextView, "No text has the caret")
    #expect(passes(field))
    return field
  }

  func press(_ identifier: String) throws {
    host.layoutSubtreeIfNeeded()
    let button = try #require(element(identifier), "No \(identifier)")
    #expect(button.accessibilityPerformPress?() == true)
  }

  func element(_ identifier: String) -> AnyObject? {
    func find(in element: AnyObject) -> AnyObject? {
      if element.accessibilityIdentifier?() == identifier {
        return element
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        if let found = find(in: child as AnyObject) {
          return found
        }
      }
      return nil
    }
    return find(in: host)
  }
}
