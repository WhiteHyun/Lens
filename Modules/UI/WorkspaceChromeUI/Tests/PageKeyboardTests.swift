import AppKit
import SwiftUI
import Testing
@testable import WorkspaceChromeUI

struct WorkspacePageTests {
  @Test
  func `the pages have the keys one to four in the order of the tiles`() {
    #expect(WorkspacePage.allCases == [.allTraffic, .rules, .sessions, .collections])
    #expect(WorkspacePage.allCases.map(\.shortcut) == ["⌘1", "⌘2", "⌘3", "⌘4"])
    #expect(WorkspacePage.allCases.map(\.key) == ["1", "2", "3", "4"])
  }
}

@MainActor
@Suite(.serialized)
struct PageKeyboardTests {
  @Test
  func `a chosen page's list has the keys`() async throws {
    let screen = try await Screen()
    defer { screen.close() }

    screen.choose(.sessions)
    try await screen.wait { screen.window.firstResponder is NSTableView }
    screen.press(.downArrow)
    try await screen.wait { screen.model.run == 0 }

    screen.choose(.allTraffic)
    try await screen.wait { screen.model.isListFocused }
    screen.press(.downArrow)
    try await screen.wait { screen.model.steps == 1 }
    #expect(screen.model.entered == 0)
  }

  @Test
  func `the open page chosen again takes the keys from its search field`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.search()

    screen.choose(.allTraffic)
    try await screen.wait { screen.model.isListFocused }
    #expect(screen.field?.currentEditor() == nil)
  }

  @Test
  func `an empty page's list has the keys with its first row`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.model.hasRows = false
    screen.choose(.allTraffic)
    try await Task.sleep(for: .milliseconds(700))
    #expect(!screen.model.isListFocused)

    screen.model.hasRows = true
    try await screen.wait { screen.model.isListFocused }
  }

  @Test
  func `what is typed in meanwhile keeps the keys`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.model.hasRows = false
    screen.choose(.allTraffic)
    try await screen.search()
    try await Task.sleep(for: .milliseconds(700))

    screen.model.hasRows = true
    try await Task.sleep(for: .milliseconds(700))
    #expect(!screen.model.isListFocused)
    #expect(screen.field?.currentEditor() != nil)
  }

  @Test
  func `a list whose rows went has the keys again with the next one`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.choose(.allTraffic)
    try await screen.wait { screen.model.isListFocused }

    screen.model.hasRows = false
    try await screen.wait { !screen.model.isListFocused }
    try await Task.sleep(for: .milliseconds(700))
    screen.model.hasRows = true
    try await screen.wait { screen.model.isListFocused }
  }

  @Test
  func `the list that covers another has the keys, then the other again`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.choose(.allTraffic)
    try await screen.wait { screen.model.isListFocused }

    withAnimation(.easeOut(duration: 0.2)) { screen.model.showsQueue = true }
    try await screen.wait { screen.model.isQueueFocused }
    #expect(!screen.model.isListFocused)

    withAnimation(.easeOut(duration: 0.2)) { screen.model.showsQueue = false }
    try await screen.wait { screen.model.isListFocused }
  }

  @Test
  func `the list that takes another's place has the keys, there and back`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.choose(.sessions)
    try await screen.wait { screen.window.firstResponder is NSTableView }

    screen.model.isRunOpen = true
    try await screen.wait { screen.model.isRunFocused && screen.window.firstResponder is NSTableView }
    let opened = try #require(screen.window.firstResponder)
    try screen.clickBack()
    try await screen.wait { screen.window.firstResponder !== opened }
    #expect(!screen.model.isRunOpen)
    try await screen.wait { screen.window.firstResponder is NSTableView }
    screen.press(.downArrow)
    try await screen.wait { screen.model.run == 0 }
  }

  @Test
  func `a list that is uncovered leaves the keys to the field that has them`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.choose(.allTraffic)
    try await screen.wait { screen.model.isListFocused }
    screen.model.showsQueue = true
    try await screen.wait { screen.model.isQueueFocused }
    try await screen.search()

    screen.model.showsQueue = false
    try await Task.sleep(for: .milliseconds(300))
    #expect(!screen.model.isListFocused)
    #expect(screen.field?.currentEditor() != nil)
  }

  @Test
  func `a covered list gets no keys`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    var isCovered = true
    screen.keyboard.isCovered = { isCovered }
    screen.window.makeFirstResponder(nil)
    screen.keyboard.giveToListOnceFree()
    try await Task.sleep(for: .milliseconds(200))
    #expect(!screen.model.isListFocused)

    isCovered = false
    try await screen.wait { screen.model.isListFocused }
  }

  @Test
  func `the search field has the caret and all of its text selected`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.model.text = "status:404"
    #expect(screen.keyboard.canSearch)
    screen.keyboard.focusSearch()
    try await screen.wait { screen.field?.currentEditor()?.selectedRange == NSRange(location: 0, length: 10) }

    screen.field?.currentEditor()?.selectedRange = NSRange(location: 3, length: 0)
    screen.keyboard.focusSearch()
    #expect(screen.field?.currentEditor()?.selectedRange == NSRange(location: 0, length: 10))
  }

  @Test
  func `it knows whether its window is in front`() {
    let keyboard = PageKeyboard()
    #expect(!keyboard.isInFront)
    let window = NSWindow()
    window.isReleasedWhenClosed = false
    keyboard.window = window
    #expect(!keyboard.isInFront)

    let center = NotificationCenter.default
    center.post(name: NSWindow.didBecomeKeyNotification, object: window)
    #expect(keyboard.isInFront)
    let other = NSWindow()
    other.isReleasedWhenClosed = false
    center.post(name: NSWindow.didResignKeyNotification, object: other)
    #expect(keyboard.isInFront)
    center.post(name: NSWindow.didResignKeyNotification, object: window)
    #expect(!keyboard.isInFront)

    let front = FrontWindow()
    front.isReleasedWhenClosed = false
    keyboard.window = front
    #expect(keyboard.isInFront)
    center.post(name: NSWindow.didBecomeKeyNotification, object: window)
    keyboard.window = window
    #expect(!keyboard.isInFront)
  }

  @Test
  func `a page without a field can't be searched`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.choose(.rules)
    try await screen.wait { !screen.keyboard.canSearch }
    screen.choose(.sessions)
    try await screen.wait { screen.keyboard.canSearch }
    screen.model.isDisabled = true
    try await screen.wait { !screen.keyboard.canSearch }
  }

  @Test
  func `escape empties the field, then gives the keys to the list`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.model.text = "users"
    try await screen.search()

    screen.press(.escape)
    try await screen.wait { screen.model.text.isEmpty }
    #expect(screen.field?.currentEditor() != nil)
    #expect(screen.model.outerEscapes == 0)

    screen.press(.escape)
    try await screen.wait { screen.model.isListFocused }
    #expect(screen.model.outerEscapes == 0)
    #expect(screen.model.entered == 0)
  }

  @Test(arguments: [Key.downArrow, .return])
  func `down and return go on to the list, at a row`(key: Key) async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.model.text = "users"
    try await screen.search()

    screen.press(key)
    try await screen.wait { screen.model.isListFocused }
    #expect(screen.model.entered == 1)
    try await Task.sleep(for: .milliseconds(200))
    #expect(screen.model.isListFocused)
    #expect(screen.field?.currentEditor() == nil)
  }

  @Test(arguments: [Key.downArrow, .return])
  func `with no list to go to the caret stays`(key: Key) async throws {
    let screen = try await Screen()
    defer { screen.close() }
    screen.model.hasRows = false
    screen.model.text = "nothing"
    try await screen.search()

    screen.press(key)
    try await Task.sleep(for: .milliseconds(200))
    #expect(screen.field?.currentEditor() != nil)
    #expect(screen.model.entered == 0)
  }

  @Test
  func `the keys are the input method's while text is composed`() async throws {
    let screen = try await Screen()
    defer { screen.close() }
    try await screen.search()
    let editor = try #require(screen.field?.currentEditor() as? NSTextView)
    editor.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 0))
    #expect(editor.hasMarkedText())

    screen.press(.downArrow)
    try await Task.sleep(for: .milliseconds(200))
    #expect(screen.field?.currentEditor() != nil)
    #expect(screen.model.entered == 0)
  }
}

enum Key: CaseIterable {
  case downArrow
  case escape
  case `return`

  var characters: String {
    switch self {
    case .downArrow: String(NSEvent.SpecialKey.downArrow.unicodeScalar)
    case .escape: "\u{1B}"
    case .return: "\r"
    }
  }

  var code: UInt16 {
    switch self {
    case .downArrow: 125
    case .escape: 53
    case .return: 36
    }
  }
}

@Observable
private final class Model {
  var page: WorkspacePage = .allTraffic
  var isDisabled = false
  var hasRows = true
  var showsQueue = false
  var isRunOpen = false
  var text = ""
  var run: Int?
  var steps = 0
  var entered = 0
  var outerEscapes = 0
  var isListFocused = false
  var isQueueFocused = false
  var isRunFocused = false
}

private struct PagesView: View {
  @Bindable var model: Model

  var body: some View {
    Group {
      switch model.page {
      case .allTraffic: TrafficPage(model: model)
      case .sessions: SessionsPage(model: model)
      default: Text(verbatim: "Rules")
      }
    }
    .disabled(model.isDisabled)
    .onExitCommand { model.outerEscapes += 1 }
  }
}

private struct TrafficPage: View {
  @Bindable var model: Model
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack {
      HStack {
        TextField("Search", text: $model.text)
        if !model.text.isEmpty {
          Button("Clear") { model.text = "" }
        }
      }
      .pageSearch(.allTraffic, text: $model.text)
      ZStack {
        if model.hasRows {
          ScrollView { Text(verbatim: "Rows") }
            .focusable()
            .holdsKeyboard($isFocused)
            .pageList(.allTraffic, isActive: !model.showsQueue, focus: $isFocused) { model.entered += 1 }
            .onKeyPress(.downArrow) {
              model.steps += 1
              return .handled
            }
            .onChange(of: isFocused) { model.isListFocused = $1 }
            .onDisappear { model.isListFocused = false }
        }
        if model.showsQueue {
          QueueList(model: model)
            .transition(.opacity)
        }
      }
    }
  }
}

private struct QueueList: View {
  let model: Model
  @FocusState private var isFocused: Bool

  var body: some View {
    ScrollView { Text(verbatim: "Paused") }
      .onAppear { isFocused = true }
      .focusable()
      .holdsKeyboard($isFocused)
      .pageList(.allTraffic, focus: $isFocused) {
      }
      .onChange(of: isFocused) { model.isQueueFocused = $1 }
  }
}

private struct SessionsPage: View {
  let model: Model

  var body: some View {
    if model.isRunOpen {
      RunList(model: model)
    } else {
      RunsList(model: model)
    }
  }
}

private struct RunList: View {
  static let backHeight: CGFloat = 40

  let model: Model
  @State private var row: Int?
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(spacing: 0) {
      Button { withAnimation(.linear(duration: 0.2)) { model.isRunOpen = false } } label: { Color.gray }
        .buttonStyle(.plain)
        .frame(height: Self.backHeight)
      List(selection: $row) {
        ForEach(0 ..< 5, id: \.self) { Text(verbatim: "Request \($0)") }
      }
      .focused($isFocused)
      .pageList(.sessions, focus: $isFocused)
      .onChange(of: isFocused) { model.isRunFocused = $1 }
      .onDisappear { model.isRunFocused = false }
    }
  }
}

private struct RunsList: View {
  @Bindable var model: Model
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack {
      TextField("Search", text: $model.text)
        .pageSearch(.sessions, text: $model.text)
      List(selection: $model.run) {
        ForEach(0 ..< 5, id: \.self) { Text(verbatim: "Run \($0)") }
      }
      .focused($isFocused)
      .pageList(.sessions, focus: $isFocused) { model.run = 0 }
    }
  }
}

@MainActor
private final class Screen {
  let model: Model = .init()
  let keyboard: PageKeyboard = .init()
  let window: NSWindow

  init() async throws {
    window = FrontWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 500, height: 400),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    keyboard.window = window
    window.contentViewController = NSHostingController(
      rootView: PagesView(model: model).environment(keyboard).frame(width: 500, height: 400)
    )
    window.orderFrontRegardless()
    try await wait { self.field != nil && self.keyboard.canSearch }
    window.makeFirstResponder(nil)
    try await wait { !self.model.isListFocused }
  }

  func close() {
    window.close()
  }

  func choose(_ page: WorkspacePage) {
    model.page = page
    keyboard.page = page
    keyboard.giveToList()
  }

  func search() async throws {
    keyboard.focusSearch()
    try await wait { self.field?.currentEditor() != nil }
  }

  func wait(sourceLocation: SourceLocation = #_sourceLocation, until isDone: () -> Bool) async throws {
    for _ in 0 ..< 150 where !isDone() {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(isDone(), sourceLocation: sourceLocation)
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

  func clickBack() throws {
    let height = try #require(window.contentView).bounds.height
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = NSEvent.mouseEvent(
        with: type,
        location: NSPoint(x: 100, y: height - RunList.backHeight / 2),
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
  }

  var field: NSTextField? {
    views(in: window.contentView).lazy.compactMap { $0 as? NSTextField }.first { $0.placeholderString == "Search" }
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
