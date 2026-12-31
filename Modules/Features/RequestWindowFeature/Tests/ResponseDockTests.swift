import AppKit
import DockUI
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
@Suite(.serialized)
struct ResponseDockTests {
  @Test
  func `the dock rests where it is let go, and its share is kept then`() async throws {
    let editor = try await Editor()
    defer { editor.close() }
    #expect(editor.dockHeight == 250)

    try await editor.press()
    editor.drag(by: 60)
    #expect(editor.dockHeight == 310)
    #expect(editor.model.fraction == 0.5)
    editor.drag(by: 300)
    #expect(editor.dockHeight == 360)
    editor.drag(by: 100)
    editor.release(at: 100)
    try await editor.wait { editor.model.fraction == 0.7 }
    #expect(editor.dockHeight == 350)
  }

  @Test
  func `dragged small it closes, and the same movement brings it back`() async throws {
    let editor = try await Editor()
    defer { editor.close() }

    try await editor.press()
    editor.drag(by: -175)
    #expect(!editor.model.isOpen)
    editor.drag(by: -100)
    #expect(editor.model.isOpen)
    #expect(editor.dockHeight == 160)
    editor.drag(by: 20)
    editor.release(at: 20)
    try await editor.wait { editor.model.fraction == 0.54 }
    #expect(editor.model.isOpen)
  }

  @Test
  func `let go closed, it opens again as high as it was before`() async throws {
    let editor = try await Editor()
    defer { editor.close() }

    try await editor.press()
    editor.drag(by: -50)
    editor.drag(by: -240)
    editor.release(at: -240)
    try await editor.wait { !editor.model.isOpen }
    #expect(editor.model.fraction == 0.5)

    editor.model.isOpen = true
    try await editor.wait { editor.dockHeight == 250 }
  }

  @Test
  func `a double-click goes to its half, and from there to the height for reading`() async throws {
    let editor = try await Editor(fraction: 0.6)
    defer { editor.close() }

    try await editor.doubleClick()
    try await editor.wait { editor.model.fraction == 0.5 }
    #expect(editor.dockHeight == 250)

    try await editor.doubleClick()
    try await editor.wait { editor.model.fraction == Double(DockGeometry.expandFraction) }
    #expect(abs(editor.dockHeight - 350) < 0.5)
  }

  @Test
  func `a response that turns out to be a failure's line takes the edge away`() async throws {
    let editor = try await Editor()
    defer { editor.close() }

    try await editor.press()
    editor.drag(by: 60)
    editor.model.hugsContent = true
    try await editor.wait { editor.dockHeight < 100 }
    editor.drag(by: 80)
    editor.release(at: 80)

    editor.model.hugsContent = false
    try await editor.wait { editor.dockHeight == 250 }
    #expect(editor.model.fraction == 0.5)
  }
}

@MainActor
private final class Editor {
  @Observable
  final class Model {
    var isOpen = true
    var hugsContent = false
    var fraction: Double
    @ObservationIgnored var requestHeight: CGFloat = 0

    init(fraction: Double) {
      self.fraction = fraction
    }
  }

  private static let size: CGSize = .init(width: 480, height: 500)

  let model: Model
  private let window: NSWindow
  private var pressed: CGFloat = 0

  init(fraction: Double = 0.5) async throws {
    model = Model(fraction: fraction)
    window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Content(model: model, height: Self.size.height)
      .frame(width: Self.size.width, height: Self.size.height))
    window.orderFrontRegardless()
    try await wait { self.dockHeight > 0 }
  }

  func close() {
    window.close()
  }

  var dockHeight: CGFloat {
    layOut()
    return Self.size.height - model.requestHeight
  }

  private func layOut() {
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func wait(until isTrue: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 250 {
      layOut()
      if isTrue() {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record(
      "dock \(dockHeight), open \(model.isOpen), share \(model.fraction)",
      sourceLocation: sourceLocation,
    )
  }

  private func settle() async throws {
    for _ in 0 ..< 3 {
      layOut()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func press() async throws {
    try await settle()
    pressed = dockHeight - 5
    send(.leftMouseDown, at: pressed)
  }

  func drag(by distance: CGFloat) {
    send(.leftMouseDragged, at: pressed + distance)
  }

  func release(at distance: CGFloat) {
    send(.leftMouseUp, at: pressed + distance)
  }

  func doubleClick() async throws {
    try await settle()
    let middle = dockHeight - 5
    for click in 1 ... 2 {
      send(.leftMouseDown, at: middle, clicks: click)
      send(.leftMouseUp, at: middle, clicks: click)
    }
  }

  private func send(_ type: NSEvent.EventType, at height: CGFloat, clicks: Int = 1) {
    let event = NSEvent.mouseEvent(
      with: type,
      location: CGPoint(x: Self.size.width / 2, y: height),
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: clicks,
      pressure: 1,
    )
    event.map(window.sendEvent)
    layOut()
  }

  private struct Content: View {
    @Bindable var model: Model
    let height: CGFloat

    var body: some View {
      VStack(spacing: 0) {
        Color.clear
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.requestHeight = $0 }
        Text(verbatim: "200")
          .frame(maxWidth: .infinity, maxHeight: model.hugsContent ? nil : .infinity)
          .modifier(ResponseDock(
            isDocked: true,
            isOpen: model.isOpen,
            hugsContent: model.hugsContent,
            availableHeight: height,
            fraction: $model.fraction,
            close: { model.isOpen = false },
            reopen: { model.isOpen = true },
          ))
      }
      .environment(\._accessibilityReduceMotion, true)
    }
  }
}
