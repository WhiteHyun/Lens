import AppKit
import CommandBarFeature
import ComposableArchitecture
import Dependencies
import LensDatabase
import LensPersistence
import SQLiteData
import Testing
@testable import Lens

@MainActor
struct CommandBarKeyboardTests {
  @Test
  func `a field has its caret back when the bar closes`() async throws {
    let (appState, window, field) = try makeWindow()
    defer { window.close() }
    window.makeFirstResponder(field)
    field.currentEditor()?.selectedRange = NSRange(location: 2, length: 3)

    #expect(appState.toggleCommandBar(from: window))
    #expect(appState.commandBarStore.isPresented)
    #expect(field.currentEditor() == nil)

    await appState.commandBarStore.send(.dismissed).finish()
    #expect(field.currentEditor()?.selectedRange == NSRange(location: 2, length: 3))
  }

  @Test
  func `the shortcut again gives the keyboard back too`() async throws {
    let (appState, window, field) = try makeWindow()
    defer { window.close() }
    window.makeFirstResponder(field)

    #expect(appState.toggleCommandBar(from: window))
    #expect(appState.toggleCommandBar(from: window))
    #expect(!appState.commandBarStore.isPresented)
    for _ in 0 ..< 50 where field.currentEditor() == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(field.currentEditor() != nil)
  }

  @Test
  func `a command runs once the page has the keyboard, and what it opens keeps it`() async throws {
    let (appState, window, field) = try makeWindow()
    defer { window.close() }
    let other = NSTextField(string: "New Request")
    other.frame = NSRect(x: 20, y: 10, width: 200, height: 24)
    window.contentView?.addSubview(other)
    window.makeFirstResponder(field)
    var holder: NSText?
    appState.commandRegistry.provide("test") {
      [AppCommand(command: Command(id: "test.open", verbatimTitle: "Open", kind: .action, symbol: "")) {
        holder = field.currentEditor()
        window.makeFirstResponder(other)
      }]
    }

    #expect(appState.toggleCommandBar(from: window))
    await appState.commandBarStore.send(.commandTapped("test.open")).finish()

    #expect(holder != nil)
    #expect(other.currentEditor() != nil)
  }

  @Test
  func `a bar asked for from another window puts that one in front again`() async throws {
    let (appState, window, field) = try makeWindow()
    let other = OtherWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
    other.isReleasedWhenClosed = false
    other.orderFrontRegardless()
    defer {
      window.close()
      other.close()
    }
    window.makeFirstResponder(field)
    appState.commandRegistry.provide("test") {
      [AppCommand(command: Command(id: "test.go", verbatimTitle: "Go", kind: .action, symbol: "")) {
      }]
    }

    #expect(appState.toggleCommandBar(from: other))
    await appState.commandBarStore.send(.dismissed).finish()
    #expect(other.timesInFront == 1)
    #expect(field.currentEditor() != nil)

    #expect(appState.toggleCommandBar(from: other))
    await appState.commandBarStore.send(.commandTapped("test.go")).finish()
    #expect(other.timesInFront == 1)
    #expect(field.currentEditor() != nil)
  }

  @Test
  func `a window hidden for onboarding shows no bar`() throws {
    let (appState, window, _) = try makeWindow()
    defer { window.close() }
    window.alphaValue = 0
    window.orderOut(nil)

    #expect(appState.toggleCommandBar(from: window))
    #expect(!appState.commandBarStore.isPresented)
  }

  @Test
  func `without a main window the bar waits open for the next one`() throws {
    let appState = try AppState(persistence: PersistenceManager(database: LensDatabase.makeTemporary()))

    #expect(!appState.toggleCommandBar())
    #expect(appState.commandBarStore.isPresented)
    #expect(!appState.toggleCommandBar())
    #expect(appState.commandBarStore.isPresented)
  }

  @Test
  func `a bar that waited for a window runs that window's commands`() async throws {
    let database = try LensDatabase.makeTemporary()
    let appState = AppState(persistence: PersistenceManager(database: database))
    var ran = [String]()
    let commands = { (window: String) in
      [AppCommand(command: Command(id: "space.new", verbatimTitle: "New Space…", kind: .action, symbol: "")) {
        ran.append(window)
      }]
    }
    await withDependencies {
      $0.defaultDatabase = database
    } operation: {
      appState.mainWindowOpened { commands("the closed one") }
      #expect(!appState.toggleCommandBar())

      appState.mainWindowOpened { commands("the new one") }
      #expect(appState.commandBarStore.isPresented)
      await appState.commandBarStore.send(.commandTapped("space.new")).finish()
    }
    #expect(ran == ["the new one"])
  }

  private func makeWindow() throws -> (AppState, NSWindow, NSTextField) {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let window = KeyWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 100),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let field = NSTextField(string: "hello world")
    field.frame = NSRect(x: 20, y: 40, width: 200, height: 24)
    window.contentView?.addSubview(field)
    window.orderFrontRegardless()
    appState.mainWindow = window
    return (appState, window, field)
  }
}

private final class KeyWindow: NSWindow {
  override var isKeyWindow: Bool {
    true
  }
}

private final class OtherWindow: NSWindow {
  private(set) var timesInFront = 0

  override func makeKeyAndOrderFront(_ sender: Any?) {
    timesInFront += 1
    super.makeKeyAndOrderFront(sender)
  }
}
