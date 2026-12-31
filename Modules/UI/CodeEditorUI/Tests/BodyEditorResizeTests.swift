import AppKit
import SwiftUI
import Testing
@testable import CodeEditorUI

@MainActor
struct BodyEditorResizeTests {
  private static let defaultHeight: CGFloat = 240
  private static let editorTop: CGFloat = 32
  private static var handleDepth: CGFloat {
    editorTop + defaultHeight - 2
  }

  @Test
  func `the size button fits the editor to the body, then returns it to the default`() async throws {
    let mounted = try await Self.mount(lines: 30)
    defer { mounted.close() }
    #expect(mounted.editorHeight == Self.defaultHeight)

    let fitted = await Self.eventually {
      if mounted.saved == 0 {
        mounted.click(x: mounted.sizeButtonX, fromTop: 14)
      }
      return mounted.saved == BodyEditorHeight.savedFit && mounted.editorHeight > 400
    }
    #expect(fitted)
    #expect(mounted.editorHeight < BodyEditorHeight.maximum)

    mounted.click(x: mounted.sizeButtonX, fromTop: 14)
    #expect(await Self.eventually { mounted.saved == 0 && mounted.editorHeight == Self.defaultHeight })
  }

  @Test
  func `the size button does nothing while the whole body is in view`() async throws {
    let mounted = try await Self.mount(lines: 3)
    defer { mounted.close() }

    try await Task.sleep(for: .milliseconds(400))
    mounted.click(x: mounted.sizeButtonX, fromTop: 14)
    try await Task.sleep(for: .milliseconds(150))
    #expect(mounted.saved == 0)
    #expect(mounted.editorHeight == Self.defaultHeight)
  }

  @Test
  func `dragging the bottom edge resizes the editor, and a double-click there resets it`() async throws {
    let mounted = try await Self.mount(lines: 30)
    defer { mounted.close() }

    mounted.drag(x: 300, fromTop: Self.handleDepth, by: 100)
    #expect(await Self.eventually { mounted.saved == Double(Self.defaultHeight + 100) })
    #expect(mounted.editorHeight == Self.defaultHeight + 100)

    mounted.click(x: 300, fromTop: Self.handleDepth + 100, count: 2)
    #expect(await Self.eventually { mounted.saved == 0 && mounted.editorHeight == Self.defaultHeight })
  }

  @Test
  func `a double-click that slides a point or two still resets`() async throws {
    let mounted = try await Self.mount(lines: 30)
    defer { mounted.close() }

    mounted.drag(x: 300, fromTop: Self.handleDepth, by: 60)
    #expect(await Self.eventually { mounted.saved == Double(Self.defaultHeight + 60) })

    mounted.click(x: 300, fromTop: Self.handleDepth + 60, count: 2, slide: 2)
    #expect(await Self.eventually { mounted.saved == 0 })
  }

  @Test
  func `a drag stops at the minimum height`() async throws {
    let mounted = try await Self.mount(lines: 30)
    defer { mounted.close() }

    mounted.drag(x: 300, fromTop: Self.handleDepth, by: -400)
    #expect(await Self.eventually { mounted.saved == Double(BodyEditorHeight.minimum) })
    #expect(mounted.editorHeight == BodyEditorHeight.minimum)
  }

  @MainActor
  private struct Mounted {
    let window: NSWindow
    let defaults: UserDefaults
    let suite: String

    var saved: Double {
      defaults.double(forKey: BodyEditorPlace.mapLocal.storageKey)
    }

    var editorHeight: CGFloat {
      window.contentView?.layoutSubtreeIfNeeded()
      var queue = window.contentView.map { [$0] } ?? []
      while let view = queue.popLast() {
        if let scrollView = view as? NSScrollView {
          return scrollView.frame.height
        }
        queue.append(contentsOf: view.subviews)
      }
      return 0
    }

    var sizeButtonX: CGFloat {
      window.frame.width - 19
    }

    func click(x: CGFloat, fromTop: CGFloat, count: Int = 1, slide: CGFloat = 0) {
      let point = NSPoint(x: x, y: window.frame.height - fromTop)
      let released = NSPoint(x: x, y: point.y - slide)
      for click in 1 ... count {
        send(.leftMouseDown, at: point, clickCount: click)
        if slide != 0 {
          send(.leftMouseDragged, at: released, clickCount: click)
        }
        send(.leftMouseUp, at: released, clickCount: click)
      }
    }

    func drag(x: CGFloat, fromTop: CGFloat, by distance: CGFloat) {
      let start = NSPoint(x: x, y: window.frame.height - fromTop)
      send(.leftMouseDown, at: start)
      for step in 1 ... 10 {
        send(.leftMouseDragged, at: NSPoint(x: x, y: start.y - distance * CGFloat(step) / 10))
      }
      send(.leftMouseUp, at: NSPoint(x: x, y: start.y - distance))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, clickCount: Int = 1) {
      guard
        let event = NSEvent.mouseEvent(
          with: type,
          location: point,
          modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber,
          context: nil,
          eventNumber: 0,
          clickCount: clickCount,
          pressure: 1,
        )
      else { return }
      window.sendEvent(event)
    }

    func close() {
      window.orderOut(nil)
      defaults.removePersistentDomain(forName: suite)
    }
  }

  private static func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0 ..< 40 {
      if condition() {
        return true
      }
      try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
  }

  private static func mount(lines: Int) async throws -> Mounted {
    let suite = "com.whitehyun.Lens.BodyEditorResizeTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let body = (1 ... lines).map { "  \"key\($0)\": \($0)" }.joined(separator: ",\n")
    let size = NSSize(width: 600, height: 900)
    let root = NSHostingView(
      rootView: BodyEditor(
        text: .constant("{\n\(body)\n}"),
        format: .constant(.json),
        height: defaultHeight,
        resizableAs: .mapLocal,
      )
      .defaultAppStorage(defaults)
      .frame(width: size.width, height: size.height, alignment: .top)
    )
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
    let mounted = Mounted(window: window, defaults: defaults, suite: suite)
    guard await eventually({ mounted.editorHeight == defaultHeight }) else {
      mounted.close()
      throw MountFailure()
    }
    return mounted
  }

  private struct MountFailure: Error {
  }
}
