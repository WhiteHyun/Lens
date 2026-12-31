import AppKit
import ComposableArchitecture
import SettingsUI
import SwiftUI
import Testing
import WorkspaceChromeUI
@testable import SettingsFeature

@MainActor
@Suite(.serialized)
struct SettingsWindowTests {
  @Test
  func `the page list has the keyboard as the window opens, and its keys go from page to page`() async throws {
    let screen = try await Screen()
    defer { screen.close() }

    screen.press(.downArrow)
    try await screen.wait { screen.store.selectedTab == .capture }
    screen.press(.end)
    try await screen.wait { screen.store.selectedTab == .shortcuts }
    screen.press(.downArrow)
    screen.press(.upArrow)
    try await screen.wait { screen.store.selectedTab == .privacy }
    screen.press(.home)
    try await screen.wait { screen.store.selectedTab == .general }
    #expect(screen.isListFocused)
  }

  @Test
  func `a page comes with the press, and the list has the keyboard then`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.search()

    screen.mouse(.leftMouseDown, at: screen.row(.https))
    try await screen.wait { screen.store.selectedTab == .https }
    screen.mouse(.leftMouseUp, at: screen.row(.https))
    try await screen.wait { screen.isListFocused }
    #expect(screen.store.selectedTab == .https)
    screen.press(.upArrow)
    try await screen.wait { screen.store.selectedTab == .capture }
  }

  @Test
  func `the list has the page in view selected, and none while results are shown`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.store.send(.pageChosen(.account))
    try await screen.wait { screen.table?.selectedRow == SettingsTab.allCases.firstIndex(of: .account) }
    #expect(screen.table?.selectionHighlightStyle == NSTableView.SelectionHighlightStyle.none)

    try await screen.search("인증서")
    try await screen.wait { screen.table?.selectedRow == -1 }
  }

  @Test
  func `the arrow keys go through the results with the caret in the field, and Return opens the selected one`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.search("인증서")
    #expect(screen.store.selectedResult == .macCertificate)

    screen.press(.downArrow)
    try await screen.wait { screen.store.selectedResult == .simulatorCertificate }
    screen.press(.downArrow)
    try await screen.wait { screen.store.selectedResult == .deviceGuides }
    screen.press(.upArrow)
    try await screen.wait { screen.store.selectedResult == .simulatorCertificate }
    #expect(screen.isSearchFocused)

    screen.press(.return)
    try await screen.wait { screen.store.selectedDestination == .simulatorCertificate }
    #expect(screen.store.selectedTab == .https)
    try await screen.wait { screen.isListFocused }
  }

  @Test
  func `asked for again, the search field has all of its text selected`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.search("port")
    screen.keyboard.focusSearch()
    try await screen.wait { screen.editor?.selectedRange == NSRange(location: 0, length: 4) }
  }

  @Test
  func `escape brings the page back as it was left, and once more goes to the page list`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    let page = try #require(screen.page)
    screen.scroll(to: 400)
    try await screen.search("인증서")

    screen.press(.escape)
    try await screen.wait { screen.store.searchText.isEmpty }
    #expect(screen.isSearchFocused)
    #expect(screen.page === page)
    #expect(screen.offset == 400)

    screen.press(.escape)
    try await screen.wait { screen.isListFocused }
    #expect(screen.offset == 400)
  }

  @Test
  func `the arrow keys are the input method's while text is composed`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.search("인증서")
    let editor = try #require(screen.editor)
    let end = NSRange(location: 3, length: 0)
    editor.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: end)
    #expect(editor.hasMarkedText())

    screen.press(.downArrow)
    try await Task.sleep(for: .milliseconds(200))
    #expect(screen.store.selectedResult == screen.store.searchResults.first)
    #expect(screen.isSearchFocused)
  }

  @Test
  func `down in the empty field goes on to the page list`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.search()
    screen.press(.downArrow)
    try await screen.wait { screen.isListFocused }
    #expect(screen.store.selectedTab == .general)
  }

  @Test
  func `a page comes back where it was left, in its first frame`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.scroll(to: 400)
    try await screen.choose { $0.send(.pageChosen(.mcp)) }
    #expect(screen.offset == 0)
    screen.scroll(to: 250)

    try await screen.choose { $0.send(.pageChosen(.general)) }
    #expect(screen.offset == 400)
    try await screen.choose { $0.send(.pageChosen(.mcp)) }
    #expect(screen.offset == 250)
  }

  @Test
  func `opened from somewhere else a page is at its top, and a setting in sight`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.scroll(to: 400)
    try await screen.choose { $0.send(.pageChosen(.mcp)) }
    try await screen.choose { $0.send(.select(.general)) }
    #expect(screen.offset == 0)

    screen.scroll(to: 400)
    screen.store.send(.select(.general))
    try await screen.wait { screen.offset == 0 }

    try await screen.choose { $0.send(.reveal(.mcpControl)) }
    let place = PageStub.place(of: .mcpControl)
    #expect(screen.offset < place && place < screen.offset + 640)
    screen.scroll(to: 0)
    screen.store.send(.reveal(.mcpControl))
    try await screen.wait { screen.offset > 0 }
    #expect(screen.offset < place && place < screen.offset + 640)
  }

  @Test
  func `the window opens again where it was closed, with the keyboard in the page list`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.scroll(to: 400)
    try await screen.search("인증서")

    screen.window.close()
    try await screen.wait { screen.store.searchText.isEmpty }
    screen.window.orderFrontRegardless()
    try await screen.wait { screen.isListFocused }
    #expect(screen.offset == 400)
  }
}

private struct PageStub: View {
  private static let gap: CGFloat = 300
  private static let row: CGFloat = 40

  let tab: SettingsTab

  static func place(of setting: SettingsDestination) -> CGFloat {
    let index = settings(of: setting.tab).firstIndex(of: setting) ?? 0
    return CGFloat(index) * (gap + row) + gap + row / 2
  }

  private static func settings(of tab: SettingsTab) -> [SettingsDestination] {
    SettingsDestination.allCases.filter { $0.tab == tab }
  }

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Self.settings(of: tab)) { setting in
        Color.clear.frame(height: Self.gap)
        Text(verbatim: setting.rawValue)
          .frame(height: Self.row)
          .settingsAnchor(setting)
      }
      Color.clear.frame(height: 1000)
    }
  }
}

private enum Key {
  case downArrow
  case end
  case escape
  case home
  case `return`
  case upArrow

  var characters: String {
    switch self {
    case .downArrow: String(NSEvent.SpecialKey.downArrow.unicodeScalar)
    case .end: String(NSEvent.SpecialKey.end.unicodeScalar)
    case .escape: "\u{1B}"
    case .home: String(NSEvent.SpecialKey.home.unicodeScalar)
    case .return: "\r"
    case .upArrow: String(NSEvent.SpecialKey.upArrow.unicodeScalar)
    }
  }

  var code: UInt16 {
    switch self {
    case .downArrow: 125
    case .end: 119
    case .escape: 53
    case .home: 115
    case .return: 36
    case .upArrow: 126
    }
  }
}

@MainActor
private final class Screen {
  private static let size: CGSize = .init(width: 840, height: 640)

  let store: StoreOf<SettingsFeature>
  let keyboard: PageKeyboard = .init(page: nil)
  let window: NSWindow

  init() async throws {
    store = Store(initialState: SettingsFeature.State()) { SettingsFeature() }
    window = FrontWindow(
      contentRect: NSRect(origin: CGPoint(x: -4000, y: -4000), size: Self.size),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let root = SettingsView(store: store) { tab, _ in PageStub(tab: tab) }
      .environment(keyboard)
      .frame(width: Self.size.width, height: Self.size.height)
    window.contentViewController = NSHostingController(rootView: root)
    window.orderFrontRegardless()
    try await wait { self.isListFocused && self.page != nil }
  }

  func close() {
    window.close()
  }

  var table: NSTableView? {
    views(in: window.contentView).lazy.compactMap { $0 as? NSTableView }.first
  }

  var isListFocused: Bool {
    window.firstResponder is NSTableView
  }

  var editor: NSTextView? {
    window.firstResponder as? NSTextView
  }

  var isSearchFocused: Bool {
    editor?.isFieldEditor == true
  }

  var page: NSScrollView? {
    views(in: window.contentView).lazy.compactMap { $0 as? NSScrollView }
      .first { !($0.documentView is NSTableView) && $0.frame.width > 400 && $0.alphaValue > 0 }
  }

  var offset: CGFloat {
    guard let page else { return .nan }
    return page.contentView.bounds.minY + page.contentInsets.top
  }

  func scroll(to offset: CGFloat) {
    guard let page else { return }
    page.contentView.scroll(to: NSPoint(x: 0, y: offset - page.contentInsets.top))
    page.reflectScrolledClipView(page.contentView)
  }

  func choose(sourceLocation: SourceLocation = #_sourceLocation, _ action: (StoreOf<SettingsFeature>) -> Void) async throws {
    let before = page
    action(store)
    for _ in 0 ..< 3000 {
      if let page, page !== before {
        return
      }
      try await Task.sleep(for: .milliseconds(1))
    }
    Issue.record("no other page", sourceLocation: sourceLocation)
  }

  func search(_ text: String? = nil) async throws {
    keyboard.focusSearch()
    try await wait { self.isSearchFocused }
    guard let text else { return }
    editor?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    try await wait { self.store.searchText == text }
  }

  func press(_ key: Key) {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      let event = NSEvent.keyEvent(
        with: type,
        location: .zero,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        characters: key.characters,
        charactersIgnoringModifiers: key.characters,
        isARepeat: false,
        keyCode: key.code,
      )
      event.map(window.sendEvent)
    }
  }

  func mouse(_ type: NSEvent.EventType, at place: CGPoint) {
    let event = NSEvent.mouseEvent(
      with: type,
      location: NSPoint(x: place.x, y: Self.size.height - place.y),
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    )
    event.map(window.sendEvent)
  }

  func row(_ tab: SettingsTab) -> CGPoint {
    let index = SettingsTab.allCases.firstIndex(of: tab) ?? 0
    let list: CGFloat = 20 + 28 + 20
    return CGPoint(x: 110, y: list + 34 * CGFloat(index) + 15)
  }

  func wait(sourceLocation: SourceLocation = #_sourceLocation, until isDone: () -> Bool) async throws {
    for _ in 0 ..< 250 where !isDone() {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(isDone(), sourceLocation: sourceLocation)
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
