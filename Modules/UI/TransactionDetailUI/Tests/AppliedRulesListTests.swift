import AppKit
import Carbon.HIToolbox
import Observation
import ProxyEngine
import SwiftUI
import Testing
@testable import TransactionDetailUI

@MainActor
struct AppliedRulesListTests {
  private let deleted: AppliedRule = .init(ruleID: UUID(1), ruleName: "Old mock", kind: .mapLocal, phase: .request)
  private let header: AppliedRule = .init(ruleID: UUID(2), ruleName: "Debug header", kind: .rewrite, phase: .request)
  private let mock: AppliedRule = .init(ruleID: UUID(3), ruleName: "Mock orders", kind: .mapLocal, phase: .response)

  @Test
  func `a rule is a button that opens it, and a deleted one is text`() throws {
    let list = HostedList([deleted, header, mock], places: [UUID(1): .deleted, UUID(2): .activeSpace, UUID(3): .activeSpace])

    #expect(list.labels(.button) == ["Debug header, Rewrite, Request", "Mock orders, Map Local, Response"])
    #expect(list.labels(.staticText).contains("Old mock, Map Local, Request, Deleted"))

    let last = try #require(list.elements(.button).last)
    #expect(last.accessibilityPerformPress?() == true)
    #expect(list.opened == [UUID(3)])
  }

  @Test
  func `without the app's links no rule is a button`() {
    let list = HostedList([header, mock], places: nil)
    #expect(list.labels(.button).isEmpty)
    #expect(list.labels(.staticText).contains("Mock orders, Map Local, Response"))
  }

  @Test
  func `a rule that is here has its switch, which opens nothing; a deleted or another Space's has none`() {
    let list = HostedList(
      [deleted, header, mock],
      places: [UUID(1): .deleted, UUID(2): .otherSpace, UUID(3): .activeSpace],
      switches: [UUID(1): true, UUID(2): true, UUID(3): true],
    )
    #expect(list.toggles.allSatisfy { $0.label == "Enable Mock orders" })

    #expect(list.toggles.contains { $0.element.accessibilityPerformPress?() == true })
    AccessibilityTree.settle(list.host)
    #expect(list.switches.isOn == [UUID(1): true, UUID(2): true, UUID(3): false])
    #expect(list.opened.isEmpty)
    #expect(list.labels(.button) == ["Mock orders, Map Local, Response"])
  }

  @Test
  func `Space presses the switch of the row the arrows are on`() throws {
    let list = HostedList(
      [header, mock],
      places: [UUID(2): .activeSpace, UUID(3): .activeSpace],
      switches: [UUID(2): true, UUID(3): false],
    )

    try list.press(kVK_Space)
    #expect(list.switches.isOn == [UUID(2): true, UUID(3): false])

    try list.press(kVK_DownArrow)
    try list.press(kVK_Space)
    #expect(list.switches.isOn == [UUID(2): false, UUID(3): false])

    try list.press(kVK_DownArrow)
    try list.press(kVK_Space)
    try list.press(kVK_Space, isRepeat: true)
    #expect(list.switches.isOn == [UUID(2): false, UUID(3): true])
    #expect(list.opened.isEmpty)

    try list.press(kVK_Return)
    #expect(list.opened == [UUID(3)])
  }

  @Test
  func `a rule that acted twice has one switch in two rows`() throws {
    let request = AppliedRule(ruleID: UUID(3), ruleName: "Mock orders", kind: .mapLocal, phase: .request)
    let list = HostedList([request, mock], places: [UUID(3): .activeSpace], switches: [UUID(3): true])
    let rows = list.elements(.button).compactMap { $0.accessibilityFrame?() }
    #expect(rows.count == 2)
    #expect(rows.allSatisfy { row in
      list.toggles.contains { (row.minY ... row.maxY).contains($0.frame.midY) }
    })

    try list.press(kVK_DownArrow)
    try list.press(kVK_Space)
    #expect(list.switches.isOn == [UUID(3): false])
    try list.press(kVK_DownArrow)
    try list.press(kVK_Space)
    #expect(list.switches.isOn == [UUID(3): true])
  }

  @Test
  func `a switch that can't be pressed takes no Space, and its rule still opens`() throws {
    let list = HostedList([mock], places: [UUID(3): .activeSpace], switches: [UUID(3): true], blockedReason: "Read only")

    try list.press(kVK_DownArrow)
    try list.press(kVK_Space)
    #expect(list.switches.isOn == [UUID(3): true])
    #expect(list.opened.isEmpty)

    try list.press(kVK_Return)
    #expect(list.opened == [UUID(3)])
  }

  @Test
  func `the arrows step over a deleted rule and Return opens the one they are on`() throws {
    let list = HostedList(
      [header, deleted, mock],
      places: [UUID(1): .deleted, UUID(2): .activeSpace, UUID(3): .activeSpace],
    )

    try list.press(kVK_Return)
    #expect(list.opened.isEmpty)

    try list.press(kVK_DownArrow)
    try list.press(kVK_Return)
    #expect(list.opened == [UUID(2)])

    try list.press(kVK_DownArrow)
    try list.press(kVK_Return)
    #expect(list.opened == [UUID(2), UUID(3)])
  }

  @Test
  func `the list keeps the keys once it opened a rule, whatever takes the keyboard`() async throws {
    let page = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    page.isReleasedWhenClosed = false
    defer { page.close() }
    let fields = (0 ..< 2).map { _ in NSTextField(frame: CGRect(x: 0, y: 0, width: 80, height: 24)) }
    for field in fields {
      page.contentView?.addSubview(field)
    }
    page.makeFirstResponder(fields[0])
    let list = HostedList([mock], places: [UUID(3): .activeSpace], over: page)
    try await Task.sleep(for: .milliseconds(50))

    try list.press(kVK_DownArrow)
    try list.press(kVK_Return)
    page.makeFirstResponder(fields[1])
    try list.press(kVK_Return)
    #expect(list.opened == [UUID(3), UUID(3)])
  }

  @Test
  func `keys that come faster than the list is drawn all count`() throws {
    let list = HostedList(
      [header, deleted, mock],
      places: [UUID(1): .deleted, UUID(2): .activeSpace, UUID(3): .activeSpace],
    )
    for key in [kVK_DownArrow, kVK_DownArrow, kVK_Return] {
      try list.window.send(key: key)
    }
    #expect(list.opened == [UUID(3)])
  }

  @Test
  func `the list scrolls with the arrows`() throws {
    let rules = (1 ... 40).map { AppliedRule(ruleID: UUID($0), ruleName: "Mock \($0)", kind: .mapLocal, phase: .request) }
    let list = HostedList(rules, places: Dictionary(uniqueKeysWithValues: rules.map { ($0.ruleID, .activeSpace) }))
    #expect(!list.shows("Mock 40, Map Local, Request"))

    try list.press(kVK_UpArrow)
    #expect(list.shows("Mock 40, Map Local, Request"))
    try list.press(kVK_UpArrow)
    try list.press(kVK_Return)
    #expect(list.opened == [UUID(39)])
  }

  @Test
  func `a long name takes no more than the list's width`() {
    let long = AppliedRule(
      ruleID: UUID(4),
      ruleName: String(repeating: "GET api.example.com/v1/orders ", count: 12),
      kind: .mapLocal,
      phase: .response,
    )
    let places: [UUID: RuleLinks.Place] = [UUID(3): .activeSpace, UUID(4): .activeSpace]
    #expect(HostedList([mock], places: places).size.width == AppliedRulesList.minWidth)
    #expect(HostedList([mock, long], places: places).size.width == AppliedRulesList.maxWidth)
  }

  @Test
  func `a long name gives way to the switch`() throws {
    let long = AppliedRule(
      ruleID: UUID(4),
      ruleName: String(repeating: "GET api.example.com/v1/orders ", count: 12),
      kind: .mapLocal,
      phase: .response,
    )
    let list = HostedList(
      [mock, long],
      places: [UUID(3): .activeSpace, UUID(4): .activeSpace],
      switches: [UUID(3): true, UUID(4): true],
    )
    #expect(list.size.width == AppliedRulesList.maxWidth)

    let names = list.elements(.button).compactMap { $0.accessibilityFrame?() }
    let toggles = list.toggles.map(\.frame)
    let nameEnd = try #require(names.map(\.maxX).max())
    let toggleStart = try #require(toggles.map(\.minX).min())
    #expect(nameEnd <= toggleStart)
    #expect(toggles.allSatisfy { list.host.bounds.contains(list.window.convertFromScreen($0)) })
  }

  @Test
  func `many rules scroll instead of growing past the screen`() {
    let places: [UUID: RuleLinks.Place] = [UUID(3): .activeSpace]
    let one = HostedList([mock], places: places).size.height
    let three = HostedList([mock, mock, mock], places: places).size.height
    #expect(three > one)
    #expect(three < AppliedRulesList.maxHeight)
    #expect(HostedList(Array(repeating: mock, count: 40), places: places).size.height == AppliedRulesList.maxHeight)
  }
}

@MainActor
private final class HostedList {
  let window: NSWindow
  let host: NSHostingView<AppliedRulesList>
  let switches: Switches
  private let record: Record = .init()

  private final class Record {
    var opened: [UUID] = []
  }

  @MainActor
  @Observable
  final class Switches {
    var isOn: [UUID: Bool]

    init(isOn: [UUID: Bool]) {
      self.isOn = isOn
    }

    subscript(isRuleOn id: UUID) -> Bool {
      get { isOn[id] ?? false }
      set { isOn[id] = newValue }
    }
  }

  var opened: [UUID] {
    record.opened
  }

  var size: CGSize {
    host.fittingSize
  }

  init(
    _ rules: [AppliedRule],
    places: [UUID: RuleLinks.Place]?,
    switches isOn: [UUID: Bool] = [:],
    blockedReason: String? = nil,
    over page: NSWindow? = nil,
  ) {
    _ = NSApplication.shared
    let switches = Switches(isOn: isOn)
    self.switches = switches
    let links = places.map { places in
      RuleLinks(
        places: { _ in places },
        open: { _ in },
        ruleSwitch: { id in
          guard switches.isOn[id] != nil else { return nil }
          return RuleLinks.Switch(isOn: Bindable(switches)[isRuleOn: id], blockedReason: blockedReason)
        },
      )
    }
    host = NSHostingView(rootView: AppliedRulesList(rules: rules, ruleLinks: links) { [record] in record.opened.append($0) })
    window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 360, height: 240),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    page?.addChildWindow(window, ordered: .above)
    window.contentView = host
    window.setContentSize(host.fittingSize)
    window.orderFrontRegardless()
    AccessibilityTree.settle(host)
  }

  isolated deinit {
    window.close()
  }

  func press(_ keyCode: Int, isRepeat: Bool = false) throws {
    try window.send(key: keyCode, isRepeat: isRepeat)
    AccessibilityTree.settle(host)
  }

  func shows(_ label: String) -> Bool {
    guard
      let index = labels(.button).firstIndex(of: label),
      let frame = elements(.button)[index].accessibilityFrame?()
    else { return false }
    return host.bounds.contains(window.convertFromScreen(frame))
  }

  var toggles: [(label: String, element: AnyObject, frame: CGRect)] {
    AccessibilityTree.elements(nil, in: host).compactMap { element in
      guard
        let label = element.accessibilityLabel?() ?? nil, label.hasPrefix("Enable "),
        let frame = element.accessibilityFrame?()
      else { return nil }
      return (label, element, frame)
    }
  }

  func labels(_ role: NSAccessibility.Role) -> [String] {
    AccessibilityTree.labels(role, in: host)
  }

  func elements(_ role: NSAccessibility.Role) -> [AnyObject] {
    AccessibilityTree.elements(role, in: host)
  }
}

extension NSWindow {
  func send(key code: Int, isRepeat: Bool = false) throws {
    try NSApp.postEvent(keyDown(code, isRepeat: isRepeat), atStart: true)
    try NSApp.sendEvent(#require(NSApp.nextEvent(matching: .keyDown, until: .now + 1, inMode: .default, dequeue: true)))
  }

  func keyDown(_ code: Int, isRepeat: Bool = false) throws -> NSEvent {
    let characters =
      switch code {
      case kVK_UpArrow: String(UnicodeScalar(NSUpArrowFunctionKey)!)
      case kVK_DownArrow: String(UnicodeScalar(NSDownArrowFunctionKey)!)
      case kVK_Escape: "\u{1b}"
      case kVK_Space: " "
      default: "\r"
      }
    return try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: isRepeat,
      keyCode: UInt16(code),
    ))
  }
}
