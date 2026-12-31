import AppFeature
import AppKit
import BreakpointQueueFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import NIOCore
import NIOPosix
import ProxyEngine
import SwiftUI
import Testing
import TrafficFeature
@testable import Lens
@testable import SidebarUI

@MainActor
struct AllTrafficTileTests {
  private static let tile: CGRect = .init(x: 20, y: 20, width: 77, height: SidebarMetrics.tileHeight)

  private struct Page: View {
    @Bindable var appState: AppState

    var body: some View {
      AllTrafficTile(label: "All Traffic", selection: $appState.selectedSidebarSection)
        .frame(width: AllTrafficTileTests.tile.width)
        .padding(AllTrafficTileTests.tile.minX)
        .environment(appState)
    }
  }

  private let appState: AppState = .init()

  private var queue: BreakpointQueueFeature.State {
    appState.appStore.traffic.queue
  }

  private func hold(_ count: Int) async throws {
    for _ in 0 ..< count {
      _ = appState.coordinator.breakpointEngine.publishInterception(
        interceptionId: UUID(),
        transactionId: UUID(),
        phase: .request,
        rule: BreakpointRule(name: "Pause orders"),
        method: "GET",
        url: "https://api.example.com/orders",
        headers: [],
        body: nil,
        eventLoop: MultiThreadedEventLoopGroup.singleton.next(),
      )
    }
    for _ in 0 ..< 500 where appState.breakpointMirror.activeInterceptions.count != count {
      try await Task.sleep(for: .milliseconds(4))
    }
    try #require(appState.breakpointMirror.activeInterceptions.count == count)
  }

  private func releaseAll() {
    let engine = appState.coordinator.breakpointEngine
    for interception in engine.activeInterceptions {
      engine.cancel(interceptionId: interception.id)
    }
  }

  private func window() async throws -> NSWindow {
    let content = NSHostingView(rootView: Page(appState: appState))
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: content.fittingSize),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = content
    window.orderFrontRegardless()
    try await Task.sleep(for: .milliseconds(100))
    return window
  }

  private func click(_ point: CGPoint, in window: NSWindow) async throws {
    try await send([.leftMouseDown, .leftMouseUp], at: point, to: window)
  }

  private func send(_ types: [NSEvent.EventType], at point: CGPoint, to window: NSWindow) async throws {
    for type in types {
      let event = try #require(NSEvent.mouseEvent(
        with: type,
        location: NSPoint(x: point.x, y: window.frame.height - point.y),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1,
      ))
      window.sendEvent(event)
    }
    try await Task.sleep(for: .milliseconds(50))
  }

  private var badge: CGPoint {
    CGPoint(x: Self.tile.maxX - 8, y: Self.tile.minY + 2)
  }

  private var icon: CGPoint {
    CGPoint(x: Self.tile.midX, y: Self.tile.midY)
  }

  @Test
  func `a click on the badge opens the queue`() async throws {
    try await hold(2)
    defer { releaseAll() }
    appState.selectedSidebarSection = .rules
    let window = try await window()
    defer { window.orderOut(nil) }

    try await click(badge, in: window)

    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(queue.isPresented)
  }

  @Test
  func `a click on the rest of the tile opens Traffic, with the queue closed`() async throws {
    try await hold(2)
    defer { releaseAll() }
    appState.selectedSidebarSection = .rules
    let window = try await window()
    defer { window.orderOut(nil) }

    try await click(icon, in: window)
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(!queue.isPresented)

    appState.showBreakpointQueue()
    try await click(icon, in: window)
    #expect(!queue.isPresented)
    #expect(appState.breakpointMirror.activeInterceptions.count == 2)
  }

  @Test
  func `the tile opens Traffic on the press, wherever the button is let go`() async throws {
    appState.selectedSidebarSection = .rules
    let window = try await window()
    defer { window.orderOut(nil) }

    try await send([.leftMouseDown], at: icon, to: window)
    #expect(appState.selectedSidebarSection == .allTraffic)

    appState.selectedSidebarSection = .rules
    try await send([.leftMouseUp], at: icon, to: window)
    #expect(appState.selectedSidebarSection == .rules)
  }

  @Test
  func `without requests waiting the corner is the tile's`() async throws {
    appState.selectedSidebarSection = .rules
    let window = try await window()
    defer { window.orderOut(nil) }

    try await click(badge, in: window)

    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(!queue.isPresented)
  }

  @Test
  func `the badge moves nothing`() async throws {
    let size = NSHostingView(rootView: Page(appState: appState)).fittingSize
    try await hold(1)
    defer { releaseAll() }
    #expect(NSHostingView(rootView: Page(appState: appState)).fittingSize == size)
  }

  @Test
  func `the number has room for two digits`() {
    #expect(SidebarTileBadge.label(1) == "1")
    #expect(SidebarTileBadge.label(99) == "99")
    #expect(SidebarTileBadge.label(100) == "99+")
  }
}
