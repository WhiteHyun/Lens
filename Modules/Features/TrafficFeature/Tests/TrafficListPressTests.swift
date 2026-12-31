import AppKit
import ComposableArchitecture
import Foundation
import ProxyEngine
import SwiftUI
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficListPressTests {
  @Test
  func `with the dock closed the press selects its row, and letting go opens it`() async throws {
    let list = try await HostedList()

    try await list.press(1)
    #expect(list.selected == [1])
    #expect(!list.store.isDockOpen)

    try await list.letGo(over: 1)
    #expect(list.selected == [1])
    #expect(list.opened == 1)
  }

  @Test
  func `with the dock open the press shows its request`() async throws {
    let list = try await HostedList(opened: 0)

    try await list.press(2)
    #expect(list.opened == 2)
    try await list.letGo(over: 2)
    #expect(list.opened == 2)
    #expect(list.selected == [2])
  }

  @Test
  func `a click that takes its time opens the dock too`() async throws {
    let list = try await HostedList()
    try await list.press(1)
    try await Task.sleep(for: .milliseconds(900))
    #expect(!list.store.isDockOpen)
    try await list.letGo(over: 1)
    #expect(list.opened == 1)
  }

  @Test
  func `a press let go off its row selects it and opens nothing`() async throws {
    let list = try await HostedList()

    try await list.press(1)
    try await list.letGo(over: 3)
    #expect(list.selected == [1])
    #expect(!list.store.isDockOpen)
    #expect(list.store.selectedTransactionId == list.rows[1].id)

    try await list.press(1)
    try await list.letGo(over: 1)
    #expect(list.opened == 1)
  }

  @Test
  func `a press on one of three selected rows keeps them until it is let go`() async throws {
    let list = try await HostedList(opened: 0)
    try await list.press(1, keys: .command)
    #expect(list.selected == [0, 1])
    try await list.letGo(over: 1, keys: .command)
    try await list.press(2, keys: .command)
    try await list.letGo(over: 2, keys: .command)
    #expect(list.selected == [0, 1, 2])

    try await list.press(1)
    #expect(list.selected == [0, 1, 2])
    #expect(list.opened == 0)
    try await list.letGo(over: 1)
    #expect(list.selected == [1])
    #expect(list.opened == 1)
  }

  @Test
  func `a Shift-press leaves the selection to the preview`() async throws {
    let list = try await HostedList(opened: 0)
    try await list.press(2, keys: .shift)
    try await list.letGo(over: 2, keys: .shift)
    #expect(list.opened == 0)
    #expect(list.peek.item?.transaction.id == list.rows[2].id)
  }

  @Test
  func `the click that opens the dock takes the second one of a double-click with it`() async throws {
    let list = try await HostedList()
    let place = try list.place(of: 1)
    try await list.press(1)
    try list.letGo(at: place)

    try list.send(.leftMouseDown, at: place, keys: .command, clickCount: 2)
    try list.send(.leftMouseUp, at: place, keys: .command, clickCount: 2)
    try await list.settle()
    #expect(list.selected == [1])
    #expect(list.opened == 1)
  }

  @Test
  func `VoiceOver opens a request with one press`() async throws {
    let list = try await HostedList()
    list.pressWithVoiceOver(2)
    try await list.settle()
    #expect(list.opened == 2)
    #expect(list.selected == [2])
  }
}

@MainActor
private final class HostedList {
  private struct Page: View {
    let rows: [HttpTransaction]
    let store: StoreOf<TrafficFeature>
    let placement: TrafficListPlacement
    @State private var ruleDraft: TransactionRuleDraft?
    @State private var selection: TrafficListSelection = .init()

    var body: some View {
      TrafficListContentView(
        transactions: rows,
        saveSegment: nil,
        totalTransactionCount: rows.count,
        projectionRevision: 0,
        store: store,
        placement: placement,
        listSelection: selection,
        ruleDraft: $ruleDraft,
      )
    }
  }

  private static var corner: CGFloat = -20000

  let rows: [HttpTransaction] = (0 ..< 5).map(HostedList.row)
  let peek: TrafficPeek = .init()
  let store: StoreOf<TrafficFeature>
  private let placement: TrafficListPlacement = .init()
  private let window: NSWindow
  private let host: NSView
  private var isButtonDown = false

  init(opened: Int? = nil) async throws {
    _ = NSApplication.shared
    store = Store(initialState: TrafficFeature.State()) { TrafficFeature() }
    host = NSHostingView(
      rootView: Page(rows: rows, store: store, placement: placement)
        .environment(TrafficStore())
        .environment(peek)
    )
    Self.corner -= 1000
    window = NSWindow(
      contentRect: CGRect(x: Self.corner, y: -24000, width: 900, height: 400),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    placement.isButtonDown = { [weak self] in self?.isButtonDown == true }
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    try await settle()
    if let opened {
      try await press(opened)
      try await letGo(over: opened)
    }
  }

  isolated deinit {
    window.close()
  }

  nonisolated static func row(_ number: Int) -> HttpTransaction {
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

  var opened: Int? {
    guard store.isDockOpen else { return nil }
    return rows.firstIndex { $0.id == store.selectedTransactionId }
  }

  var selected: [Int] {
    rows.indices.filter { path($0)?.isAccessibilitySelected?() == true }
  }

  func press(_ row: Int, keys: NSEvent.ModifierFlags = []) async throws {
    isButtonDown = true
    try send(.leftMouseDown, at: place(of: row), keys: keys)
    try await settle()
  }

  func letGo(over row: Int, keys: NSEvent.ModifierFlags = []) async throws {
    try letGo(at: place(of: row), keys: keys)
    try await settle()
  }

  func letGo(at place: CGPoint, keys: NSEvent.ModifierFlags = []) throws {
    isButtonDown = false
    try send(.leftMouseUp, at: place, keys: keys)
  }

  func place(of row: Int) throws -> CGPoint {
    let place = try window.convertFromScreen(#require(path(row)?.accessibilityFrame?()))
    return CGPoint(x: place.midX, y: place.midY)
  }

  func pressWithVoiceOver(_ row: Int) {
    #expect(path(row)?.accessibilityPerformPress?() == true)
  }

  func send(
    _ type: NSEvent.EventType,
    at place: CGPoint,
    keys: NSEvent.ModifierFlags = [],
    clickCount: Int = 1,
  ) throws {
    let event = try #require(NSEvent.mouseEvent(
      with: type,
      location: place,
      modifierFlags: keys,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: clickCount,
      pressure: type == .leftMouseUp ? 0 : 1,
    ))
    NSApp.postEvent(event, atStart: true)
    if let next = NSApp.nextEvent(matching: .any, until: .now + 1, inMode: .default, dequeue: true) {
      NSApp.sendEvent(next)
    }
  }

  func settle() async throws {
    for _ in 0 ..< 5 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  private func path(_ row: Int) -> AnyObject? {
    let path = rows[row].url.path()
    var found: AnyObject?
    func visit(_ element: AnyObject) {
      if found == nil, Self.text(of: element)?.hasSuffix(path) == true {
        found = element
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        visit(child as AnyObject)
      }
    }
    visit(host)
    return found
  }

  private static func text(of element: AnyObject) -> String? {
    (element.accessibilityLabel?() ?? nil) ?? (element as? NSObject)?.value(forKey: "accessibilityValue") as? String
  }
}
