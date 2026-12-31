import AppKit
import ComposableArchitecture
import SwiftUI
import Testing
@testable import AlertUI

@MainActor
@Suite(.serialized)
struct DialogGuardTests {
  private let clock: TestClock = .init()

  @Test
  func `a click in the first second answers nothing`() async throws {
    let page = try await GuardedPage(opensByItself: true, clock: clock)
    defer { page.close() }
    #expect(page.answers.isDimmed == true)

    try await page.click()
    await clock.advance(by: .milliseconds(990))
    try await page.click()
    #expect(page.answers.given == [])
    #expect(page.answers.isDimmed == true)

    await clock.advance(by: .milliseconds(10))
    try await page.settle { page.answers.isDimmed == false }
    try await page.click()
    #expect(page.answers.given == [.continued])
  }

  @Test(arguments: [Key.return, .enter, .escape, .commandPeriod])
  func `a key in the first second answers nothing`(key: Key) async throws {
    let page = try await GuardedPage(opensByItself: true, clock: clock)
    defer { page.close() }

    try page.press(key)
    #expect(page.answers.given == [])

    await clock.advance(by: DialogGuard.duration)
    try await page.settle { page.answers.isDimmed == false }
    try page.press(key)
    #expect(page.answers.given == [key.cancels ? .escaped : .returned])
  }

  @Test(arguments: [Key.return, .escape, .commandPeriod])
  func `a key held down since before the dialog came never answers it`(key: Key) async throws {
    let page = try await GuardedPage(opensByItself: true, clock: clock)
    defer { page.close() }
    await clock.advance(by: DialogGuard.duration)
    try await page.settle { page.answers.isDimmed == false }

    try page.press(key, isRepeat: true)
    #expect(page.answers.given == [])
    try page.press(key)
    #expect(page.answers.given.count == 1)
  }

  @Test
  func `a dialog that was asked for answers at once`() async throws {
    let page = try await GuardedPage(opensByItself: false, clock: clock)
    defer { page.close() }
    #expect(page.answers.isDimmed == false)

    try await page.click()
    try page.press(.return)
    #expect(page.answers.given == [.continued, .returned])
  }

  @Test(arguments: [AlertAction.Shortcut.return, .cancel, .none], [true, false])
  func `Return presses the button that has it in an alert, and goes no further`(
    shortcut: AlertAction.Shortcut,
    opensByItself: Bool,
  ) async throws {
    let menuBar = MenuBar()
    defer { menuBar.remove() }
    let page = try await GuardedPage(alertButton: shortcut, opensByItself: opensByItself, clock: clock)
    defer { page.close() }

    if opensByItself {
      try page.press(.return)
      #expect(page.answers.given == [])
      await clock.advance(by: DialogGuard.duration)
      try await Task.sleep(for: .milliseconds(50))
    }
    try page.press(.commandReturn)
    try page.press(.return, isRepeat: true)
    #expect(menuBar.presses == 0)
    #expect(page.answers.given == [])

    try page.press(.return)
    #expect(page.answers.given == (shortcut == .return ? [.continued] : []))
    #expect(page.answers.isPresented == (shortcut != .return))
  }

  @Test
  func `Return while a character is being composed answers from the field`() async throws {
    let page = try await GuardedPage(alertButton: .return, opensByItself: false, hasField: true, clock: clock)
    defer { page.close() }
    let field = try #require(page.textField)
    try #require(page.window.makeFirstResponder(field))
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.setMarkedText(
      "ㅎ",
      selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0),
    )

    try page.press(.return)
    #expect(page.answers.given == [])
    try page.window.sendEvent(Key.return.event(in: page.window))
    #expect(page.answers.given == [.continued])
    #expect(!page.answers.isPresented)
  }

  @Test
  func `a dialog over a page that is switched off can be answered`() async throws {
    let page = try await GuardedPage(opensByItself: false, isPageEnabled: false, clock: clock)
    defer { page.close() }
    #expect(page.answers.isDimmed == false)

    try await page.click()
    #expect(page.answers.given == [.continued])
  }

  @Test
  func `Return never goes past a dialog that came by itself`() async throws {
    let menuBar = MenuBar()
    defer { menuBar.remove() }
    let page = try await GuardedPage(opensByItself: true, clock: clock)
    defer { page.close() }

    try page.press(.commandReturn)
    await clock.advance(by: DialogGuard.duration)
    try await page.settle { page.answers.isDimmed == false }
    try page.press(.commandReturn)
    #expect(menuBar.presses == 0)
    #expect(page.answers.given == [])

    page.answers.isPresented = false
    try await page.settle { !LensDialogPresence.isPresenting(in: page.window) }
    try page.press(.commandReturn)
    #expect(menuBar.presses == 1)
  }

  @Test
  func `each dialog that comes gets a second of its own`() async throws {
    let page = try await GuardedPage(opensByItself: true, clock: clock)
    defer { page.close() }
    await clock.advance(by: DialogGuard.duration)
    try await page.settle { page.answers.isDimmed == false }

    page.answers.isPresented = false
    try await page.settle { !LensDialogPresence.isPresenting(in: page.window) }
    page.answers.isPresented = true
    try await page.settle { page.answers.isDimmed == true }
    try page.press(.return)
    #expect(page.answers.given == [])
  }

  @Test(arguments: [Key.return, .escape, .commandPeriod])
  func `an alert over every window waits its second too`(key: Key) async throws {
    let answers = Answers()
    let panel = AlertPanel(guardClock: clock)
    panel.present(AlertContent(
      title: "Title",
      message: "Message",
      actions: [
        AlertAction(verbatimTitle: "Deny", role: .secondary, shortcut: .cancel) { answers.given.append(.escaped) },
        AlertAction(verbatimTitle: "OK", role: .primary, shortcut: .return) { answers.given.append(.continued) },
      ],
      opensByItself: true,
    ))
    defer { panel.dismiss() }
    let window = try #require(panelWindow)
    window.layoutIfNeeded()

    try window.sendEvent(key.event(in: window))
    #expect(answers.given == [])
    #expect(panelWindow != nil)

    await clock.advance(by: DialogGuard.duration)
    try await Task.sleep(for: .milliseconds(50))
    try window.sendEvent(key.event(in: window, isRepeat: true))
    #expect(answers.given == [])
    #expect(panelWindow != nil)

    try window.sendEvent(key.event(in: window))
    #expect(answers.given == [key.cancels ? .escaped : .continued])
    #expect(panelWindow == nil)
  }

  private var panelWindow: NSWindow? {
    NSApplication.shared.windows.first { String(describing: type(of: $0)) == "PanelWindow" && $0.isVisible }
  }
}

enum Key {
  case commandPeriod
  case commandReturn
  case enter
  case escape
  case `return`

  var cancels: Bool {
    self == .escape || self == .commandPeriod
  }

  @MainActor
  func event(in window: NSWindow, isRepeat: Bool = false) throws -> NSEvent {
    let (characters, keyCode): (String, UInt16) =
      switch self {
      case .commandPeriod: (".", 47)
      case .enter: ("\u{3}", 76)
      case .escape: ("\u{1b}", 53)
      case .commandReturn, .return: ("\r", 36)
      }
    let modifiers: NSEvent.ModifierFlags =
      switch self {
      case .commandPeriod, .commandReturn: .command
      case .enter: .numericPad
      case .escape, .return: []
      }
    return try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: isRepeat,
      keyCode: keyCode,
    ))
  }
}

@MainActor
private final class MenuBar: NSObject {
  private(set) var presses = 0
  private let previous: NSMenu? = NSApplication.shared.mainMenu

  override init() {
    super.init()
    let item = NSMenuItem(title: "Item", action: #selector(itemSelected), keyEquivalent: "\r")
    item.target = self
    let menu = NSMenu(title: "Menu")
    menu.addItem(item)
    let bar = NSMenu()
    bar.addItem(withTitle: "Menu", action: nil, keyEquivalent: "").submenu = menu
    NSApplication.shared.mainMenu = bar
  }

  func remove() {
    NSApplication.shared.mainMenu = previous
  }

  @objc
  private func itemSelected() {
    presses += 1
  }
}

@MainActor
@Observable
private final class Answers {
  enum Answer {
    case continued
    case escaped
    case returned
    case leaked
  }

  var isPresented = true
  var text = ""
  var given: [Answer] = []
  @ObservationIgnored var isDimmed: Bool?
}

@MainActor
private final class GuardedPage {
  let answers: Answers
  let window: NSWindow

  convenience init(opensByItself: Bool, isPageEnabled: Bool = true, clock: TestClock<Duration>) async throws {
    let answers = Answers()
    let content = GuardedPageView(answers: answers, opensByItself: opensByItself).disabled(!isPageEnabled)
    self.init(answers: answers, content: content, clock: clock)
    try await settle { answers.isDimmed != nil }
  }

  convenience init(
    alertButton shortcut: AlertAction.Shortcut,
    opensByItself: Bool,
    hasField: Bool = false,
    clock: TestClock<Duration>,
  ) async throws {
    let answers = Answers()
    let content = GuardedAlertView(
      answers: answers,
      shortcut: shortcut,
      opensByItself: opensByItself,
      hasField: hasField,
    )
    self.init(answers: answers, content: content, clock: clock)
    try await settle { LensDialogPresence.isPresenting(in: window) && (!hasField || textField != nil) }
  }

  private init(answers: Answers, content: some View, clock: TestClock<Duration>) {
    self.answers = answers
    window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(rootView: content.environment(\.dialogGuardClock, clock))
    window.orderFrontRegardless()
  }

  var textField: NSTextField? {
    var views = [window.contentView?.superview].compactMap(\.self)
    while let view = views.popLast() {
      if let field = view as? NSTextField, field.isEditable {
        return field
      }
      views += view.subviews
    }
    return nil
  }

  func close() {
    window.close()
  }

  func click() async throws {
    let center = try CGPoint(x: #require(window.contentView).frame.midX, y: #require(window.contentView).frame.midY)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      try window.sendEvent(#require(NSEvent.mouseEvent(
        with: type,
        location: center,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1,
      )))
    }
    try await Task.sleep(for: .milliseconds(20))
  }

  func press(_ key: Key, isRepeat: Bool = false) throws {
    try NSApplication.shared.sendEvent(key.event(in: window, isRepeat: isRepeat))
  }

  func settle(_ isSettled: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 100 where !isSettled() {
      try await Task.sleep(for: .milliseconds(20))
    }
    try #require(isSettled(), sourceLocation: sourceLocation)
  }
}

private struct GuardedPageView: View {
  @Bindable var answers: Answers
  let opensByItself: Bool

  var body: some View {
    Color.clear
      .frame(minWidth: 600, minHeight: 400)
      .lensDialog(
        isPresented: $answers.isPresented,
        opensByItself: opensByItself,
        onEscape: { answers.given.append(.escaped) },
        onReturn: { answers.given.append(.returned) },
      ) {
        DialogProbe(answers: answers)
      }
  }
}

private struct GuardedAlertView: View {
  @Bindable var answers: Answers
  let shortcut: AlertAction.Shortcut
  let opensByItself: Bool
  let hasField: Bool

  var body: some View {
    Button("Save Rule") { answers.given.append(.leaked) }
      .keyboardShortcut(.defaultAction)
      .frame(minWidth: 600, minHeight: 400)
      .lensAlert(isPresented: $answers.isPresented) {
        AlertContent(
          title: "Title",
          message: "Message",
          input: hasField ? AlertInput(placeholder: "Name", text: $answers.text) : nil,
          actions: [
            AlertAction(verbatimTitle: "OK", role: .primary, shortcut: shortcut) { answers.given.append(.continued) }
          ],
          opensByItself: opensByItself,
        )
      }
  }
}

private struct DialogProbe: View {
  @Environment(\.isEnabled) private var isEnabled
  let answers: Answers

  var body: some View {
    Button { answers.given.append(.continued) } label: {
      Color.gray.frame(width: 300, height: 200)
    }
    .buttonStyle(.plain)
    .keyboardShortcut(.defaultAction)
    .onChange(of: isEnabled, initial: true) { answers.isDimmed = !isEnabled }
  }
}
