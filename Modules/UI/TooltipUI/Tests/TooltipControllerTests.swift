import AppKit
import Testing
@testable import TooltipUI

@MainActor
struct TooltipControllerTests {
  @Test
  func `a press before the tooltip shows keeps it from showing`() async throws {
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 100, height: 100),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.orderFrontRegardless()
    defer { window.close() }
    let anchor = TooltipAnchor()
    anchor.view = window.contentView
    let controller = TooltipController()

    controller.pointerEntered(anchor, content: TooltipContent(text: "Swap panes"))
    let press = try #require(NSEvent.mouseEvent(
      with: .leftMouseDown,
      location: CGPoint(x: 50, y: 50),
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
    NSApp.postEvent(press, atStart: false)
    let next = try #require(NSApp.nextEvent(
      matching: .leftMouseDown,
      until: Date(timeIntervalSinceNow: 1),
      inMode: .default,
      dequeue: true,
    ))
    NSApp.sendEvent(next)
    try await Task.sleep(for: .seconds(TooltipTiming().restDelay + 0.2))
    #expect(!controller.isShown)
    controller.pointerExited(anchor)
  }
}
