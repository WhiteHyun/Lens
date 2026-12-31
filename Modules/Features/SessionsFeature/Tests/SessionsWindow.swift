import AppKit
import AppShellClient
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import SwiftUI
import Testing
import WorkspaceChromeUI
@testable import SessionsFeature

@MainActor
final class SessionsWindow {
  let opened: LockIsolated<[UUID]> = .init([])
  let store: StoreOf<SessionsFeature>
  let keyboard: PageKeyboard = .init(page: .sessions)
  private let window: NSWindow
  private let scroll: NSScrollView

  private static let gap: CGFloat = 2
  private static let bottom: CGFloat = 12

  init(_ runs: [CaptureRunSummary], access: SpaceAccess = .personal, selected: UUID? = nil) async throws {
    var state = SessionsFeature.State()
    state.selectedRunID = selected
    state.library = SessionsRequest.Value(runs: runs)
    state.spaces = [Space.defaultID: SessionSpace(name: "Default", access: access)]
    let database = try LensDatabase.makeTemporary()
    store = Store(initialState: state) {
      SessionsFeature()
    } withDependencies: { [opened] in
      $0.defaultDatabase = database
      $0.appShell.openSession = { run in opened.withValue { $0.append(run.id) } }
      $0.appShell.sessionDeleted = { _ in }
    }
    window = FrontWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 500),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: SessionsView(store: store).environment(keyboard))
    keyboard.window = window
    window.orderFrontRegardless()
    var scroll: NSScrollView?
    try await Self.wait { [window] in
      scroll = window.contentView.flatMap(Self.scrollView)
      return (scroll?.documentView?.frame.height ?? 0) > SessionsListMetrics.rowHeight
    }
    self.scroll = try #require(scroll)
  }

  func close() {
    window.close()
  }

  var isAtTop: Bool {
    scroll.contentView.bounds.minY <= 1
  }

  var isAtBottom: Bool {
    scroll.contentView.bounds.maxY >= (scroll.documentView?.frame.height ?? 0) - Self.bottom - 1
  }

  static func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 100 where !isDone() {
      try await Task.sleep(for: .milliseconds(30))
    }
  }

  func click(row: Int, onName: Bool = false) throws {
    for event in try click(row: row, count: 1, above: onName ? 9 : 0) {
      window.sendEvent(event)
    }
  }

  func doubleClick(row: Int) async throws {
    for count in 1 ... 2 {
      for event in try click(row: row, count: count) {
        NSApp.postEvent(event, atStart: true)
        try NSApp.sendEvent(#require(NSApp.nextEvent(matching: .any, until: .now + 1, inMode: .default, dequeue: true)))
      }
      try await Task.sleep(for: .milliseconds(30))
    }
  }

  private func click(row: Int, count: Int, above middle: CGFloat = 0) throws -> [NSEvent] {
    let content = try #require(scroll.documentView?.frame.height)
    let rows = CGFloat(store.state.visibleRuns.count)
    let step = SessionsListMetrics.rowHeight + Self.gap
    let fromBottom = Self.bottom + (rows - 1 - CGFloat(row)) * step + SessionsListMetrics.rowHeight / 2 + middle
    let place = content - fromBottom - scroll.contentView.bounds.minY
    let point = NSPoint(x: 100, y: scroll.convert(scroll.bounds, to: nil).maxY - place)
    return try [NSEvent.EventType.leftMouseDown, .leftMouseUp].map { type in
      try #require(NSEvent.mouseEvent(
        with: type,
        location: point,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: count,
        pressure: type == .leftMouseDown ? 1 : 0,
      ))
    }
  }

  func press(_ key: Key, modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
    let event = NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers.union(key.flags),
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: key.characters,
      charactersIgnoringModifiers: key.characters,
      isARepeat: isRepeat,
      keyCode: key.code,
    )
    event.map(window.sendEvent)
  }

  func enterList() async throws {
    let before = window.firstResponder
    keyboard.giveToList()
    try await Self.wait { [window] in window.firstResponder !== before && window.firstResponder !== window }
  }

  struct Key {
    let characters: String
    let code: UInt16

    static let returnKey: Key = .init(characters: "\r", code: 36)
    static let enter: Key = .init(characters: "\u{3}", code: 76)
    static let up: Key = .init(characters: "\u{F700}", code: 126)
    static let down: Key = .init(characters: "\u{F701}", code: 125)
    static let home: Key = .init(characters: "\u{F729}", code: 115)
    static let end: Key = .init(characters: "\u{F72B}", code: 119)
    static let pageUp: Key = .init(characters: "\u{F72C}", code: 116)
    static let pageDown: Key = .init(characters: "\u{F72D}", code: 121)
    static let delete: Key = .init(characters: "\u{7F}", code: 51)
    static let forwardDelete: Key = .init(characters: "\u{F728}", code: 117)

    var flags: NSEvent.ModifierFlags {
      code == Self.forwardDelete.code ? .function : []
    }
  }

  private static func scrollView(in view: NSView) -> NSScrollView? {
    view as? NSScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
  }
}

extension SessionsWindow {
  static func run(_ number: Int, savedAgo minutes: Double?) -> CaptureRunSummary {
    let calendar = Calendar.current
    let day = calendar.startOfDay(for: Date(timeIntervalSinceNow: -7 * 86400))
    let noon = calendar.date(byAdding: .hour, value: 12, to: day) ?? day
    return CaptureRunSummary(record: CaptureRunRecord(
      id: UUID(number),
      name: "Session \(number)",
      startedAt: noon.addingTimeInterval(-7200),
      completedAt: minutes.map { noon.addingTimeInterval(-$0 * 60) },
    ))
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
