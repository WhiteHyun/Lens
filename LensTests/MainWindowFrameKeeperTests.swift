import AppKit
import Testing
@testable import Lens

@MainActor
struct MainWindowFrameKeeperTests {
  private let defaults: UserDefaults
  private let window: NSWindow

  init() throws {
    let suite = "com.whitehyun.Lens.MainWindowFrameKeeperTests.\(UUID().uuidString)"
    defaults = try #require(UserDefaults(suiteName: suite))
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 532),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
  }

  private func frame(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) throws -> NSRect {
    let screen = try #require(NSScreen.main).visibleFrame
    return NSRect(x: screen.minX + x, y: screen.minY + y, width: width, height: height)
  }

  private func descriptor(of frame: NSRect) -> NSWindow.PersistableFrameDescriptor {
    let scratch = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
    scratch.setFrame(frame, display: false)
    return scratch.frameDescriptor
  }

  private func settle() async throws {
    try await Task.sleep(for: .milliseconds(50))
  }

  @Test
  func `a revealed window goes back to the frame it was left at`() async throws {
    let left = try frame(x: 40, y: 30, width: 720, height: 460)
    defaults.set(descriptor(of: left), forKey: MainWindowFrameKeeper.defaultsKey)
    let keeper = MainWindowFrameKeeper(defaults: defaults)

    window.orderFront(nil)
    defer { window.orderOut(nil) }
    keeper.windowRevealed(window)
    try await settle()

    #expect(window.frame == left)
  }

  @Test
  func `SwiftUI's own record is taken over while Lens has none`() async throws {
    let left = try frame(x: 60, y: 50, width: 760, height: 480)
    defaults.set(descriptor(of: left), forKey: MainWindowFrameKeeper.swiftUIDefaultsKey)
    let keeper = MainWindowFrameKeeper(defaults: defaults)

    window.orderFront(nil)
    defer { window.orderOut(nil) }
    keeper.windowRevealed(window)
    try await settle()

    #expect(window.frame == left)
    #expect(defaults.string(forKey: MainWindowFrameKeeper.defaultsKey) == window.frameDescriptor)
  }

  @Test
  func `a move after the reveal is saved, and one while hidden isn't`() async throws {
    let keeper = MainWindowFrameKeeper(defaults: defaults)
    window.orderFront(nil)
    defer { window.orderOut(nil) }
    keeper.windowRevealed(window)
    try await settle()

    try window.setFrame(frame(x: 80, y: 40, width: 780, height: 490), display: false)
    let moved = window.frameDescriptor
    #expect(defaults.string(forKey: MainWindowFrameKeeper.defaultsKey) == moved)

    window.orderOut(nil)
    try window.setFrame(frame(x: 10, y: 10, width: 700, height: 450), display: false)
    #expect(defaults.string(forKey: MainWindowFrameKeeper.defaultsKey) == moved)
  }

  @Test
  func `a window SwiftUI didn't place goes to the middle when nothing is saved`() async throws {
    let keeper = MainWindowFrameKeeper(defaults: defaults)
    window.setFrameOrigin(.zero)
    window.orderFront(nil)
    defer { window.orderOut(nil) }
    keeper.windowRevealed(window)
    try await settle()

    let screen = try #require(window.screen ?? NSScreen.main).visibleFrame
    #expect(abs(window.frame.midX - screen.midX) <= 1)
  }
}
