import AppKit
import ComposableArchitecture
import Foundation
import LensFoundation
import SpaceAccessClient
import SQLiteData
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct CloseShortcutTests {
  @Test
  func `⌘W stays with the request while it is being saved, and closes one that is being sent`() async throws {
    let page = try Page()
    page.store.send(.editor(.binding(.set(\.isSaving, true))))
    try await page.settle()
    #expect(try await page.takesCommandW())
    #expect(page.store.tabs.count == 1)
    #expect(page.store.pendingChange == nil)

    page.store.send(.editor(.binding(.set(\.isSaving, false))))
    page.store.send(.editor(.binding(.set(\.isSending, true))))
    try await page.settle()
    #expect(try await page.takesCommandW())
    try await page.wait { page.store.pendingChange != nil }
    #expect(page.store.pendingChange == .close)

    page.store.send(.unsavedChoiceMade(.discard))
    var isTaken = true
    for _ in 0 ..< 10 where isTaken {
      isTaken = try await page.takesCommandW()
    }
    #expect(!isTaken)
  }

  @Test
  func `⌘W closes nothing behind a dialog, neither the request nor the window`() async throws {
    let page = try Page()
    page.store.send(.editor(.binding(.set(\.isStartingProxy, true))))
    page.store.send(.editor(.proxyStartFinished(failure: "The port is in use.")))
    try await page.wait { page.hasDialog }
    #expect(page.hasDialog)
    #expect(try await page.takesCommandW())
    #expect(page.store.editor?.alert != nil)
    #expect(page.store.pendingChange == nil)

    page.store.send(.editor(.alert(.dismiss)))
    try await page.wait { !page.hasDialog }
    #expect(try await page.takesCommandW())
    try await page.wait { page.store.pendingChange != nil }
    #expect(page.store.pendingChange == .close)
  }
}

@MainActor
private final class Page {
  let store: StoreOf<RequestWindowFeature>

  private let window: NSWindow

  init() throws {
    _ = NSApplication.shared
    let database = try DatabaseQueue()
    store = Store(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.defaultDatabase = database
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
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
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

  var hasDialog: Bool {
    guard let content = window.contentView, let siblings = content.superview?.subviews else { return false }
    return siblings.contains { $0 !== content && $0.frame == content.frame }
  }

  func takesCommandW() async throws -> Bool {
    let press = try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: 0,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "w",
      charactersIgnoringModifiers: "w",
      isARepeat: false,
      keyCode: 13,
    ))
    NSApp.postEvent(press, atStart: true)
    let event = try #require(NSApp.nextEvent(matching: .keyDown, until: .now + 1, inMode: .default, dequeue: true))
    let isTaken = window.performKeyEquivalent(with: event)
    try await settle()
    return isTaken
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(300))
  }

  func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 150 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
    }
  }
}
