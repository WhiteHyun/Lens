import AppKit
import Foundation
import ProxyEngine
import SwiftUI
import Testing
@testable import TrafficFeature

@MainActor
@Suite(.serialized)
struct PeekEdgeTests {
  @Test
  func `the line between the halves drags in Peek too, and its share is every row's`() async throws {
    let card = try await Card()
    defer { card.close() }

    try await card.press()
    card.drag(by: 60)
    card.release(at: 60)
    let share = try #require(card.keptShare)
    #expect(abs(share - (Card.half + 60) / (Card.half * 2)) < 0.001)
    #expect(!card.peek.closing)
  }

  @Test
  func `escape takes the drag back and leaves Peek open`() async throws {
    let card = try await Card()
    defer { card.close() }

    try await card.press()
    card.drag(by: 60)
    card.pressEscape()
    #expect(!card.peek.closing)
    card.release(at: 60)
    #expect(card.keptShare == nil)

    card.pressEscape()
    #expect(card.peek.closing || card.peek.item == nil)
  }
}

@MainActor
private final class Card {
  private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool {
      true
    }

    override var canBecomeKey: Bool {
      true
    }
  }

  private static let size: CGSize = .init(width: 1000, height: 600)
  static let half: CGFloat = 399.5

  let peek: TrafficPeek = .init()
  private let window: NSWindow
  private let host: NSView
  private let suite: String = "PeekEdgeTests.\(UUID())"
  private let defaults: UserDefaults

  init() async throws {
    defaults = try #require(UserDefaults(suiteName: suite))
    peek.present(
      HttpTransaction(
        sequenceNumber: 1,
        method: "GET",
        url: URL(string: "https://example.com/orders")!,
        host: "example.com",
        requestHeaders: [("Accept", "application/json")],
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
      ),
      at: nil,
    )
    let item = try #require(peek.item)
    host = NSHostingView(
      rootView: TrafficPeekOverlay(peek: peek, item: item)
        .environment(TrafficStore())
        .environment(BreakpointEngine())
        .defaultAppStorage(defaults)
        .environment(\._accessibilityReduceMotion, true)
        .frame(width: Self.size.width, height: Self.size.height)
    )
    window = KeyWindow(
      contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
  }

  func close() {
    window.close()
    defaults.removePersistentDomain(forName: suite)
  }

  var keptShare: Double? {
    defaults.object(forKey: "detailRequestShare") as? Double
  }

  func press(sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 250 {
      host.layoutSubtreeIfNeeded()
      if let view = host.hitTest(place(at: 0)), String(describing: type(of: view)).contains("Grip") {
        send(.leftMouseDown, at: 0)
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("no line under the pointer", sourceLocation: sourceLocation)
  }

  func drag(by distance: CGFloat) {
    send(.leftMouseDragged, at: distance)
  }

  func release(at distance: CGFloat) {
    send(.leftMouseUp, at: distance)
  }

  func pressEscape() {
    deliver(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "\u{1b}",
      charactersIgnoringModifiers: "\u{1b}",
      isARepeat: false,
      keyCode: 53,
    ))
  }

  private func place(at distance: CGFloat) -> CGPoint {
    CGPoint(x: Self.size.width / 2 + distance, y: Self.size.height / 2)
  }

  private func send(_ type: NSEvent.EventType, at distance: CGFloat) {
    deliver(NSEvent.mouseEvent(
      with: type,
      location: place(at: distance),
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
  }

  private func deliver(_ event: NSEvent?) {
    guard let event else { return }
    NSApp.postEvent(event, atStart: false)
    while let next = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
      NSApp.sendEvent(next)
    }
    host.layoutSubtreeIfNeeded()
  }
}
