import AppKit
import Carbon.HIToolbox
import Observation
import ProxyEngine
import SwiftUI
import TabStripUI
import Testing
@testable import TransactionDetailUI

@MainActor
struct AppliedRulesButtonTests {
  @Test
  func `one rule is listed before it opens, and a double-click on it opens it once`() async throws {
    let page = HostedPage()
    try page.press("Rules Applied", in: page.window)
    let list = try #require(await page.list())
    #expect(page.record.opened.isEmpty)

    let rows = try #require(list.contentView)
    let row = try #require(AccessibilityTree.elements(.button, in: rows).first?.accessibilityFrame?())
    let place = CGPoint(x: row.midX, y: row.midY)
    #expect(page.window.frame.contains(place))
    let first = ProcessInfo.processInfo.systemUptime
    try page.click(at: place, in: list, time: first)
    #expect(page.record.opened == [page.rule.ruleID])

    try page.click(at: place, in: page.window, time: first + NSEvent.doubleClickInterval / 2)
    #expect(page.record.clicks == 0)
    #expect(page.record.opened == [page.rule.ruleID])

    try await page.wait { !list.isVisible }
    #expect(!list.isVisible)

    try page.click(at: place, in: page.window, time: first + NSEvent.doubleClickInterval * 2)
    #expect(page.record.clicks == 1)
  }

  @Test
  func `switching a rule in the list leaves the list open, and the keyboard focus in the page`() async throws {
    let page = HostedPage()
    try await page.wait { page.record.focus == [true] }
    try page.press("Rules Applied", in: page.window)
    let list = try #require(await page.list())

    try page.window.send(key: kVK_DownArrow)
    try page.window.send(key: kVK_Space)
    #expect(!page.record.isRuleOn)
    try await Task.sleep(for: .milliseconds(300))
    #expect(list.isVisible)

    try page.window.send(key: kVK_Space)
    #expect(page.record.isRuleOn)
    #expect(page.record.opened.isEmpty)
    #expect(page.record.focus == [true])
  }

  @Test
  func `a second Return on a rule doesn't open it again`() async throws {
    let page = HostedPage()
    try page.press("Rules Applied", in: page.window)
    _ = try #require(await page.list())

    for key in [kVK_DownArrow, kVK_Return, kVK_Return] {
      try page.window.send(key: key)
    }
    #expect(page.record.opened == [page.rule.ruleID])
  }

  @Test
  func `a dialog that shows while the list is open gets the keys, and the list closes`() async throws {
    let page = HostedPage()
    try await page.wait { page.record.focus == [true] }
    try page.press("Rules Applied", in: page.window)
    let list = try #require(await page.list())
    try page.window.send(key: kVK_DownArrow)

    page.window.makeFirstResponder(page.addField())
    try page.window.send(key: kVK_Return)
    #expect(page.record.opened.isEmpty)

    try await page.wait { !list.isVisible }
    #expect(!list.isVisible)
  }

  @Test
  func `a list opened from a field has the keys until another field takes the caret`() async throws {
    let page = HostedPage()
    try await page.wait { page.record.focus == [true] }
    let search = page.addField()
    page.window.makeFirstResponder(search)
    try page.press("Rules Applied", in: page.window)
    let list = try #require(await page.list())

    page.window.makeFirstResponder(search)
    try await Task.sleep(for: .milliseconds(300))
    #expect(list.isVisible)
    try page.window.send(key: kVK_DownArrow)

    page.window.makeFirstResponder(page.addField())
    try page.window.send(key: kVK_Return)
    #expect(page.record.opened.isEmpty)
    try await page.wait { !list.isVisible }
    #expect(!list.isVisible)
  }

  @Test
  func `the list closes when something covers the page`() async throws {
    let page = HostedPage()
    try page.press("Rules Applied", in: page.window)
    let list = try #require(await page.list())

    page.record.isCovered = true
    try await page.wait { !list.isVisible }
    #expect(!list.isVisible)

    page.record.isCovered = false
    try await Task.sleep(for: .milliseconds(300))
    #expect(page.window.childWindows?.contains { $0.isVisible } != true)
  }

  @Test
  func `Esc closes the list alone, and the keyboard focus never leaves the page`() async throws {
    let page = HostedPage()
    try await page.wait { page.record.focus == [true] }
    try page.window.sendEvent(page.window.keyDown(kVK_DownArrow))
    #expect(page.record.arrows == 1)

    try page.press("Rules Applied", in: page.window)
    let list = try #require(await page.list())
    try page.window.send(key: kVK_DownArrow)
    try page.window.send(key: kVK_Escape)
    try await page.wait { !list.isVisible }
    #expect(!list.isVisible)
    #expect(page.record.opened.isEmpty)

    #expect(page.record.focus == [true])
    try page.window.sendEvent(page.window.keyDown(kVK_DownArrow))
    #expect(page.record.arrows == 2)
    #expect(page.record.tab == "Response")
  }
}

@MainActor
private final class HostedPage {
  @MainActor
  @Observable
  final class Record {
    var opened: [UUID] = []
    var clicks = 0
    var focus: [Bool] = []
    var arrows = 0
    var isRuleOn = true
    var isCovered = false
    var tab = "Response"
  }

  private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool {
      true
    }

    override var canBecomeKey: Bool {
      true
    }
  }

  private struct Content: View {
    let rule: AppliedRule
    @Bindable var record: Record
    @FocusState private var isFocused: Bool

    var body: some View {
      if record.opened.isEmpty {
        VStack {
          HStack {
            LensTabStrip(items: ["Response", "Timeline"], selection: $record.tab, title: \.self)
            AppliedRulesButton(rules: [rule])
          }
          Color.white
            .focusable()
            .focused($isFocused)
            .onKeyPress(.downArrow) { arrowPressed() }
            .onAppear { isFocused = true }
            .onChange(of: isFocused) { record.focus.append(isFocused) }
        }
        .disabled(record.isCovered)
        .environment(\.ruleLinks, RuleLinks(
          places: { ids in Dictionary(uniqueKeysWithValues: ids.map { ($0, .activeSpace) }) },
          open: { record.opened.append($0) },
          ruleSwitch: { _ in RuleLinks.Switch(isOn: Bindable(record).isRuleOn) },
        ))
      } else {
        Button { record.clicks += 1 } label: { Color.white.contentShape(Rectangle()) }
          .buttonStyle(.plain)
      }
    }

    private func arrowPressed() -> KeyPress.Result {
      record.arrows += 1
      return .handled
    }
  }

  let rule: AppliedRule = .init(ruleID: UUID(1), ruleName: "Mock orders", kind: .mapLocal, phase: .response)
  let record: Record = .init()
  let window: NSWindow

  init() {
    _ = NSApplication.shared
    window = KeyWindow(
      contentRect: CGRect(x: 100, y: 100, width: 700, height: 500),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Content(rule: rule, record: record))
    window.orderFrontRegardless()
  }

  isolated deinit {
    window.close()
  }

  func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 200 where !isDone() {
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  func list() async throws -> NSWindow? {
    var list: NSWindow? {
      window.childWindows?.first { $0.isVisible && $0.className.contains("Popover") }
    }
    try await wait { list != nil }
    try await Task.sleep(for: .milliseconds(50))
    return list
  }

  func addField() -> NSTextField {
    let field = NSTextField(frame: CGRect(x: 20, y: 20, width: 120, height: 24))
    window.contentView?.superview?.addSubview(field)
    return field
  }

  func press(_ label: String, in window: NSWindow) throws {
    let view = try #require(window.contentView)
    let index = try #require(AccessibilityTree.labels(.button, in: view).firstIndex(of: label))
    #expect(AccessibilityTree.elements(.button, in: view)[index].accessibilityPerformPress?() == true)
  }

  func click(at place: CGPoint, in window: NSWindow, time: TimeInterval) throws {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      try NSApp.postEvent(#require(NSEvent.mouseEvent(
        with: type,
        location: window.convertPoint(fromScreen: place),
        modifierFlags: [],
        timestamp: time,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: type == .leftMouseDown ? 1 : 0,
      )), atStart: true)
      try NSApp.sendEvent(#require(NSApp.nextEvent(matching: .any, until: .now + 1, inMode: .default, dequeue: true)))
    }
  }
}
