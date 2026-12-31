import AppKit
import SwiftUI
import Testing
@testable import ButtonsUI

@MainActor
struct HoverHighlightTests {
  @Test
  func `a button that goes off under the pointer loses the wash`() async throws {
    let model = Model()
    let page = try await HoverPage(Clear(model: model))
    let atRest = try page.picture()

    page.pointerArrives()
    try await page.settle()
    #expect(try page.picture() != atRest)

    model.isEmpty = true
    try await page.settle()
    #expect(try page.picture() == atRest)

    model.isEmpty = false
    try await page.settle()
    #expect(try page.picture() != atRest)
  }
}

private struct Clear: View {
  let model: Model

  var body: some View {
    Button {
    } label: {
      Color.clear
        .contentShape(.rect)
        .hoverHighlight()
    }
    .buttonStyle(.plain)
    .disabled(model.isEmpty)
  }
}

@MainActor
@Observable
private final class Model {
  var isEmpty = false
}

@MainActor
private final class HoverPage {
  private let window: NSWindow
  private let host: NSView

  init(_ view: some View) async throws {
    host = NSHostingView(rootView: view.frame(width: 60, height: 40))
    window = NSWindow(
      contentRect: NSRect(x: -20000, y: -32000, width: 60, height: 40),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    try await settle()
  }

  isolated deinit {
    window.close()
  }

  func settle() async throws {
    for _ in 0 ..< 20 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func picture() throws -> Data {
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    return try #require(bitmap.tiffRepresentation)
  }

  func pointerArrives(over view: NSView? = nil) {
    let view = view ?? host
    for area in view.trackingAreas where area.options.contains(.mouseEnteredAndExited) {
      let entered = NSEvent.enterExitEvent(
        with: .mouseEntered,
        location: NSPoint(x: 30, y: 20),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()),
        userData: nil,
      )
      if let entered, let owner = area.owner as? NSResponder {
        owner.mouseEntered(with: entered)
      }
    }
    for subview in view.subviews {
      pointerArrives(over: subview)
    }
  }
}
