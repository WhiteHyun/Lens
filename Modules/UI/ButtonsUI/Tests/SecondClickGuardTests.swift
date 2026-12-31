import AppKit
import Testing
@testable import ButtonsUI

@MainActor
struct SecondClickGuardTests {
  private let button: CGPoint = .init(x: 100, y: 100)

  @Test
  func `the second click of a double-click goes nowhere, and one elsewhere goes through`() throws {
    let page = Page(corner: CGPoint(x: -20000, y: -20000))
    try page.clickButton(at: button)

    try page.click(at: button, time: 0.2)
    try page.click(at: CGPoint(x: 103, y: 98), time: 0.4)
    #expect(page.releases == [button])

    try page.click(at: CGPoint(x: 160, y: 100), time: 0.6)
    #expect(page.releases == [button, CGPoint(x: 160, y: 100)])

    try page.click(at: button, time: 1.1)
    #expect(page.releases == [button, CGPoint(x: 160, y: 100), button])
  }

  @Test
  func `a panel that closes when clicked keeps the second click off the page under it`() throws {
    let page = Page(corner: CGPoint(x: -19000, y: -20000))
    let panel = Page(corner: CGPoint(x: -19000, y: -20000))
    try panel.clickButton(at: button)
    panel.window.orderOut(nil)

    try page.click(at: button, time: 0.2)
    #expect(page.releases.isEmpty)

    try page.click(at: CGPoint(x: 40, y: 40), time: 0.4)
    #expect(page.releases == [CGPoint(x: 40, y: 40)])
  }

  @Test
  func `the second click goes nowhere though the page took longer to come in than a double-click takes`() async throws {
    let page = Page(corner: CGPoint(x: -18000, y: -20000))
    try page.clickButton(at: button)

    try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval * 1.2))
    try page.click(at: button, time: 0.3)
    #expect(page.releases == [button])
  }

  @Test
  func `a press and its release go the same way, wherever the pointer is by then`() throws {
    let page = Page(corner: CGPoint(x: -17000, y: -20000))
    let beside = CGPoint(x: 108, y: 100)
    try page.clickButton(at: button)

    try page.send(.leftMouseDown, at: beside, time: 0.2)
    try page.send(.leftMouseUp, at: button, time: 0.3)
    #expect(page.presses == [button, beside])
    #expect(page.releases == [button, button])

    try page.send(.leftMouseDown, at: button, time: 0.4)
    try page.send(.leftMouseUp, at: beside, time: 0.5)
    #expect(page.presses == [button, beside])
    #expect(page.releases == [button, button])
  }

  @Test
  func `opened with a key or by VoiceOver, the page takes the next click`() throws {
    let page = Page(corner: CGPoint(x: -16000, y: -20000))
    try page.click(at: button, time: 0)

    page.secondClicks.start()
    try page.click(at: button, time: 1.1)
    #expect(page.releases == [button, button])

    try page.pressReturn()
    page.secondClicks.start()
    try page.click(at: button, time: 1.2)
    #expect(page.releases == [button, button, button])
  }
}

@MainActor
private final class Page {
  private final class Surface: NSView {
    var presses: [CGPoint] = []
    var releases: [CGPoint] = []

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
      true
    }

    override func mouseDown(with event: NSEvent) {
      presses.append(event.locationInWindow)
    }

    override func mouseUp(with event: NSEvent) {
      releases.append(event.locationInWindow)
    }
  }

  let window: NSWindow
  let secondClicks: SecondClickGuard = .init()
  private let surface: Surface = .init()
  private let start: TimeInterval = ProcessInfo.processInfo.systemUptime

  var presses: [CGPoint] {
    surface.presses
  }

  var releases: [CGPoint] {
    surface.releases
  }

  init(corner: CGPoint) {
    _ = NSApplication.shared
    window = NSWindow(
      contentRect: NSRect(origin: corner, size: CGSize(width: 300, height: 200)),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = surface
    window.orderFrontRegardless()
  }

  isolated deinit {
    window.close()
  }

  func clickButton(at place: CGPoint) throws {
    try click(at: place, time: 0)
    secondClicks.start()
  }

  func click(at place: CGPoint, time: Double) throws {
    try send(.leftMouseDown, at: place, time: time)
    try send(.leftMouseUp, at: place, time: time)
  }

  func send(_ type: NSEvent.EventType, at place: CGPoint, time: Double) throws {
    try send(#require(NSEvent.mouseEvent(
      with: type,
      location: place,
      modifierFlags: [],
      timestamp: start + time * NSEvent.doubleClickInterval,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: type == .leftMouseDown ? 1 : 0,
    )))
  }

  func pressReturn() throws {
    try send(#require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "\r",
      charactersIgnoringModifiers: "\r",
      isARepeat: false,
      keyCode: 36,
    )))
  }

  private func send(_ event: NSEvent) throws {
    NSApp.postEvent(event, atStart: true)
    try NSApp.sendEvent(#require(NSApp.nextEvent(matching: .any, until: .now + 1, inMode: .default, dequeue: true)))
  }
}
