import AppKit
import ComposableArchitecture
import SwiftUI
import Testing
@testable import CommandBarFeature

@MainActor
@Suite(.serialized)
struct CommandBarHostTests {
  @Test(arguments: [0, 20, 60, 150, 300, 600])
  func `a bar opened again has the keyboard, however far the last one has faded`(milliseconds: Int) async throws {
    let screen = Screen()
    defer { screen.window.close() }

    for opening in 1 ... 3 {
      screen.open()
      try await screen.wait { screen.barHasKeyboard }
      #expect(screen.barHasKeyboard, "opening \(opening)")
      screen.close()
      if milliseconds > 0 {
        try await Task.sleep(for: .milliseconds(milliseconds))
      }
    }
  }

  @Test
  func `a bar opened, closed and opened within one turn has the keyboard`() async throws {
    let screen = Screen()
    defer { screen.window.close() }
    screen.open()
    try await screen.wait { screen.barHasKeyboard }

    screen.close()
    screen.open()
    #expect(!screen.barHasKeyboard)
    screen.close()
    screen.open()
    try await screen.wait { screen.barHasKeyboard }
    #expect(screen.barHasKeyboard)
  }

  @Test
  func `⌘W closes the bar and goes no further, which would close the window`() async throws {
    let screen = Screen()
    defer { screen.window.close() }
    #expect(!screen.pressCommandW())

    screen.open()
    try await screen.wait { screen.barHasKeyboard }
    #expect(screen.pressCommandW())
    #expect(!screen.isOpen)
    try await screen.wait { !screen.barHasKeyboard }
    #expect(!screen.pressCommandW())
  }

  @Test
  func `Return runs the marked command while a Korean syllable is composed`() async throws {
    let screen = Screen(commands: ["레이아웃 전환", "레코드 열기", "레코드 저장"])
    defer { screen.window.close() }
    screen.open()
    try await screen.wait { screen.barHasKeyboard }
    let editor = try #require(screen.window.firstResponder as? NSTextView)
    let caret = NSRange(location: 1, length: 0)
    let place = NSRange(location: NSNotFound, length: 0)

    editor.setMarkedText("레", selectedRange: caret, replacementRange: place)
    #expect(screen.results == ["레이아웃 전환", "레코드 열기", "레코드 저장"])
    editor.setMarkedText("렠", selectedRange: caret, replacementRange: place)
    #expect(screen.results == ["레이아웃 전환", "레코드 열기", "레코드 저장"])
    screen.press("\u{F701}", code: 125)
    try await screen.wait { screen.selection == "레코드 열기" }
    #expect(editor.string == "렠")
    #expect(editor.markedRange() == NSRange(location: 0, length: 1))
    editor.insertText("레", replacementRange: place)
    editor.setMarkedText("코", selectedRange: caret, replacementRange: place)
    #expect(screen.results == ["레코드 열기", "레코드 저장"])

    screen.press("\u{F701}", code: 125)
    try await screen.wait { screen.selection == "레코드 저장" }
    #expect(editor.string == "레코")
    #expect(editor.markedRange() == NSRange(location: 1, length: 1))

    editor.insertText("코", replacementRange: place)
    screen.press("\r", code: 36)
    try await screen.wait { !screen.ran.value.isEmpty }
    #expect(screen.ran.value == ["레코드 저장"])
  }

  @Test
  func `what is composed in another window doesn't reach the bar`() async throws {
    let screen = Screen(commands: ["레이아웃 전환", "레코드 열기", "레코드 저장"])
    defer { screen.window.close() }
    screen.open()
    try await screen.wait { screen.barHasKeyboard }

    let other = NSWindow(contentRect: screen.window.frame, styleMask: [.titled], backing: .buffered, defer: false)
    other.isReleasedWhenClosed = false
    defer { other.close() }
    let editor = NSTextView(frame: other.frame)
    other.contentView = editor
    editor.setMarkedText(
      "저장",
      selectedRange: NSRange(location: 2, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0),
    )
    #expect(editor.hasMarkedText())
    #expect(screen.results.count == 3)
  }

  @Test
  func `a bar closed before it has the keyboard doesn't take it`() async throws {
    let screen = Screen()
    defer { screen.window.close() }
    screen.open()
    screen.close()
    for _ in 0 ..< 30 {
      try await Task.sleep(for: .milliseconds(20))
      #expect(!screen.barHasKeyboard)
    }
  }
}

@MainActor
private final class Screen {
  let window: NSWindow
  let ran: LockIsolated<[Command.ID]> = .init([])
  private let store: StoreOf<CommandBarFeature>

  init(commands titles: [String] = ["Rules"]) {
    store = Store(initialState: CommandBarFeature.State()) { CommandBarFeature() } withDependencies: { [ran] in
      $0.commandBar.commands = {
        titles.map { Command(id: $0, verbatimTitle: $0, kind: .navigation, symbol: "list.bullet", isSuggested: true) }
      }
      $0.commandBar.returnKeyboard = { _ in }
      $0.commandBar.run = { id in ran.withValue { $0.append(id) } }
    }
    window = FrontWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 600),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Color.white.frame(width: 900, height: 600).commandBarHost(store))
    window.orderFrontRegardless()
  }

  var barHasKeyboard: Bool {
    window.firstResponder is NSTextView
  }

  var isOpen: Bool {
    store.isPresented
  }

  var results: [Command.ID] {
    store.results.map(\.id)
  }

  var selection: Command.ID? {
    store.selection
  }

  func press(_ characters: String, code: UInt16) {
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
        keyCode: code,
      )
      event.map(window.sendEvent)
    }
  }

  func pressCommandW() -> Bool {
    let event = NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "w",
      charactersIgnoringModifiers: "w",
      isARepeat: false,
      keyCode: 13,
    )
    return event.map(window.performKeyEquivalent) == true
  }

  func open() {
    window.makeFirstResponder(nil)
    store.send(.toggleButtonTapped)
  }

  func close() {
    store.send(.dismissed)
  }

  func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 75 where !isDone() {
      try await Task.sleep(for: .milliseconds(20))
    }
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
