import AppKit
import ComposableArchitecture
import DockUI
import SwiftUI
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
@Suite(.serialized)
struct DockEdgeTests {
  @Test
  func `the dock rests where its edge is let go, and the height is kept once`() async throws {
    let page = try await Page()
    defer { page.close() }
    #expect(page.dockHeight == 276)

    try await page.press()
    page.drag(by: 100)
    #expect(page.dockHeight == 376)
    #expect(page.store.dockHeightFraction == Double(DockGeometry.peekFraction))
    page.release(at: 100)
    #expect(abs(page.store.dockHeightFraction - 376 / 690) < 0.0001)
    #expect(page.dockHeight == 376)
    #expect(page.listHeight == 700)
  }

  @Test
  func `dragged down the dock closes, and the same movement brings it back`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.press()
    page.drag(by: -150)
    #expect(page.dockHeight == 240)
    #expect(page.store.isDockOpen)
    page.drag(by: -160)
    #expect(!page.store.isDockOpen)

    page.drag(by: -120)
    #expect(page.store.isDockOpen)
    try await page.wait { page.dockHeight == 240 }
    page.drag(by: 30)
    #expect(page.dockHeight == 306)
    page.release(at: 30)
    #expect(page.store.isDockOpen)
    #expect(abs(page.store.dockHeightFraction - 306 / 690) < 0.0001)
  }

  @Test
  func `a dock let go closed opens again as high as it was, with its row still selected`() async throws {
    let page = try await Page()
    defer { page.close() }
    let row = page.store.selectedTransactionId

    try await page.press()
    page.drag(by: -200)
    page.release(at: -200)
    #expect(!page.store.isDockOpen)
    #expect(page.store.selectedTransactionId == row)
    #expect(page.store.dockHeightFraction == Double(DockGeometry.peekFraction))

    page.store.send(.openKeyPressed)
    try await page.wait { page.dockHeight == 276 }
  }

  @Test
  func `Esc during the drag gives the dock its height back and doesn't close it`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.press()
    page.drag(by: -200)
    #expect(!page.store.isDockOpen)
    page.pressEscape()
    try await page.wait { page.store.isDockOpen && page.dockHeight == 276 }
    page.drag(by: -220)
    page.release(at: -220)
    #expect(page.store.isDockOpen)
    #expect(page.store.dockHeightFraction == Double(DockGeometry.peekFraction))
  }

  @Test
  func `a double-click goes to 40 percent of the page, and from there to 70`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.doubleClick()
    try await page.wait { page.store.dockHeightFraction == Double(DockGeometry.expandFraction) }
    #expect(abs(page.dockHeight - 483) < 0.5)
    try await page.doubleClick()
    try await page.wait { page.store.dockHeightFraction == Double(DockGeometry.peekFraction) }
    #expect(page.dockHeight == 276)
  }

  @Test
  func `a capture that is cleared during the drag takes the dock with it`() async throws {
    let page = try await Page()
    defer { page.close() }

    try await page.press()
    page.drag(by: 40)
    page.store.send(.selectionChanged(nil))
    page.layOut()
    page.drag(by: 80)
    page.release(at: 80)
    #expect(!page.store.isDockOpen)
    #expect(page.store.dockHeightFraction == Double(DockGeometry.peekFraction))
  }
}

@MainActor
private final class Page {
  private static let size: CGSize = .init(width: 900, height: 700)
  private static let edgeHeight: CGFloat = 10

  let store: StoreOf<TrafficFeature>
  private let place: Place = .init()
  private let window: NSWindow
  private var pressed: CGFloat = 0

  init() async throws {
    let transaction = HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: URL(string: "https://example.com/orders")!,
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    store = Store(initialState: TrafficFeature.State()) { TrafficFeature() }
    store.send(.selectionChanged(transaction.id))
    window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Content(store: store, transaction: transaction, place: place)
      .environment(TrafficStore())
      .environment(BreakpointEngine())
      .frame(width: Self.size.width, height: Self.size.height))
    window.orderFrontRegardless()
    try await wait { self.dockHeight > 0 }
  }

  func close() {
    window.close()
  }

  var dockHeight: CGFloat {
    layOut()
    return place.foot - Self.edgeHeight
  }

  var listHeight: CGFloat {
    layOut()
    return place.listHeight
  }

  func layOut() {
    window.contentView?.layoutSubtreeIfNeeded()
  }

  private func settle() async throws {
    for _ in 0 ..< 3 {
      layOut()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func wait(until isTrue: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 250 {
      if isTrue() {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record(
      "dock \(dockHeight), open \(store.isDockOpen), share \(store.dockHeightFraction)",
      sourceLocation: sourceLocation,
    )
  }

  func press() async throws {
    try await settle()
    pressed = dockHeight + Self.edgeHeight / 2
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
    let middle = dockHeight + Self.edgeHeight / 2
    for click in 1 ... 2 {
      send(.leftMouseDown, at: middle, clicks: click)
      send(.leftMouseUp, at: middle, clicks: click)
    }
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
    deliver(event)
  }

  private func deliver(_ event: NSEvent?) {
    guard let event else { return }
    NSApp.postEvent(event, atStart: false)
    while let next = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
      NSApp.sendEvent(next)
    }
    layOut()
  }

  private final class Place {
    var listHeight: CGFloat = 0
    var foot: CGFloat = 0
  }

  private struct Content: View {
    let store: StoreOf<TrafficFeature>
    let transaction: HttpTransaction
    let place: Place

    var body: some View {
      TrafficDockPanel(
        store: store,
        detail: store.isDockOpen ? .transaction(transaction) : nil,
        spaceTint: .clear,
        onClose: { store.send(.detailDismissed) },
      ) {
        List(place: place)
      }
      .environment(\._accessibilityReduceMotion, true)
    }

    private struct List: View {
      let place: Place
      @Environment(\.dockFoot) private var foot

      var body: some View {
        Color.clear
          .onChange(of: foot, initial: true) { place.foot = foot }
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { place.listHeight = $0 }
      }
    }
  }
}
