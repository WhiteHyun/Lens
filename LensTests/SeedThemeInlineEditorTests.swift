import AppKit
import SwiftUI
import Testing
@testable import Lens

@MainActor
struct SeedThemeInlineEditorTests {
  @Test(arguments: [1, OnboardingThemeStep.editorScale])
  func `the inline editor takes clicks where its controls are drawn`(scale: CGFloat) async throws {
    let mounted = try await Self.mount(
      SeedThemeInlineEditor(state: Self.state(), isDark: false, scale: scale)
    )
    defer { mounted.window.orderOut(nil) }

    let size = SeedThemeEditorHostView.panelSize(scale: scale)
    #expect(abs(mounted.host.frame.width - size.width) < 0.5)
    #expect(abs(mounted.host.frame.height - size.height) < 0.5)
    #expect(try Self.checkedSurfaces(in: mounted, scale: scale) > 0)
  }

  @Test
  func `a pad drag previews each move and commits the release point as one undo step`() async throws {
    let state = Self.state()
    let original = state.snapshot
    var preview = original
    state.bind(to: "drag", snapshot: original) { _, snapshot in preview = snapshot }
    let mounted = try await Self.mount(SeedThemeInlineEditor(state: state, isDark: false, scale: 1))
    defer { mounted.window.orderOut(nil) }
    let pad = try #require(Self.pointerSurfaces(in: mounted.host).first { $0.bounds.width == 340 })

    func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(
        with: type,
        location: pad.convert(point, to: nil),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: mounted.window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1,
      ))
    }

    try pad.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 170, y: 170)))
    for x in 180 ... 299 {
      let previous = preview
      try pad.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: x, y: 150)))
      #expect(preview != previous)
      #expect(preview == state.snapshot)
    }
    let lastMove = preview
    try pad.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 300, y: 160)))
    let released = preview
    #expect(released != lastMove)
    #expect(released == state.snapshot)
    #expect(!state.isGestureActive)
    state.undo()
    #expect(preview == original)
    state.redo()
    #expect(preview == released)
  }

  @Test(arguments: [0.94, 0.7])
  func `an ancestor's scale is cancelled around the editor`(ticketScale: CGFloat) async throws {
    let scale = OnboardingThemeStep.editorScale * ticketScale
    let mounted = try await Self.mount(
      SeedThemeInlineEditor(state: Self.state(), isDark: false, scale: scale)
        .scaleEffect(1 / ticketScale)
        .frame(width: 500, height: 600)
        .scaleEffect(ticketScale)
    )
    defer { mounted.window.orderOut(nil) }

    #expect(try Self.checkedSurfaces(in: mounted, scale: scale) > 0)
  }

  @Test
  func `the editor redraws at a scale that changes while it is shown`() async throws {
    let mounted = try await Self.mount(
      SeedThemeInlineEditor(state: Self.state(), isDark: false, scale: OnboardingThemeStep.editorScale)
    )
    defer { mounted.window.orderOut(nil) }

    mounted.host.scale = 0.7
    mounted.root.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(200))

    let pad = try #require(Self.pointerSurfaces(in: mounted.host).max { $0.bounds.width < $1.bounds.width })
    #expect(abs(pad.convert(pad.bounds, to: nil).width - pad.bounds.width * 0.7) < 0.5)
  }

  @Test
  func `a scaleEffect around the editor misplaces its clicks`() async throws {
    let scale = OnboardingThemeStep.editorScale
    let mounted = try await Self.mount(
      SeedThemeInlineEditor(state: Self.state(), isDark: false).scaleEffect(scale)
    )
    defer { mounted.window.orderOut(nil) }

    var missed = 0
    for surface in Self.pointerSurfaces(in: mounted.host) where surface.isEnabled {
      for point in Self.probePoints(of: surface) where !Self.isTakenWhereDrawn(point, in: mounted) {
        missed += 1
      }
    }
    #expect(missed > 0)
  }

  private struct Mounted {
    let window: NSWindow
    let root: NSView
    let host: SeedThemeEditorHostView
  }

  private static func state() -> SeedThemeState {
    let state = SeedThemeEditorSession(hapticFeedback: {
    }).state
    state.setPreset(3, page: 0)
    return state
  }

  private static func mount(_ editor: some View) async throws -> Mounted {
    let size = NSSize(width: 600, height: 700)
    let root = NSHostingView(rootView: editor.frame(width: size.width, height: size.height))
    let window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = root
    window.orderFrontRegardless()
    root.layoutSubtreeIfNeeded()
    var host: SeedThemeEditorHostView?
    for _ in 0 ..< 100 {
      host = firstView(of: SeedThemeEditorHostView.self, in: root)
      let ready = host.map { pointerSurfaces(in: $0).filter { $0.isEnabled && $0.bounds.width > 8 }.count } ?? 0
      if ready >= 3 {
        break
      }
      try? await Task.sleep(for: .milliseconds(30))
    }
    guard let host else {
      window.orderOut(nil)
      throw MountFailure()
    }
    return Mounted(window: window, root: root, host: host)
  }

  private struct MountFailure: Error {
  }

  private static func checkedSurfaces(in mounted: Mounted, scale: CGFloat) throws -> Int {
    var checked = 0
    for surface in pointerSurfaces(in: mounted.host) where surface.isEnabled && surface.bounds.width > 8 {
      let drawn = surface.convert(surface.bounds, to: nil)
      #expect(abs(drawn.width - surface.bounds.width * scale) < 0.5)
      #expect(abs(drawn.height - surface.bounds.height * scale) < 0.5)
      for point in probePoints(of: surface) {
        #expect(isTakenWhereDrawn(point, in: mounted))
      }
      checked += 1
    }
    return checked
  }

  private static func probePoints(of surface: SeedThemePointerView) -> [NSPoint] {
    let bounds = surface.bounds
    let inset: CGFloat = 3
    let corners = [
      NSPoint(x: bounds.midX, y: bounds.midY),
      NSPoint(x: bounds.minX + inset, y: bounds.minY + inset),
      NSPoint(x: bounds.maxX - inset, y: bounds.minY + inset),
      NSPoint(x: bounds.minX + inset, y: bounds.maxY - inset),
      NSPoint(x: bounds.maxX - inset, y: bounds.maxY - inset),
    ]
    return corners
      .filter { local in
        let adapted = CGPoint(x: local.x + surface.coordinateOffset.x, y: local.y + surface.coordinateOffset.y)
        return surface.acceptsInputAt?(adapted) != false
      }
      .map { surface.convert($0, to: nil) }
  }

  private static func isTakenWhereDrawn(_ windowPoint: NSPoint, in mounted: Mounted) -> Bool {
    guard
      let container = mounted.root.superview,
      let surface = mounted.root.hitTest(container.convert(windowPoint, from: nil)) as? SeedThemePointerView
    else { return false }
    return surface.convert(surface.bounds, to: nil).insetBy(dx: -0.5, dy: -0.5).contains(windowPoint)
  }

  private static func pointerSurfaces(in view: NSView) -> [SeedThemePointerView] {
    ((view as? SeedThemePointerView).map { [$0] } ?? []) + view.subviews.flatMap(pointerSurfaces(in:))
  }

  private static func firstView<Found: NSView>(of type: Found.Type, in view: NSView) -> Found? {
    if let found = view as? Found {
      return found
    }
    for child in view.subviews {
      if let found = firstView(of: type, in: child) {
        return found
      }
    }
    return nil
  }
}
