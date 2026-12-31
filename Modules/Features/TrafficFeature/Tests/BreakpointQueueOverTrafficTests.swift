import AppKit
import BreakpointQueueClient
import BreakpointQueueFeature
import ComposableArchitecture
import CustomDump
import Foundation
import LensFoundation
import ProxyEngine
import SwiftUI
import Testing
@testable import TrafficFeature

@Suite(.serialized)
@MainActor
struct BreakpointQueueOverTrafficTests {
  private struct Page: View {
    let store: StoreOf<TrafficFeature>
    @State private var draft = ""

    var body: some View {
      HStack(spacing: 0) {
        TrafficListView(
          store: store,
          hostFilter: nil,
          mutedHosts: [],
          isRecording: false,
          onStartProxy: nil,
          onClearTraffic: {
          },
        )
        TextField(text: $draft, axis: .vertical) { Text(verbatim: "Message") }
          .lineLimit(1 ... 4)
          .frame(width: 100)
      }
      .frame(width: 900, height: 400)
    }
  }

  private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool {
      true
    }
  }

  private let search: BreakpointInterception = .held("https://api.example.com/search", at: 0)
  private let orders: BreakpointInterception = .held("https://api.example.com/orders", at: 1)
  private let newer: HttpTransaction = .captured(2)
  private let older: HttpTransaction = .captured(1)
  private let core: SearchingCore = .init()
  private let engine: BreakpointEngine = .init()
  private let traffic: TrafficStore = .init()
  private let store: StoreOf<TrafficFeature>
  private let selections: LockIsolated<[UUID?]> = .init([])
  private let window: NSWindow

  init() async throws {
    _ = NSApplication.shared
    store = Store(initialState: TrafficFeature.State()) { [selections] in
      TrafficFeature()
      Reduce { state, _ in
        selections.withValue { [selected = state.queue.selectedInterceptionId] in $0.append(selected) }
        return .none
      }
    } withDependencies: { [engine] in
      $0.breakpointQueue.answer = { engine.mirrorAnswered(Set($0.map(\.id))) }
    }
    traffic.apply(TrafficMirrorBatch(
      version: 1,
      isFullSnapshot: true,
      rows: [older, newer].map(TrafficRow.init),
      removedIDs: [],
      isPaused: false,
    ))
    window = KeyWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: Page(store: store).environment(engine).environment(traffic).environment(\.coreClient, core)
    )
    store.send(.selectionChanged(newer.id))
    try await wait(for: [search, orders])
    store.send(.queue(.openRequested(orderedIds: [search.id, orders.id])))
    try await settle()
  }

  private func wait(for interceptions: [BreakpointInterception], isArmed: Bool = true) async throws {
    engine.applyMirror(BreakpointQueueSnapshot(isArmed: isArmed, interceptions: interceptions))
    try await settle()
  }

  private func settle() async throws {
    for _ in 0 ..< 5 {
      try await Task.sleep(for: .milliseconds(20))
      window.contentView?.layoutSubtreeIfNeeded()
    }
  }

  private func pressDown() async throws {
    try window.sendEvent(#require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [.function, .numericPad],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "\u{F701}",
      charactersIgnoringModifiers: "\u{F701}",
      isARepeat: false,
      keyCode: 125,
    )))
    try await settle()
  }

  @Test(arguments: [true, false])
  func `what the search hides is never selected`(isAnswered: Bool) async throws {
    store.send(.queue(.binding(.set(\.searchText, "orders"))))
    try await settle()
    #expect(store.queue.selectedInterceptionId == orders.id)
    selections.setValue([])

    if isAnswered {
      let answer = BreakpointAnswer(id: orders.id, kind: .resumeUnchanged)
      store.send(.queue(.answered([answer], activeIds: [search.id, orders.id], visibleIds: [orders.id])))
      try await settle()
    } else {
      try await wait(for: [search])
    }

    #expect(engine.activeInterceptions == [search])
    #expect(store.queue.isPresented)
    #expect(!selections.value.isEmpty)
    #expect(selections.value.allSatisfy { $0 == nil })

    store.send(.queue(.binding(.set(\.searchText, ""))))
    try await settle()
    #expect(store.queue.selectedInterceptionId == search.id)
  }

  @Test
  func `closed, the queue gives the list the keyboard`() async throws {
    try await pressDown()
    #expect(store.queue.selectedInterceptionId == orders.id)
    #expect(store.selectedTransactionId == newer.id)

    store.send(.queue(.dismissed))
    try await settle()
    try await pressDown()
    #expect(store.selectedTransactionId == older.id)
  }

  @Test
  func `closed and opened again at once, the queue has the keyboard`() async throws {
    store.send(.queue(.dismissed))
    store.send(.queue(.showRequested(search.id, orderedIds: [search.id, orders.id])))
    try await settle()

    try await pressDown()
    #expect(store.queue.selectedInterceptionId == orders.id)
    #expect(store.selectedTransactionId == newer.id)
  }

  @Test(arguments: [true, false])
  func `a message being written keeps the keyboard as the queue closes`(byHand: Bool) async throws {
    func field(in view: NSView) -> NSTextField? {
      if let field = view as? NSTextField, field.placeholderString == "Message" {
        return field
      }
      return view.subviews.lazy.compactMap(field).first
    }
    try window.makeFirstResponder(#require(window.contentView.flatMap(field)))
    let editor = try #require(window.firstResponder as? NSTextView)

    if byHand {
      store.send(.queue(.dismissed))
      try await settle()
    } else {
      try await wait(for: [])
    }

    #expect(!store.queue.isPresented)
    #expect(window.firstResponder === editor)
  }

  @Test
  func `turned off in the queue's header, breakpoints leave what waits, and are turned on there again`() async throws {
    try await press("Turn Off Breakpoints")
    expectNoDifference(core.armedStates, [false])
    expectNoDifference(engine.activeInterceptions, [search, orders])

    try await wait(for: [search, orders], isArmed: false)
    #expect(store.queue.isPresented)
    #expect(store.queue.selectedInterceptionId == search.id)

    try await press("Turn On Breakpoints")
    expectNoDifference(core.armedStates, [false, true])
    expectNoDifference(engine.activeInterceptions, [search, orders])
  }

  private func press(_ button: String) async throws {
    let element = try await element(whoseLabelHas: button)
    #expect(element.accessibilityPerformPress?() == true)
    try await settle()
  }

  @Test
  func `a row of the queue is selected on the press, and letting go adds nothing`() async throws {
    window.setFrameOrigin(CGPoint(x: -20000, y: -34000))
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    let row = try await place(ofRowWith: "/orders")
    #expect(store.queue.selectedInterceptionId == search.id)

    try await send(.leftMouseDown, at: row)
    #expect(store.queue.selectedInterceptionId == orders.id)
    try await send(.leftMouseUp, at: row)
    #expect(store.queue.selectedInterceptionId == orders.id)
    #expect(store.selectedTransactionId == newer.id)
  }

  private func place(ofRowWith path: String) async throws -> CGPoint {
    let row = try await element(whoseLabelHas: path)
    let frame = try window.convertFromScreen(#require(row.accessibilityFrame?()))
    return CGPoint(x: frame.midX, y: frame.midY)
  }

  private func element(whoseLabelHas text: String) async throws -> AnyObject {
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    try await settle()
    func find(in element: AnyObject) -> AnyObject? {
      if (element.accessibilityLabel?() ?? nil)?.contains(text) == true {
        return element
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        if let found = find(in: child as AnyObject) {
          return found
        }
      }
      return nil
    }
    return try #require(window.contentView.flatMap(find))
  }

  private func send(_ type: NSEvent.EventType, at place: CGPoint) async throws {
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
    try await settle()
  }
}

extension BreakpointInterception {
  static func held(_ url: String, at seconds: TimeInterval) -> Self {
    Self(
      id: UUID(),
      transactionId: UUID(),
      createdAt: Date(timeIntervalSinceReferenceDate: seconds),
      phase: .request,
      matchedRule: BreakpointRule(name: "Pause"),
      method: "GET",
      url: url,
      headers: [],
      body: nil,
      statusCode: nil,
      statusMessage: nil,
      requestHeaders: nil,
      requestBody: nil,
    )
  }
}

extension HttpTransaction {
  @MainActor
  fileprivate static func captured(_ number: Int) -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: number,
      startTime: Date(timeIntervalSinceReferenceDate: TimeInterval(number)),
      method: "GET",
      url: URL(string: "https://api.example.com/\(number)")!,
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
  }
}
