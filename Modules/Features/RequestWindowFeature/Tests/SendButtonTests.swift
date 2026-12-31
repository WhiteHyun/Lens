import AppKit
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import ProxyControlClient
import RequestSenderClient
import SpaceAccessClient
import SQLiteData
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SendButtonTests {
  @Test
  func `Cancel takes the place of Sending…, as wide as it, and stops the request`() async throws {
    let page = try Page()
    #expect(page.button?.label == "Start Proxy and Send")
    page.store.send(.editor(.sendButtonTapped))
    try await page.until("It says Sending…") { page.button?.label == "Sending…" }
    let width = try #require(page.button?.frame.width)
    page.press()
    #expect(page.isSending)

    await page.clock.advance(by: .milliseconds(500))
    try await page.until("It says Cancel") { page.button?.label == "Cancel" }
    #expect(page.button?.frame.width == width)

    page.press()
    #expect(!page.isSending)
    try await page.until("It can send again") { page.button?.label == "Start Proxy and Send" }
    try await page.until("The connection is let go") { page.server.stopped.value.count == 1 }
  }

  @Test
  func `⌘. stops the request from its first moment, and held down it goes no further`() async throws {
    let page = try Page()
    #expect(try !page.presses(.commandPeriod))

    page.store.send(.editor(.sendButtonTapped))
    try await page.until("It says Sending…") { page.button?.label == "Sending…" }
    #expect(try page.presses(.commandPeriod))
    #expect(!page.isSending)
    #expect(page.store.editor?.lastSend?.cancellation != nil)

    try await page.until("It can send again") { page.button?.label != "Sending…" }
    #expect(try page.presses(.commandPeriod, isRepeat: true))
    #expect(try !page.presses(.commandPeriod))
  }

  @Test
  func `⌘↩ sends and never cancels`() async throws {
    let page = try Page()
    #expect(try page.presses(.commandReturn))
    try await page.until("The first is on its way") { page.server.asked.value.count == 1 }
    await page.clock.advance(by: .milliseconds(500))
    try await page.until("It says Cancel") { page.button?.label == "Cancel" }

    _ = try page.presses(.commandReturn)
    try await page.settle()
    #expect(page.isSending)
    #expect(page.server.asked.value.count == 1)

    #expect(try page.presses(.commandPeriod))
    try await page.until("It can send again") { page.button?.label == "Start Proxy and Send" }
    #expect(try page.presses(.commandReturn))
    try await page.until("The second is on its way") { page.server.asked.value.count == 2 }
  }

  @Test
  func `⌘. closes a dialog over the request, and held down it goes no further`() async throws {
    let page = try Page()
    page.store.send(.editor(.binding(.set(\.isStartingProxy, true))))
    page.store.send(.editor(.proxyStartFinished(failure: "The port is in use.")))
    page.store.send(.editor(.sendButtonTapped))
    try await page.until("The dialog is up") { page.hasDialog }

    _ = try page.presses(.commandPeriod)
    #expect(page.isSending)

    try page.type(.commandPeriod)
    try await page.until("The dialog is gone") { !page.hasDialog }
    #expect(try page.presses(.commandPeriod, isRepeat: true))
    #expect(page.isSending)

    #expect(try page.presses(.commandPeriod))
    #expect(!page.isSending)
  }

  @Test
  func `⌘. belongs to the input method while it composes`() async throws {
    let page = try Page()
    page.store.send(.editor(.sendButtonTapped))
    try await page.until("It says Sending…") { page.button?.label == "Sending…" }
    let editor = try page.focusField()
    editor.setMarkedText(
      "ㅎ",
      selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0),
    )
    #expect(try !page.presses(.commandPeriod))
    #expect(page.isSending)

    editor.unmarkText()
    #expect(try page.presses(.commandPeriod))
    #expect(!page.isSending)
  }
}

@MainActor
private final class Page {
  enum Key {
    case commandPeriod
    case commandReturn
  }

  let store: StoreOf<RequestWindowFeature>
  let clock: TestClock<Duration>
  let server: SilentServer

  private let window: NSWindow

  init() throws {
    _ = NSApplication.shared
    let database = try DatabaseQueue()
    let clock = TestClock()
    let server = SilentServer()
    self.clock = clock
    self.server = server
    store = Store(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = DateGenerator { Date() }
      $0.defaultDatabase = database
      $0.proxyControl.start = { nil }
      $0.requestSender = server.client
      $0.spaceAccess = .personal
      $0.uuid = .incrementing
    }
    store.send(.open(RepeatableRequest(
      id: UUID(1),
      source: .new,
      name: "Orders",
      method: "GET",
      urlString: "https://example.com/orders",
    )))
    window = NSWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 480),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: RequestWindowView(
      store: store,
      place: .collections(openInNewWindow: {
      }),
    ) { _ in
      EmptyView()
    } saveLocation: {
      EmptyView()
    })
    window.orderFrontRegardless()
    window.contentView?.layoutSubtreeIfNeeded()
  }

  isolated deinit {
    window.orderOut(nil)
  }

  var isSending: Bool {
    store.editor?.isSending == true
  }

  var hasDialog: Bool {
    guard let content = window.contentView, let siblings = content.superview?.subviews else { return false }
    return siblings.contains { $0 !== content && $0.frame == content.frame }
  }

  var button: (label: String, frame: NSRect)? {
    guard let element = sendElement, let label = element.accessibilityLabel?() ?? nil else { return nil }
    return (label, element.accessibilityFrame?() ?? .zero)
  }

  func press() {
    _ = sendElement?.accessibilityPerformPress?()
  }

  private var sendElement: AnyObject? {
    guard let content = window.contentView else { return nil }
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    content.layoutSubtreeIfNeeded()
    func find(in element: AnyObject) -> AnyObject? {
      if element.accessibilityIdentifier?() == "editRepeatSend" {
        return element
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        if let found = find(in: child as AnyObject) {
          return found
        }
      }
      return nil
    }
    return find(in: content)
  }

  func presses(_ key: Key, isRepeat: Bool = false) throws -> Bool {
    try NSApp.postEvent(event(key, isRepeat: isRepeat), atStart: true)
    let event = try #require(NSApp.nextEvent(matching: .keyDown, until: .now + 1, inMode: .default, dequeue: true))
    return window.performKeyEquivalent(with: event)
  }

  func type(_ key: Key) throws {
    try NSApp.sendEvent(event(key))
  }

  private func event(_ key: Key, isRepeat: Bool = false) throws -> NSEvent {
    let characters = key == .commandPeriod ? "." : "\r"
    return try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: isRepeat,
      keyCode: key == .commandPeriod ? 47 : 36,
    ))
  }

  func focusField() throws -> NSTextView {
    var views = [window.contentView].compactMap(\.self)
    while let view = views.popLast() {
      if let field = view as? NSTextField, field.isEditable, window.makeFirstResponder(field) {
        return try #require(field.currentEditor() as? NSTextView)
      }
      views += view.subviews
    }
    throw NoField()
  }

  private struct NoField: Error {
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(200))
    window.contentView?.layoutSubtreeIfNeeded()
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
