import AppKit
import CustomDump
import Foundation
import LensCoreKit
import LensFoundation
import ProxyEngine
import SidebarUI
import Testing
@testable import Lens

@MainActor
struct SidebarHostDragTests {
  private static let pitch: CGFloat = SidebarMetrics.rowPitch
  private static let hosts = ["a", "b", "c", "d", "m"].map { SidebarCapture.Host(host: $0, count: 1) }

  private final class FlippedView: NSView {
    override var isFlipped: Bool {
      true
    }
  }

  private func drag(_ host: String, among places: Range<Int> = 0 ..< 4, by distance: CGFloat) -> SidebarHostDrag {
    let drag = SidebarHostDrag()
    drag.reduceMotion = true
    drag.feedback = {
    }
    drag.pointerMoved(host, in: Self.hosts, among: places, from: 100, to: 100 + distance)
    return drag
  }

  @Test
  func `the others make way, and letting go gives the new order`() {
    let drag = drag("a", by: Self.pitch * 2)
    #expect(drag.held == "a")
    expectNoDifference(
      Self.hosts.enumerated().map { drag.offset(of: $1.host, at: $0) },
      [Self.pitch * 2, -Self.pitch, -Self.pitch, 0, 0],
    )
    expectNoDifference(drag.pointerReleased(), ["b", "c", "a", "d", "m"])
    #expect(drag.isSettling)
  }

  @Test
  func `a muted host stays among the muted ones`() {
    #expect(drag("a", by: 1000).pointerReleased() == ["b", "c", "d", "a", "m"])
    #expect(drag("m", among: 4 ..< 5, by: -1000).held == nil)
  }

  @Test
  func `Esc puts it back, and the same press picks nothing up again`() {
    let drag = drag("a", by: Self.pitch)
    drag.dragCancelled()
    #expect(drag.heldOffset == 0)
    drag.finish()
    drag.pointerMoved("a", in: Self.hosts, among: 0 ..< 4, from: 100, to: 300)
    #expect(drag.held == nil)
    drag.pointerMoved("b", in: Self.hosts, among: 0 ..< 4, from: 100, to: 300)
    #expect(drag.held == "b")
    drag.finish()
    #expect(drag.pointerReleased() == nil)

    drag.pointerMoved("a", in: Self.hosts, among: 0 ..< 4, from: 100, to: 300)
    #expect(drag.held == "a")
  }

  @Test
  func `hosts that come and go wait until the drag is over, and counts don't`() {
    let drag = drag("a", by: Self.pitch)
    let now = [SidebarCapture.Host(host: "new", count: 9), SidebarCapture.Host(host: "b", count: 7)]
    expectNoDifference(drag.shown(now).map { "\($0.host) \($0.count)" }, ["a 1", "b 7", "c 1", "d 1", "m 1"])
    drag.finish()
    expectNoDifference(drag.shown(now), now)
  }

  @Test
  func `near the edge the list scrolls under what is held`() {
    let scrollView = NSScrollView(frame: CGRect(x: 0, y: 0, width: 200, height: 300))
    scrollView.documentView = FlippedView(frame: CGRect(x: 0, y: 0, width: 200, height: 900))
    let hosts = (0 ..< 20).map { SidebarCapture.Host(host: "\($0)", count: 1) }
    let drag = SidebarHostDrag()
    drag.scrollView = scrollView
    drag.feedback = {
    }
    drag.pointerMoved("0", in: hosts, among: 0 ..< 20, from: 20, to: 290)
    #expect(drag.heldOffset == 270)
    drag.scroll(at: 0, frames: 1)
    drag.scroll(at: 1, frames: 10)
    let scrolled = scrollView.contentView.bounds.minY
    #expect(scrolled > 0)
    #expect(drag.heldOffset == 270 + scrolled)
    drag.finish()
  }

  @Test
  func `dragging a host down the sidebar keeps its new place`() async throws {
    let appState = try await makeAppState()
    let sidebar = try await HostedSidebar(appState)
    try expectNoDifference(order(in: sidebar), ["one", "two", "three", "muted"])

    let press = try depth(of: "one", in: sidebar) + 12
    try await sidebar.send(.leftMouseDown, depth: press)
    #expect(appState.selectedSidebarSection == .hostFilter("one.example.com"))
    for step in 1 ... 9 {
      try await sidebar.send(.leftMouseDragged, depth: press + CGFloat(step) * 10)
    }
    try await sidebar.send(.leftMouseUp, depth: press + 90)
    expectNoDifference(
      appState.hostOrders[appState.activeSpaceId].hosts.map { String($0.prefix { $0 != "." }) },
      ["muted", "two", "three", "one"],
    )
    try await Task.sleep(for: .milliseconds(400))
    try expectNoDifference(order(in: sidebar), ["two", "three", "one", "muted"])

    try sidebar.choose("Move Up", inMenuWith: "Clear Traffic for one.example.com")
    try await Task.sleep(for: .milliseconds(500))
    try expectNoDifference(order(in: sidebar), ["two", "one", "three", "muted"])

    try sidebar.choose("Sort by Request Count")
    try await Task.sleep(for: .milliseconds(500))
    try expectNoDifference(order(in: sidebar), ["one", "two", "three", "muted"])
  }

  @Test
  func `a deleted Space leaves no order behind`() {
    let work = Space(name: "Work", sortOrder: 1)
    let appState = AppState(spaces: [.makeDefault(), work])
    appState.hostOrders[work.id] = SidebarHostOrder(hosts: ["a"])
    appState.deleteSpace(work.id)
    #expect(appState.hostOrders[work.id].isByRequestCount)
  }

  private func order(in sidebar: HostedSidebar) throws -> [String] {
    try sidebar.rowDepths().sorted { $0.value < $1.value }
      .map { String($0.key.dropFirst("Clear Traffic for ".count).prefix { $0 != "." }) }
  }

  private func depth(of host: String, in sidebar: HostedSidebar) throws -> CGFloat {
    try #require(sidebar.rowDepths()["Clear Traffic for \(host).example.com"])
  }

  private func makeAppState() async throws -> AppState {
    let appState = AppState(mutedHosts: ["muted.example.com"])
    let counts = ["muted": 5, "one": 4, "two": 3, "three": 2]
    for (name, count) in counts {
      for _ in 0 ..< count {
        try appState.coordinator.trafficStore.recordNewRequest(
          id: UUID(),
          method: "GET",
          url: #require(URL(string: "https://\(name).example.com/items")),
          host: "\(name).example.com",
          headers: [],
          body: nil,
          isHTTPS: true,
          requestSentTime: .now,
          clientAddress: "127.0.0.1",
          clientApp: nil,
        )
      }
    }
    for _ in 0 ..< 250 where appState.trafficMirror.transactions.count < 14 {
      try await Task.sleep(for: .milliseconds(20))
    }
    try #require(appState.trafficMirror.transactions.count == 14)
    return appState
  }
}
