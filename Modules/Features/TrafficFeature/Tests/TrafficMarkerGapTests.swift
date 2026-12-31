import AppKit
import ProxyEngine
import SwiftUI
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficMarkerGapTests {
  @Test
  func `a gap offers a marker to the pointer, but not to one that drags something across it`() async throws {
    let gap = try Gap()
    defer { gap.close() }
    #expect(!gap.showsAnything)

    gap.isButtonDown = true
    gap.arrive()
    try await gap.settle()
    #expect(!gap.showsAnything)

    gap.leave()
    gap.isButtonDown = false
    gap.arrive()
    try await gap.wait { gap.showsAnything }
  }

  @Test
  func `a gap offers nothing to a pointer that only passes, and takes the offer back as it leaves`() async throws {
    let gap = try Gap()
    defer { gap.close() }
    let arrival = ContinuousClock.now
    gap.arrive()
    try await gap.settle()
    let isShown = gap.showsAnything
    if arrival.duration(to: .now) < .milliseconds(400) {
      #expect(!isShown)
    }
    gap.leave()
    try await Task.sleep(for: .milliseconds(600))
    #expect(!gap.showsAnything)

    gap.arrive()
    try await gap.wait { gap.showsAnything }
    gap.leave()
    try await gap.settle()
    #expect(!gap.showsAnything)
  }

  @Test
  func `a gap offers nothing while a button that went down on it is held`() async throws {
    let gap = try Gap()
    defer { gap.close() }
    gap.arrive()
    gap.isButtonDown = true
    try await Task.sleep(for: .milliseconds(600))
    #expect(!gap.showsAnything)

    gap.isButtonDown = false
    try await gap.wait { gap.showsAnything }
  }

  @Test
  func `a gap offers nothing while a click on it can still become a double-click`() async throws {
    let gap = try Gap()
    defer { gap.close() }
    gap.arrive()
    try await Task.sleep(for: .milliseconds(300))
    gap.placement.rowPressed()
    let press = ContinuousClock.now
    try await Task.sleep(for: .milliseconds(200))
    let isShown = gap.showsAnything
    if press.duration(to: .now) < .seconds(NSEvent.doubleClickInterval) {
      #expect(!isShown)
    }
    try await gap.wait { gap.showsAnything }
  }
}

@MainActor
private final class Gap {
  private static let size: CGSize = .init(width: 300, height: 24)

  var isButtonDown = false
  let placement: TrafficListPlacement = .init()
  private let window: NSWindow
  private let host: NSView

  init() throws {
    let row = HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: URL(string: "https://example.com/1")!,
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    host = NSHostingView(
      rootView: TrafficMarkerGap(tools: TrafficTools(), row: row, ascending: false)
        .environment(placement)
        .frame(width: Self.size.width, height: Self.size.height)
    )
    window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    placement.isButtonDown = { [weak self] in self?.isButtonDown == true }
    host.layoutSubtreeIfNeeded()
  }

  func close() {
    window.close()
  }

  var showsAnything: Bool {
    host.layoutSubtreeIfNeeded()
    guard let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
    host.cacheDisplay(in: host.bounds, to: picture)
    for y in 0 ..< picture.pixelsHigh {
      for x in 0 ..< picture.pixelsWide where (picture.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
        return true
      }
    }
    return false
  }

  func settle() async throws {
    for _ in 0 ..< 5 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func wait(until isTrue: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 250 {
      if isTrue() {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("nothing is drawn", sourceLocation: sourceLocation)
  }

  func arrive() {
    tell(.mouseEntered)
  }

  func leave() {
    tell(.mouseExited)
  }

  private func tell(_ type: NSEvent.EventType) {
    let point = NSPoint(x: Self.size.width / 2, y: Self.size.height / 2)
    for area in host.trackingAreas where area.options.contains(.mouseEnteredAndExited) {
      guard let owner = area.owner as? NSResponder else { continue }
      let crossing = NSEvent.enterExitEvent(
        with: type,
        location: point,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()),
        userData: nil,
      )
      guard let crossing else { continue }
      if type == .mouseEntered {
        owner.mouseEntered(with: crossing)
        moved(to: point).map(owner.mouseMoved)
      } else {
        owner.mouseExited(with: crossing)
      }
    }
  }

  private func moved(to point: NSPoint) -> NSEvent? {
    NSEvent.mouseEvent(
      with: .mouseMoved,
      location: point,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 0,
      pressure: 0,
    )
  }
}
