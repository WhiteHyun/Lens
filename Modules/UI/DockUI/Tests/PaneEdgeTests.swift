import AppKit
import SwiftUI
import Testing
@testable import DockUI

@MainActor
struct PaneEdgeTests {
  @Test
  func `the edge stays under the pointer, and the pane rests where it is let go`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: 10)
    try await panes.wait { $0.length == 210 }
    panes.drag(by: 60)
    try await panes.wait { $0.length == 260 }
    #expect(panes.pane.endings.isEmpty)

    panes.release(at: 60)
    try await panes.wait { $0.endings == [.ended] }
    #expect(panes.pane.length == 260)

    try await panes.press()
    panes.drag(by: -20)
    try await panes.wait { $0.length == 240 }
    panes.release(at: -20)
    try await panes.wait { $0.endings == [.ended, .ended] }
  }

  @Test
  func `under half its minimum the pane goes away, and the same movement brings it back`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: -140)
    try await panes.wait { $0.length == 100 && !$0.isClosed }
    panes.drag(by: -160)
    try await panes.wait { $0.isClosed }
    #expect(panes.pane.length == 100)
    panes.drag(by: -190)
    panes.drag(by: -140)
    try await panes.wait { !$0.isClosed && $0.length == 100 }
    panes.drag(by: -30)
    try await panes.wait { $0.length == 170 }

    panes.drag(by: -170)
    try await panes.wait { $0.isClosed }
    panes.release(at: -170)
    try await panes.wait { $0.endings == [.ended] }
    #expect(panes.pane.isClosed)
  }

  @Test
  func `a pane that can't close stops at its minimum`() async throws {
    let panes = try await Panes(canClose: false)
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: -190)
    try await panes.wait { $0.length == 100 }
    panes.release(at: -190)
    try await panes.wait { $0.endings == [.ended] }
    #expect(!panes.pane.isClosed)
  }

  @Test
  func `a pane with only one length to have keeps the one that was chosen before`() async throws {
    let panes = try await Panes(minimum: 200, limit: 200)
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: 60)
    panes.release(at: 60)
    try await panes.wait { $0.endings == [.cancelled] }
    #expect(panes.pane.length == 200)

    try await panes.press()
    panes.flick(by: -120)
    try await panes.wait { $0.endings == [.cancelled, .ended] }
    #expect(panes.pane.isClosed)
  }

  @Test
  func `Esc takes the drag back, and the rest of the movement counts for nothing`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: 80)
    try await panes.wait { $0.length == 280 }
    panes.pressEscape()
    try await panes.wait { $0.endings == [.cancelled] }
    #expect(panes.pane.length == 200)

    panes.drag(by: 120)
    panes.release(at: 120)
    try await panes.press()
    panes.drag(by: 15)
    try await panes.wait { $0.length == 215 }
    panes.release(at: 15)
    try await panes.wait { $0.endings == [.cancelled, .ended] }
  }

  @Test
  func `Esc is the edge's from the first movement to the release, and nobody else's`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.press()
    #expect(!panes.takesEscape)
    panes.drag(by: 80)
    #expect(panes.takesEscape)
    panes.pressEscape()
    try await panes.wait { $0.endings == [.cancelled] }
    #expect(panes.takesEscape)
    panes.release(at: 80)
    #expect(!panes.takesEscape)
  }

  @Test
  func `Esc brings back a pane that the drag has closed`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: -170)
    try await panes.wait { $0.isClosed }
    panes.pressEscape()
    try await panes.wait { $0.endings == [.cancelled] }
    #expect(!panes.pane.isClosed)
    #expect(panes.pane.length == 200)
    panes.release(at: -170)
  }

  @Test
  func `a press that the system takes away leaves the pane where it is`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: 80)
    try await panes.wait { $0.length == 280 }
    panes.cancel(at: 80)
    try await panes.wait { $0.endings == [.ended] }
    #expect(panes.pane.length == 280)

    panes.pressEscape()
    panes.drag(by: 100)
    try await panes.settle()
    #expect(panes.pane.length == 280)
    #expect(panes.pane.endings == [.ended])
  }

  @Test
  func `the pane rests where it is once another window has the keyboard, and Esc is that window's`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: 80)
    try await panes.wait { $0.length == 280 }
    #expect(panes.takesEscape)
    panes.keyboardLeaves()
    try await panes.wait { $0.endings == [.ended] }
    #expect(!panes.takesEscape)

    panes.pressEscape()
    panes.drag(by: 100)
    try await panes.settle()
    #expect(panes.pane.length == 280)
    #expect(panes.pane.endings == [.ended])
  }

  @Test
  func `a drag whose release never came is over when the pointer moves without a button`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: 80)
    try await panes.wait { $0.length == 280 }
    panes.movePointer(to: 100)
    try await panes.wait { $0.endings == [.ended] }
    #expect(panes.pane.length == 280)
    #expect(!panes.takesEscape)
  }

  @Test
  func `a hand that slides along the edge moves nothing`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.press()
    panes.drag(by: 2, along: 60)
    panes.release(at: 2)
    try await panes.settle()
    #expect(panes.pane.length == 200)
    #expect(panes.pane.endings.isEmpty)
  }

  @Test
  func `a double-click goes to the standard length, also when it slips a little`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.click(count: 2)
    try await panes.wait { $0.endings == [.standard] }
    #expect(panes.pane.length == 150)

    try await panes.press()
    panes.drag(by: 50)
    try await panes.wait { $0.length == 200 }
    panes.release(at: 50)
    try await panes.wait { $0.endings.count == 2 }

    try await panes.click(count: 2, slip: 2)
    try await panes.wait { $0.endings == [.standard, .ended, .standard] }
    #expect(panes.pane.length == 150)
  }

  @Test
  func `four quick clicks are two double-clicks, and three are one`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    try await panes.click(count: 3)
    try await panes.wait { !$0.endings.isEmpty }
    try await panes.settle()
    #expect(panes.pane.endings == [.standard])

    try await panes.click(count: 4)
    try await panes.wait { $0.endings.count == 3 }
    #expect(panes.pane.endings == [.standard, .standard, .standard])
  }

  @Test
  func `the press that brings the window to the front drags as well`() async throws {
    let panes = try await Panes()
    defer { panes.close() }
    #expect(panes.takesActivatingPress())

    panes.pane.isClosed = true
    try await panes.settle()
    #expect(!panes.takesActivatingPress())
  }

  @Test
  func `a closed pane's edge hears no press`() async throws {
    let panes = try await Panes()
    defer { panes.close() }

    panes.pane.isClosed = true
    try await panes.settle()
    try await panes.press()
    panes.drag(by: 40)
    panes.release(at: 40)
    try await panes.settle()
    #expect(panes.pane.length == 200)
    #expect(panes.pane.endings.isEmpty)
  }
}

@MainActor
private final class Panes {
  @Observable
  final class Pane {
    var length: CGFloat = 200
    var isClosed = false
    var endings: [PaneEdge.Change] = []

    func changed(_ change: PaneEdge.Change) {
      switch change {
      case let .resized(length):
        isClosed = false
        self.length = length

      case .closed:
        isClosed = true

      case .cancelled, .ended, .standard:
        endings.append(change)
      }
    }
  }

  private static let size: CGSize = .init(width: 300, height: 400)
  private static let edgeHeight: CGFloat = 10

  let pane: Pane = .init()
  private let window: NSWindow
  private var pressed: CGPoint = .zero

  init(
    canClose: Bool = true,
    standard: CGFloat = 150,
    minimum: CGFloat = 100,
    limit: CGFloat = 320,
  ) async throws {
    let root = Content(
      pane: pane,
      range: PaneRange(minimum: minimum, limit: limit),
      standard: standard,
      canClose: canClose,
      edgeHeight: Self.edgeHeight,
    )
    window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: root.frame(width: Self.size.width, height: Self.size.height))
    window.orderFrontRegardless()
    try await settle()
  }

  func close() {
    window.close()
  }

  func settle() async throws {
    for _ in 0 ..< 3 {
      layOut()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  private func layOut() {
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func wait(until isTrue: (Pane) -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 250 {
      if isTrue(pane) {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record(
      "length \(pane.length), closed \(pane.isClosed), endings \(pane.endings)",
      sourceLocation: sourceLocation,
    )
  }

  func press() async throws {
    try await settle()
    pressed = CGPoint(x: Self.size.width / 2, y: pane.length + Self.edgeHeight / 2)
    send(.leftMouseDown, at: pressed)
  }

  var takesEscape: Bool {
    func grip(in view: NSView?) -> PointerGripView? {
      (view as? PointerGripView) ?? view?.subviews.lazy.compactMap(grip).first
    }
    return grip(in: window.contentView)?.takesEscape == true
  }

  func takesActivatingPress() -> Bool {
    let point = CGPoint(x: Self.size.width / 2, y: pane.length + Self.edgeHeight / 2)
    return (window.contentView?.hitTest(point) as? PointerGripView)?.acceptsFirstMouse(for: nil) == true
  }

  func drag(by distance: CGFloat, along: CGFloat = 0) {
    send(.leftMouseDragged, at: CGPoint(x: pressed.x + along, y: pressed.y + distance))
  }

  func movePointer(to distance: CGFloat) {
    send(.mouseMoved, at: CGPoint(x: pressed.x, y: pressed.y + distance))
  }

  func cancel(at distance: CGFloat) {
    send(.mouseCancelled, at: CGPoint(x: pressed.x, y: pressed.y + distance))
  }

  func release(at distance: CGFloat) {
    send(.leftMouseUp, at: CGPoint(x: pressed.x, y: pressed.y + distance))
  }

  func flick(by distance: CGFloat) {
    let end = CGPoint(x: pressed.x, y: pressed.y + distance)
    for event in [mouse(.leftMouseDragged, at: end), mouse(.leftMouseUp, at: end)].compactMap(\.self) {
      NSApp.sendEvent(event)
    }
    layOut()
  }

  func click(count: Int, slip: CGFloat = 0) async throws {
    try await settle()
    let point = CGPoint(x: Self.size.width / 2, y: pane.length + Self.edgeHeight / 2)
    for click in 1 ... count {
      send(.leftMouseDown, at: point, clicks: click)
      let end = CGPoint(x: point.x, y: point.y - slip)
      if slip != 0 {
        send(.leftMouseDragged, at: end, clicks: click)
      }
      send(.leftMouseUp, at: end, clicks: click)
    }
  }

  func keyboardLeaves() {
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    layOut()
  }

  func pressEscape() {
    let event = NSEvent.keyEvent(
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
    )
    deliver(event)
  }

  private func send(_ type: NSEvent.EventType, at point: CGPoint, clicks: Int = 1) {
    deliver(mouse(type, at: point, clicks: clicks))
  }

  private func mouse(_ type: NSEvent.EventType, at point: CGPoint, clicks: Int = 1) -> NSEvent? {
    NSEvent.mouseEvent(
      with: type,
      location: point,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: clicks,
      pressure: 1,
    )
  }

  private func deliver(_ event: NSEvent?) {
    guard let event else { return }
    NSApp.postEvent(event, atStart: false)
    while let next = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
      NSApp.sendEvent(next)
    }
    layOut()
  }

  private struct Content: View {
    let pane: Pane
    let range: PaneRange
    let standard: CGFloat
    let canClose: Bool
    let edgeHeight: CGFloat

    var body: some View {
      VStack(spacing: 0) {
        Color.clear
        PaneEdge(
          .top,
          mark: .grabber,
          length: pane.length,
          range: range,
          standard: standard,
          canClose: canClose,
          isClosed: pane.isClosed,
          label: "Resize detail dock",
          identifier: "edge",
          changed: pane.changed,
        )
        .frame(height: edgeHeight)
        Color.clear
          .frame(height: pane.length)
      }
    }
  }
}
