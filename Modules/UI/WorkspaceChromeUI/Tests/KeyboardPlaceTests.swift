import AppKit
import SwiftUI
import Testing
@testable import WorkspaceChromeUI

@MainActor
@Suite(.serialized)
struct KeyboardPlaceTests {
  @Test
  func `a field has its caret back`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    let field = try #require(screen.field("Search"))
    screen.window.makeFirstResponder(field)
    field.currentEditor()?.selectedRange = NSRange(location: 2, length: 3)

    let place = try #require(KeyboardPlace(in: screen.window))
    try await screen.cover()
    #expect(!field.isEnabled)
    #expect(field.currentEditor() == nil)
    screen.page.isCovered = false
    await place.giveBack()

    #expect(field.currentEditor()?.selectedRange == NSRange(location: 2, length: 3))
  }

  @Test
  func `a field whose text got shorter has its caret at the end`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    let field = try #require(screen.field("Search"))
    screen.window.makeFirstResponder(field)
    field.currentEditor()?.selectedRange = NSRange(location: 4, length: 6)

    let place = try #require(KeyboardPlace(in: screen.window))
    try await screen.cover()
    screen.page.text = "abc"
    screen.page.isCovered = false
    await place.giveBack()

    #expect(field.currentEditor()?.string == "abc")
    #expect(field.currentEditor()?.selectedRange == NSRange(location: 3, length: 0))
  }

  @Test
  func `a view that only SwiftUI focuses takes the keys again`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    screen.page.focusRequests += 1
    try await screen.wait { screen.page.isFocused }

    let place = try #require(KeyboardPlace(in: screen.window))
    try await screen.cover()
    #expect(!screen.page.isFocused)
    screen.page.isCovered = false
    await place.giveBack()

    try await screen.wait { screen.page.isFocused }
    screen.press(.downArrow)
    try await screen.wait { screen.page.steps == 1 }
  }

  @Test
  func `a list takes the keys again`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    let table = try #require(screen.view(NSTableView.self))
    screen.window.makeFirstResponder(table)

    let place = try #require(KeyboardPlace(in: screen.window))
    try await screen.cover()
    screen.page.isCovered = false
    await place.giveBack()

    #expect(screen.window.firstResponder === table)
    screen.press(.downArrow)
    try await screen.wait { screen.page.row == 3 }
  }

  @Test
  func `what took the keyboard meanwhile keeps it`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    let field = try #require(screen.field("Search"))
    let other = try #require(screen.field("Name"))
    screen.window.makeFirstResponder(field)

    let place = try #require(KeyboardPlace(in: screen.window))
    try await screen.cover()
    screen.page.isCovered = false
    async let givenBack: Void = place.giveBack()
    while !other.isEnabled {
      await Task.yield()
    }
    screen.window.makeFirstResponder(other)
    await givenBack

    #expect(field.currentEditor() == nil)
    #expect(other.currentEditor() != nil)
  }

  @Test
  func `a cover that takes the keyboard on its way out is waited for`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    let field = try #require(screen.field("Search"))
    screen.window.makeFirstResponder(field)

    let place = try #require(KeyboardPlace(in: screen.window))
    try await screen.cover()
    let cover = try #require(screen.field("Cover"))
    screen.window.makeFirstResponder(nil)
    async let givenBack: Void = place.giveBack()
    await Task.yield()
    screen.window.makeFirstResponder(cover)
    screen.page.isCovered = false
    #expect(cover.currentEditor() != nil)
    await givenBack

    #expect(field.currentEditor() != nil)
  }

  @Test
  func `a view that has gone gets nothing`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    screen.page.focusRequests += 1
    try await screen.wait { screen.page.isFocused }

    let place = try #require(KeyboardPlace(in: screen.window))
    try await screen.cover()
    screen.page.showsFocusable = false
    screen.page.isCovered = false
    try await screen.wait { screen.field("Search")?.isEnabled == true }
    await place.giveBack()

    try await screen.wait { screen.field("Cover") == nil }
    #expect(KeyboardPlace(in: screen.window) == nil)
  }

  @Test
  func `a page covered again keeps its keyboard away`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    let field = try #require(screen.field("Search"))
    screen.window.makeFirstResponder(field)

    let place = try #require(KeyboardPlace(in: screen.window))
    try await screen.cover()
    screen.page.isCovered = false
    try await screen.wait { field.isEnabled }
    await place.giveBack(while: { false })

    #expect(field.currentEditor() == nil)
  }

  @Test
  func `a window nothing is focused in has no place`() async throws {
    let screen = try await Screen()
    defer { screen.window.close() }
    screen.window.makeFirstResponder(nil)
    #expect(KeyboardPlace(in: screen.window) == nil)
  }
}

@Observable
private final class Page {
  var isCovered = false
  var text = "hello world"
  var name = ""
  var row: Int? = 2
  var showsFocusable = true
  var focusRequests = 0
  var isFocused = false
  var steps = 0
}

private struct PageView: View {
  @Bindable var page: Page
  @FocusState private var isCoverFocused: Bool

  var body: some View {
    VStack {
      TextField("Search", text: $page.text)
      TextField("Name", text: $page.name)
      if page.showsFocusable {
        FocusableView(page: page)
      }
      List(selection: $page.row) {
        ForEach(0 ..< 9, id: \.self) { Text(verbatim: "Row \($0)") }
      }
    }
    .disabled(page.isCovered)
    .overlay {
      if page.isCovered {
        TextField("Cover", text: .constant(""))
          .focused($isCoverFocused)
          .task { isCoverFocused = true }
          .transition(.opacity)
      }
    }
    .animation(.easeOut(duration: 0.2), value: page.isCovered)
  }
}

private struct FocusableView: View {
  let page: Page
  @FocusState private var isFocused: Bool

  var body: some View {
    ScrollView { Text(verbatim: "Rows") }
      .focusable()
      .holdsKeyboard($isFocused)
      .onKeyPress(.downArrow) {
        page.steps += 1
        return .handled
      }
      .onChange(of: page.focusRequests) { isFocused = true }
      .onChange(of: isFocused) { page.isFocused = $1 }
  }
}

@MainActor
private final class Screen {
  let page: Page = .init()
  let window: NSWindow

  init() async throws {
    window = FrontWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 500, height: 500),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(rootView: PageView(page: page).frame(width: 500, height: 500))
    window.orderFrontRegardless()
    try await wait { self.field("Search") != nil && self.view(NSTableView.self) != nil }
  }

  func cover() async throws {
    window.makeFirstResponder(nil)
    page.isCovered = true
    try await wait { self.field("Cover")?.currentEditor() != nil }
  }

  func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 150 where !isDone() {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(isDone())
  }

  func press(_ key: NSEvent.SpecialKey) {
    let characters = String(key.unicodeScalar)
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      let event = NSEvent.keyEvent(
        with: type,
        location: .zero,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: 125,
      )
      event.map(window.sendEvent)
    }
  }

  func field(_ placeholder: String) -> NSTextField? {
    views(in: window.contentView).lazy.compactMap { $0 as? NSTextField }.first { $0.placeholderString == placeholder }
  }

  func view<View: NSView>(_: View.Type) -> View? {
    views(in: window.contentView).lazy.compactMap { $0 as? View }.first
  }

  private func views(in view: NSView?) -> [NSView] {
    guard let view else { return [] }
    return [view] + view.subviews.flatMap { views(in: $0) }
  }
}

private final class FrontWindow: NSWindow {
  override var isKeyWindow: Bool {
    true
  }

  override var canBecomeKey: Bool {
    true
  }
}
