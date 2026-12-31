import AppKit
import Testing
import ThemeUI
@testable import Lens

@MainActor
struct WelcomeIntroWindowTests {
  @Test
  func `native frame routes only the top strip to window dragging`() throws {
    let presenter = OnboardingWindowPresenter()
    presenter.presentIntroReplay(themeManager: ThemeManager(), onComplete: {
    })
    defer { presenter.dismiss() }
    let window = try #require(presenter.window)
    let content = try #require(window.contentView)
    let handle = try #require(content.subviews.compactMap { $0 as? WindowDragHandle.DragView }.first)
    #expect(!window.isMovable)
    presenter.setSurfaceRevealed(true)
    content.layoutSubtreeIfNeeded()

    #expect(window.isMovable)
    #expect(!window.isMovableByWindowBackground)
    #expect(!handle.allowsZoom)
    #expect(!handle.mouseDownCanMoveWindow)
    #expect(handle.frame.height == 56)
    #expect(handle.frame.maxY == content.bounds.maxY)
    let frameView = try #require(content.superview)
    for x in [120.0, content.bounds.midX, content.bounds.maxX - 120] {
      for depth in [20.0, 40.0, 55.0] {
        let point = NSPoint(x: x, y: content.bounds.maxY - depth)
        let framePoint = content.convert(point, to: frameView.superview)
        #expect(frameView.hitTest(framePoint) === handle)
      }
    }
    let body = NSPoint(x: content.bounds.midX, y: content.bounds.maxY - 80)
    #expect(frameView.hitTest(content.convert(body, to: frameView.superview)) !== handle)
    presenter.setSurfaceRevealed(false)
    #expect(!window.isMovable)
    let top = NSPoint(x: content.bounds.midX, y: content.bounds.maxY - 40)
    #expect(frameView.hitTest(content.convert(top, to: frameView.superview)) !== handle)
  }

  @Test
  func `native drag region follows resized setup window`() throws {
    let presenter = OnboardingWindowPresenter()
    presenter.presentIntroReplay(themeManager: ThemeManager(), onComplete: {
    })
    defer { presenter.dismiss() }
    let window = try #require(presenter.window)
    let content = try #require(window.contentView)
    let handle = try #require(content.subviews.compactMap { $0 as? WindowDragHandle.DragView }.first)
    window.setContentSize(OnboardingWindowPresenter.contentSize)
    presenter.setSurfaceRevealed(true)
    content.layoutSubtreeIfNeeded()
    #expect(handle.frame.width == content.bounds.width)
    #expect(handle.frame.height == 56)
    #expect(handle.frame.maxY == content.bounds.maxY)
  }

  @Test
  func `the Window Server sends clicks anywhere in the frame to the intro`() async throws {
    let presenter = OnboardingWindowPresenter()
    presenter.presentIntroReplay(themeManager: ThemeManager(), onComplete: {
    })
    defer { presenter.dismiss() }
    let window = try #require(presenter.window)
    try await Task.sleep(for: .milliseconds(300))

    let frame = window.frame
    let points = [
      NSPoint(x: frame.minX + 4, y: frame.minY + 4),
      NSPoint(x: frame.minX + frame.width * 0.15, y: frame.midY),
      NSPoint(x: frame.midX, y: frame.minY + 40),
      NSPoint(x: frame.midX, y: frame.maxY - 20),
    ]
    for point in points {
      #expect(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == window.windowNumber)
    }
  }
}
