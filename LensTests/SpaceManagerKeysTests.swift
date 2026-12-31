import AlertUI
import AppKit
import SwiftUI
import Testing
import WorkspaceChromeUI
@testable import Lens

@MainActor
struct SpaceManagerKeysTests {
  @Test
  func `the page has no keyboard under the manager, and has it back after it`() async {
    let window = PageWindow()
    window.focusField(selecting: NSRange(location: 1, length: 2))
    let keys = SpaceManagerKeys()

    keys.take(in: window) {
    }
    #expect(window.firstResponder === window)
    await keys.giveBack()
    #expect(window.field.currentEditor()?.selectedRange == NSRange(location: 1, length: 2))
  }

  @Test
  func `a manager opened again before the page has the keyboard gives it back later`() async {
    let window = PageWindow()
    window.focusField(selecting: NSRange(location: 2, length: 0))
    let keys = SpaceManagerKeys()

    keys.take(in: window) {
    }
    keys.stop()
    keys.take(in: window) {
    }
    await keys.giveBack()
    #expect(window.field.currentEditor()?.selectedRange == NSRange(location: 2, length: 0))
  }

  @Test
  func `a manager that makes way for a new Space's page gives nothing back`() async {
    let window = PageWindow()
    window.focusField(selecting: NSRange(location: 0, length: 3))
    let keys = SpaceManagerKeys()

    keys.take(in: window) {
    }
    keys.forget()
    await keys.giveBack()
    #expect(window.firstResponder === window)
  }

  @Test
  func `no field of the page is a stop for Tab under the manager`() async throws {
    let shell = try await Shell()
    defer { shell.close() }
    shell.focusSearch(selecting: NSRange(location: 1, length: 2))
    try await shell.openManager()

    for _ in 0 ..< 3 {
      shell.window.selectNextKeyView(nil)
      #expect(shell.search?.currentEditor() == nil)
    }

    shell.model.isManaging = false
    try await shell.wait { shell.search?.currentEditor() != nil }
    #expect(shell.search?.currentEditor()?.selectedRange == NSRange(location: 1, length: 2))
  }

  @Test
  func `the page is disabled only once the manager is over it`() async throws {
    let shell = try await Shell(slide: .seconds(1))
    defer { shell.close() }
    shell.model.isManaging = true
    try await shell.wait { shell.name != nil }
    #expect(shell.search?.isEnabled == true)

    shell.window.makeFirstResponder(shell.search)
    try await shell.wait { shell.search?.isEnabled == false }
    #expect(shell.window.firstResponder === shell.window)
  }

  @Test
  func `Tab ends a name being edited in the manager`() async throws {
    try #require(!NSApp.isFullKeyboardAccessEnabled)
    let shell = try await Shell()
    defer { shell.close() }
    try await shell.openManager()
    shell.window.makeFirstResponder(shell.name)
    #expect(shell.name?.currentEditor() != nil)

    try NSApp.sendEvent(shell.window.key(48, characters: "\t"))
    #expect(shell.window.firstResponder === shell.window)

    try NSApp.sendEvent(shell.window.key(53))
    #expect(!shell.model.isManaging)
  }

  @Test
  func `Tab is left to what is in front of the manager`() async throws {
    let shell = try await Shell()
    defer { shell.close() }
    shell.model.isInFront = false
    try await shell.openManager()
    shell.window.makeFirstResponder(shell.name)

    try NSApp.sendEvent(shell.window.key(48, characters: "\t"))
    #expect(shell.window.firstResponder !== shell.window)
  }

  @Test
  func `a question asked before a Space opens keeps the keyboard until it is answered`() async throws {
    let shell = try await Shell()
    defer { shell.close() }
    shell.focusSearch(selecting: NSRange(location: 2, length: 0))
    try await shell.openManager()

    shell.model.isManaging = false
    shell.model.isAsking = true
    try await shell.wait { LensDialogPresence.takesKeys(in: shell.window) }
    try await Task.sleep(for: .milliseconds(700))
    #expect(shell.search?.currentEditor() == nil)

    shell.model.isAsking = false
    try await shell.wait { shell.search?.currentEditor() != nil }
    #expect(shell.search?.currentEditor()?.selectedRange == NSRange(location: 2, length: 0))
  }

  @Test
  func `Esc is the manager's unless something in the window has the keys`() throws {
    let window = PageWindow()
    window.makeFirstResponder(nil)
    #expect(try SpaceManagerKeys.isEscape(window.key(53), in: window))
    #expect(try !SpaceManagerKeys.isEscape(window.key(53, .command), in: window))
    #expect(try !SpaceManagerKeys.isEscape(window.key(36), in: window))

    #expect(try !SpaceManagerKeys.isEscape(PageWindow().key(53), in: window))

    window.focusField(selecting: NSRange(location: 0, length: 0))
    #expect(try !SpaceManagerKeys.isEscape(window.key(53), in: window))

    let body = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
    window.contentView?.addSubview(body)
    window.makeFirstResponder(body)
    #expect(window.firstResponder === body)
    #expect(try SpaceManagerKeys.isEscape(window.key(53), in: window))
  }
}

@MainActor
private final class Shell {
  let model: ShellModel = .init()
  let window: PageWindow = .init()
  private let keys: SpaceManagerKeys

  init(slide: Duration = .zero) async throws {
    keys = SpaceManagerKeys(slide: slide)
    window.contentView = NSHostingView(rootView: ShellView(model: model, keys: keys, window: window))
    window.orderFrontRegardless()
    try await wait { search != nil }
  }

  var search: NSTextField? {
    field(showing: "orders")
  }

  var name: NSTextField? {
    field(showing: "Team")
  }

  func close() {
    keys.stop()
    window.close()
  }

  func focusSearch(selecting range: NSRange) {
    window.makeFirstResponder(search)
    search?.currentEditor()?.selectedRange = range
  }

  func openManager() async throws {
    model.isManaging = true
    try await wait { name != nil && search?.isEnabled == false }
  }

  func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 100 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  private func field(showing text: String) -> NSTextField? {
    var views = [window.contentView].compactMap(\.self)
    while let view = views.popLast() {
      if let field = view as? NSTextField, field.stringValue == text {
        return field
      }
      views += view.subviews
    }
    return nil
  }
}

@MainActor
@Observable
private final class ShellModel {
  var isAsking = false
  var isInFront = true
  var isManaging = false
  var name = "Team"
  var search = "orders"
}

private struct ShellView: View {
  @Bindable var model: ShellModel
  let keys: SpaceManagerKeys
  let window: NSWindow
  let page: PageKeyboard = .init()

  var body: some View {
    TextField("Search", text: $model.search)
      .modifier(SpaceManagerPage(keys: keys))
      .lensAlert(isPresented: $model.isAsking) {
        AlertContent(
          title: "Recording in Progress",
          message: "",
          actions: [AlertAction(verbatimTitle: "OK", role: .primary)],
        )
      }
      .overlay(alignment: .bottom) {
        if model.isManaging {
          TextField("Name", text: $model.name)
        }
      }
      .modifier(
        SpaceManagerKeyboard(
          keys: keys,
          window: model.isManaging ? window : nil,
          page: page,
          isInFront: { model.isInFront },
          escapePressed: { model.isManaging = false },
        )
      )
      .frame(width: 300, height: 100)
  }
}

private final class PageWindow: NSWindow {
  let field: NSTextField = .init(string: "orders")

  init() {
    super.init(
      contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 100),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    isReleasedWhenClosed = false
    field.frame = NSRect(x: 20, y: 40, width: 200, height: 24)
    contentView?.addSubview(field)
  }

  func focusField(selecting range: NSRange) {
    makeFirstResponder(field)
    field.currentEditor()?.selectedRange = range
  }

  func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], characters: String = "") throws -> NSEvent {
    try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers,
      timestamp: 0,
      windowNumber: windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: false,
      keyCode: code,
    ))
  }
}
