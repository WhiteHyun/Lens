import AppKit
import SwiftUI
import Testing
import WorkspaceChromeUI
@testable import Lens

@MainActor
struct WorkspaceTopBarTests {
  private static let size: CGSize = .init(width: 900, height: WorkspaceTopBar.height)

  private let appState: AppState = .init()

  private func half(_ mode: WorkspaceNavigation.Mode) -> CGPoint {
    CGPoint(x: Self.size.width / 2 + (mode == .traffic ? -56 : 56), y: Self.size.height / 2)
  }

  private func window() async throws -> NSWindow {
    let bar = WorkspaceTopBar(context: WorkspaceTopBarContext(title: "All Traffic"))
      .frame(width: Self.size.width)
      .environment(appState)
    let window = NSWindow(
      contentRect: CGRect(origin: CGPoint(x: -20000, y: -26000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: bar)
    window.orderFrontRegardless()
    try await Task.sleep(for: .milliseconds(100))
    return window
  }

  private func send(_ type: NSEvent.EventType, at place: CGPoint, to window: NSWindow) async throws {
    try window.sendEvent(#require(NSEvent.mouseEvent(
      with: type,
      location: place,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: type == .leftMouseUp ? 0 : 1,
    )))
    try await Task.sleep(for: .milliseconds(50))
  }

  @Test
  func `the switch turns on the press, and letting go adds nothing`() async throws {
    let window = try await window()
    defer { window.orderOut(nil) }
    #expect(appState.workspace.mode == .traffic)

    try await send(.leftMouseDown, at: half(.collections), to: window)
    #expect(appState.workspace.mode == .collections)
    try await send(.leftMouseUp, at: half(.collections), to: window)
    #expect(appState.workspace.mode == .collections)
  }

  @Test
  func `Collections shows the page's name and its second line, as every page does`() async throws {
    appState.selectedSidebarSection = .collections
    let context = WorkspaceTopBarContext(title: "Page Name", subtitle: "2 collections · 5 requests")
    let page = try await BackgroundPage(WorkspaceTopBar(context: context).environment(appState), size: Self.size)
    let texts = page.texts.joined(separator: "\n")
    #expect(texts.contains("Page Name"))
    #expect(texts.contains("2 collections · 5 requests"))
    #expect(!texts.localizedCaseInsensitiveContains("proxy"))
  }

  @Test
  func `the thumb can be dragged on from the press, and back again`() async throws {
    let window = try await window()
    defer { window.orderOut(nil) }

    try await send(.leftMouseDown, at: half(.collections), to: window)
    #expect(appState.workspace.mode == .collections)
    for step in stride(from: 1, through: 7, by: 1) {
      let place = CGPoint(x: half(.collections).x - CGFloat(step) * 16, y: half(.collections).y)
      try await send(.leftMouseDragged, at: place, to: window)
    }
    #expect(appState.workspace.mode == .collections)
    try await send(.leftMouseUp, at: half(.traffic), to: window)
    #expect(appState.workspace.mode == .traffic)
  }
}
