import AppKit
import ComposableArchitecture
import ProxyEngine
import Testing
import TransactionDetailUI
@testable import TrafficFeature

@MainActor
struct FloatingRowClickTests {
  private static let interval: Duration = .milliseconds(500)

  private let clock: TestClock = .init()
  private let click: FloatingRowClick
  private let rows: [HttpTransaction] = (1 ... 3).map(Self.row)
  private let answers: LockIsolated<[String]> = .init([])

  init() {
    click = FloatingRowClick(clock: clock, interval: Self.interval)
  }

  fileprivate nonisolated static func row(_ number: Int) -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: number,
      method: "GET",
      url: URL(string: "https://api.example.test/orders/\(number)")!,
      host: "api.example.test",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
  }

  private func click(_ index: Int, count: Int = 1) {
    click.pressed(rows[index], among: rows, clickCount: count)
    click.clicked { [answers] in
      answers.withValue { $0.append("preview \(index)") }
    } open: {
      answers.withValue { $0.append("open \(index)") }
    }
    click.ended()
  }

  @Test
  func `the pressed row is marked until the preview opens, and the rows hold still`() async {
    click.pressed(rows[1], among: rows, clickCount: 1)
    #expect(click.row == rows[1].id)
    #expect(click.rows?.map(\.id) == rows.map(\.id))

    click(1)
    #expect(click.row == rows[1].id)
    #expect(answers.value.isEmpty)

    await clock.advance(by: Self.interval)
    #expect(answers.value == ["preview 1"])
    #expect(click.row == nil)
    #expect(click.rows == nil)
  }

  @Test
  func `two clicks on one row open it, and a third adds nothing`() async {
    click(0)
    click(0, count: 2)
    #expect(answers.value == ["open 0"])
    #expect(click.row == nil)

    click(0, count: 3)
    await clock.advance(by: Self.interval * 2)
    #expect(answers.value == ["open 0"])
  }

  @Test
  func `two quick clicks on two rows preview the second`() async {
    click(0)
    click(1, count: 2)
    #expect(answers.value.isEmpty)

    await clock.advance(by: Self.interval * 2)
    #expect(answers.value == ["preview 1"])
  }

  @Test
  func `a row that is pressed and let go elsewhere stays as it was`() async {
    click.pressed(rows[2], among: rows, clickCount: 1)
    click.ended()
    #expect(click.row == nil)
    #expect(click.rows == nil)

    await clock.advance(by: Self.interval)
    #expect(answers.value.isEmpty)
  }

  @Test
  func `a second click that finds the rows back under a closed preview does nothing`() async {
    click(0)
    await clock.advance(by: Self.interval)
    click(0, count: 2)
    await clock.advance(by: Self.interval)
    #expect(answers.value == ["preview 0"])
  }

  @Test
  func `closing the panel drops a click that waits`() async {
    click(0)
    click.cancel()
    await clock.advance(by: Self.interval)
    #expect(answers.value.isEmpty)
    #expect(click.row == nil)
  }
}

@MainActor
struct FloatingPanelTests {
  @Test
  func `new requests come in again after a pressed row was scrolled away`() async throws {
    _ = NSApplication.shared
    var rows = (1 ... 90).map(FloatingRowClickTests.row)
    let tools = TrafficTools()
    tools.update(rows, capture: rows)
    tools.floating.show(tools: tools, loader: .none)
    defer { tools.floating.close() }
    let panel = try #require(NSApp.windows.first { $0.identifier?.rawValue == "lens.floatingTraffic" })
    panel.setFrameOrigin(CGPoint(x: -20000, y: -36000))
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    try await waitUntil(panel) { shows(88, in: panel) && scrollView(in: panel.contentView) != nil }

    let pressed = try #require(element("floatingRow-88", in: panel.contentView))
    let frame = try panel.convertFromScreen(#require(pressed.accessibilityFrame?()))
    let place = CGPoint(x: frame.midX, y: frame.midY)
    try send(.leftMouseDown, at: place, to: panel)
    rows.append(FloatingRowClickTests.row(91))
    tools.update(rows, capture: rows)
    try await settle(panel)
    #expect(!shows(91, in: panel))

    let list = try #require(scrollView(in: panel.contentView))
    scroll(list, to: 1800)
    try await waitUntil(panel) { !shows(88, in: panel) }
    #expect(!shows(88, in: panel))
    try send(.leftMouseUp, at: place, to: panel)
    scroll(list, to: 0)
    try await waitUntil(panel) { shows(91, in: panel) }
    #expect(shows(91, in: panel))
  }

  private func shows(_ number: Int, in panel: NSWindow) -> Bool {
    element("floatingRow-\(number)", in: panel.contentView) != nil
  }

  private func element(_ identifier: String, in element: AnyObject?) -> AnyObject? {
    if element?.accessibilityIdentifier?() == identifier {
      return element
    }
    for child in (element?.accessibilityChildren?() ?? nil) ?? [] {
      if let found = self.element(identifier, in: child as AnyObject) {
        return found
      }
    }
    return nil
  }

  private func scrollView(in view: NSView?) -> NSScrollView? {
    if let list = view as? NSScrollView, list.documentView != nil {
      return list
    }
    return view?.subviews.lazy.compactMap { scrollView(in: $0) }.first
  }

  private func scroll(_ list: NSScrollView, to offset: CGFloat) {
    list.contentView.scroll(to: CGPoint(x: 0, y: offset))
    list.reflectScrolledClipView(list.contentView)
  }

  private func settle(_ panel: NSWindow) async throws {
    for _ in 0 ..< 5 {
      panel.contentView?.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  private func waitUntil(_ panel: NSWindow, _ condition: () -> Bool) async throws {
    for _ in 0 ..< 30 where !condition() {
      try await settle(panel)
    }
  }

  private func send(_ type: NSEvent.EventType, at place: CGPoint, to panel: NSWindow) throws {
    try panel.sendEvent(#require(NSEvent.mouseEvent(
      with: type,
      location: place,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: panel.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: type == .leftMouseUp ? 0 : 1,
    )))
  }
}
