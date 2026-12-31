import AlertUI
import AppKit
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import SwiftUI
import Testing
import ToastUI
import TransactionDetailUI
@testable import TrafficFeature

@MainActor
struct RuleSheetViewTests {
  private static let foldedWhen = "When, GET, api.example.test/orders?page=1, This request only"

  @Test(arguments: [RuleTree.Kind.breakpoint, .mapLocal, .rewrite])
  func `Create Rule closes with Cancel and saves, and has no chevron to close it with`(kind: RuleTree.Kind) async throws {
    let sheet = HostedSheet(kind)
    try await sheet.hosted.wait { sheet.hosted.labels(.button).contains("Save Rule") }
    let buttons = sheet.hosted.labels(.button)
    #expect(buttons.contains("Save Rule"))
    #expect(buttons.contains("Cancel"))
    #expect(!buttons.contains("Close rule"))
  }

  @Test
  func `in the name field Esc closes the sheet and Return saves the rule once`() async throws {
    let closed = HostedSheet(.mapLocal)
    try await closed.hosted.focus("Rule name")
    try closed.hosted.press(.escape)
    try await closed.hosted.wait { closed.closes > 0 }
    #expect(closed.closes == 1)
    #expect(closed.saves == 0)

    let saved = HostedSheet(.mapLocal)
    try await saved.hosted.focus("Rule name")
    try saved.hosted.press(.enter)
    try saved.hosted.press(.enter)
    try await saved.hosted.wait { saved.closes > 0 }
    #expect(saved.closes == 1)
    #expect(saved.saves == 1)
  }

  @Test
  func `Esc asks before it drops changes, and a second Esc goes on editing`() async throws {
    let sheet = HostedSheet(.mapLocal)
    try await sheet.hosted.focus("Rule name")
    try sheet.hosted.press(.x)
    try await sheet.hosted.wait { sheet.hosted.labels(.staticText).contains("Unsaved changes") }

    try sheet.hosted.press(.escape)
    try await sheet.hosted.wait { sheet.hosted.showsDialog }
    #expect(sheet.hosted.showsDialog)

    try sheet.hosted.press(.escape)
    try await sheet.hosted.wait { !sheet.hosted.showsDialog }
    #expect(!sheet.hosted.showsDialog)
    #expect(sheet.closes == 0)
    #expect(sheet.hosted.labels(.staticText).contains("Unsaved changes"))
  }

  @Test(arguments: [RuleTree.Kind.breakpoint, .mapLocal])
  func `a save that fails brings its message into view, each time`(kind: RuleTree.Kind) async throws {
    let message = "Could not save this rule. Your changes are still here; try again."
    let sheet = HostedSheet(kind, saves: false)
    try await sheet.hosted.press(Self.foldedWhen)
    try await sheet.hosted.focus("Rule name")
    try sheet.hosted.press(.x)
    try await sheet.hosted.wait { sheet.hosted.labels(.staticText).contains("Unsaved changes") }

    try sheet.hosted.press(.escape)
    try await sheet.hosted.wait { sheet.hosted.showsDialog }
    try sheet.hosted.press(.enter)
    try await sheet.hosted.wait { sheet.hosted.shows(message) && !sheet.hosted.showsDialog }
    try await Task.sleep(for: .milliseconds(500))
    #expect(sheet.hosted.shows(message))
    #expect(sheet.saves == 1)

    try sheet.hosted.scrollToTop()
    if kind == .mapLocal {
      try await sheet.hosted.wait { !sheet.hosted.shows(message) }
      #expect(!sheet.hosted.shows(message))
    }
    try await sheet.hosted.press("Save Rule")
    try await sheet.hosted.wait { sheet.saves == 2 && sheet.hosted.shows(message) }
    #expect(sheet.hosted.shows(message))
    #expect(sheet.saves == 2)
    #expect(sheet.closes == 0)
  }

  @Test(arguments: [
    (RuleTree.Kind.breakpoint, "Create Breakpoint Rule"),
    (.mapLocal, "Create Map Local Rule"),
    (.rewrite, "Create Rewrite Rule"),
  ])
  func `the title and Save Rule stay in view while the rest scrolls`(kind: RuleTree.Kind, title: String) async throws {
    let sheet = HostedSheet(kind)
    try await sheet.hosted.press(Self.foldedWhen)
    try await sheet.hosted.wait { sheet.hosted.frame(of: "URL pattern") != nil }
    try await Task.sleep(for: .milliseconds(500))
    let titleFrame = try #require(sheet.hosted.frame(of: title))
    let whenFrame = try #require(sheet.hosted.frame(of: Self.foldedWhen))

    try sheet.hosted.scrollToEnd()
    if kind == .mapLocal {
      try await sheet.hosted.wait { sheet.hosted.frame(of: Self.foldedWhen) != whenFrame }
      #expect(sheet.hosted.frame(of: Self.foldedWhen) != whenFrame)
    }
    #expect(sheet.hosted.frame(of: title) == titleFrame)
    #expect(sheet.hosted.shows(title))
    #expect(sheet.hosted.shows("Cancel"))
    #expect(sheet.hosted.shows("Save Rule"))
  }

  @Test
  func `a Map Local rule's response is in view as the sheet opens`() async throws {
    let sheet = HostedSheet(.mapLocal)
    try await sheet.hosted.wait { sheet.hosted.shows("Response status") && sheet.hosted.visibleBodyHeight >= 200 }
    #expect(sheet.hosted.shows("Response status"))
    #expect(sheet.hosted.shows("Content type"))
    #expect(sheet.hosted.visibleBodyHeight >= 200)
  }

  @Test(arguments: [RuleTree.Kind.breakpoint, .mapLocal, .rewrite])
  func `When is a line until it is opened, or until ⌘S finds its pattern in the way`(kind: RuleTree.Kind) async throws {
    let sheet = HostedSheet(kind)
    try await sheet.hosted.wait { sheet.hosted.labels(.button).contains(Self.foldedWhen) }
    #expect(sheet.hosted.labels(.button).contains(Self.foldedWhen))
    #expect(sheet.hosted.frame(of: "URL pattern") == nil)

    try await sheet.hosted.press(Self.foldedWhen)
    try await sheet.hosted.focus("URL pattern")
    try sheet.hosted.replaceText(with: "[")
    try await sheet.hosted.press("When, GET, [")
    try await sheet.hosted.wait { sheet.hosted.frame(of: "URL pattern") == nil }
    #expect(sheet.hosted.frame(of: "URL pattern") == nil)

    try sheet.hosted.pressWithCommand(.s)
    try await sheet.hosted.wait { sheet.hosted.isEditing("URL pattern") }
    #expect(sheet.hosted.isEditing("URL pattern"))
    #expect(sheet.saves == 0)
  }

  @Test(arguments: [RuleTree.Kind.breakpoint, .mapLocal, .rewrite])
  func `the sheet counts the requests the rule matches, and checks an address as it is typed`(
    kind: RuleTree.Kind
  ) async throws {
    let traffic = TrafficStore()
    for page in 1 ... 2 {
      try traffic.recordNewRequest(
        id: UUID(),
        method: "GET",
        url: #require(URL(string: "https://api.example.test/orders?page=\(page)")),
        host: "api.example.test",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: .now,
      )
    }
    let sheet = HostedSheet(kind, traffic: traffic)
    try await sheet.hosted.press(Self.foldedWhen)
    try await sheet.hosted.press("Matching requests, 1")

    try await sheet.hosted.wait { sheet.hosted.frame(of: "Matches") != nil }
    #expect(sheet.hosted.frame(of: "Matches") != nil)
    #expect(sheet.hosted.value(of: "Test URL") == "https://api.example.test/orders?page=1")

    try await sheet.hosted.focus("Test URL")
    try sheet.hosted.replaceText(with: "https://api.example.test/orders?page=2")
    try await sheet.hosted.wait { sheet.hosted.frame(of: "Does Not Match") != nil }
    #expect(sheet.hosted.frame(of: "Does Not Match") != nil)

    try sheet.hosted.press(.enter)
    try await Task.sleep(for: .milliseconds(200))
    #expect(sheet.saves == 0)
    #expect(sheet.closes == 0)
  }

  @Test
  func `the requests a rule matches are counted while other traffic keeps coming`() async throws {
    let traffic = TrafficStore()
    let record = { @MainActor (url: String) in
      try traffic.recordNewRequest(
        id: UUID(),
        method: "GET",
        url: #require(URL(string: url)),
        host: "api.example.test",
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: .now,
      )
    }
    try record("https://api.example.test/orders?page=1")
    let feed = Task {
      while !Task.isCancelled {
        try record("https://api.example.test/ticker")
        try await Task.sleep(for: .milliseconds(30))
      }
    }
    defer { feed.cancel() }
    let sheet = HostedSheet(.breakpoint, traffic: traffic)
    try await sheet.hosted.press(Self.foldedWhen)
    try await sheet.hosted.press("Matching requests, 1")

    try record("https://api.example.test/orders?page=1")
    try await sheet.hosted.press("Matching requests, 2")
  }

  @Test(arguments: [
    (RuleTree.Kind.mapLocal, "Map Local rule added", "Show"),
    (.breakpoint, "Breakpoint added. Breakpoints are off", "Turn On"),
  ])
  func `saving closes the sheet and says which rule was added`(
    kind: RuleTree.Kind,
    message: String,
    action: String,
  ) async throws {
    let sheet = HostedSheet(kind)
    try await sheet.hosted.press("Save Rule")
    try await sheet.hosted.wait { sheet.closes > 0 }

    #expect(sheet.saves == 1)
    #expect(sheet.closes == 1)
    #expect(sheet.armed.isEmpty)
    let toast = try #require(ToastCenter.shared.queue.toasts.last { $0.message == message })
    #expect(toast.kind == .success)
    #expect(toast.actionTitle == action)
    ToastCenter.shared.dismiss(toast.id)
  }

  @Test
  func `a new Map Local rule says which rule went off for it, or which one answers first`() async throws {
    let wentOff = HostedSheet(.mapLocal, switchedOff: [UUID(): "Orders, before"])
    try await wentOff.hosted.press("Save Rule")
    try await wentOff.hosted.wait { wentOff.closes > 0 }
    let first = try #require(shownToast("Map Local rule added. “Orders, before” is off now"))
    #expect(first.actionTitle == "Show")
    ToastCenter.shared.dismiss(first.id)

    let ahead = MapLocalRule(name: "Every order", matchPattern: "*/orders*", responseSource: .inlineBody)
    let behind = HostedSheet(.mapLocal, ahead: ahead)
    try await behind.hosted.press("Save Rule")
    try await behind.hosted.wait { behind.closes > 0 }
    #expect(behind.asked == ["GET api.example.test/orders?page=1"])
    let second = try #require(shownToast("Map Local rule added. “Every order” answers first"))
    #expect(second.actionTitle == "Show")
    ToastCenter.shared.dismiss(second.id)
  }

  @Test
  func `the rule that answered the request opens in the same sheet, which says that it was saved`() async throws {
    var mock = MapLocalRule(replaying: HostedSheet.transaction())
    mock.name = "Orders mock"
    let sheet = HostedSheet(editing: mock)
    try await sheet.hosted.wait { sheet.hosted.labels(.staticText).contains("Edit Map Local Rule") }
    #expect(sheet.hosted.labels(.staticText).contains("Edit Map Local Rule"))
    #expect(sheet.hosted.labels(.button).contains("Cancel"))

    try await sheet.hosted.press("Save Rule")
    try await sheet.hosted.wait { sheet.closes > 0 }
    #expect(sheet.saves == 1)
    #expect(sheet.asked == ["GET api.example.test/orders?page=1"])
    let toast = try #require(shownToast("Map Local rule saved"))
    #expect(toast.actionTitle == "Show")
    ToastCenter.shared.dismiss(toast.id)
  }

  @Test
  func `the switch of the rule that answered acts at once and follows it, and leaves nothing to save`() async throws {
    let sheet = HostedSheet(editing: MapLocalRule(replaying: HostedSheet.transaction()))
    #expect(sheet.isRuleOn == true)

    for isOn in [false, true] {
      try await sheet.hosted.wait {
        guard sheet.isRuleOn != isOn else { return true }
        sheet.hosted.pressSwitch("Enabled")
        return false
      }
      #expect(sheet.isRuleOn == isOn)
    }

    #expect(!sheet.hosted.labels(.staticText).contains("Unsaved changes"))
    try await sheet.hosted.press("Cancel")
    try await sheet.hosted.wait { sheet.closes > 0 }
    #expect(sheet.closes == 1)
    #expect(sheet.saves == 0)
  }

  private func shownToast(_ message: String) -> Toast? {
    ToastCenter.shared.queue.toasts.last { $0.message == message }
  }

  @Test
  func `the breakpoint sheet says breakpoints are off until they are on, whoever turns them on`() async throws {
    let sheet = HostedSheet(.breakpoint)
    let line = "Breakpoints are off"
    let toggle = "Breakpoints Armed"
    try await sheet.hosted.wait { sheet.hosted.labels(.staticText).contains(line) }
    #expect(sheet.hosted.labels(.staticText).contains(line))
    #expect(sheet.hosted.frame(of: toggle) != nil)

    sheet.engine.isArmed = true
    try await sheet.hosted.wait { !sheet.hosted.labels(.staticText).contains(line) }
    #expect(!sheet.hosted.labels(.staticText).contains(line))
    try await sheet.hosted.wait { sheet.hosted.frame(of: toggle) == nil }
    #expect(sheet.hosted.frame(of: toggle) == nil)

    sheet.engine.isArmed = false
    try await sheet.hosted.wait { sheet.hosted.labels(.staticText).contains(line) }
    #expect(sheet.hosted.labels(.staticText).contains(line))
    #expect(sheet.armed.isEmpty)
  }

  @Test
  func `a double-click on the sheet's switch turns breakpoints on, not on and off again`() async throws {
    let sheet = HostedSheet(.breakpoint)
    try await sheet.hosted.wait { sheet.hosted.frame(of: "Breakpoints Armed") != nil }
    let toggle = try #require(sheet.hosted.frame(of: "Breakpoints Armed"))
    sheet.hosted.isInFront = true
    try await sheet.hosted.wait {
      guard sheet.armed.isEmpty else { return true }
      try sheet.hosted.click(toggle, count: 1)
      try sheet.hosted.click(toggle, count: 2)
      return false
    }

    try sheet.hosted.click(toggle, count: 1)
    try await sheet.hosted.wait { sheet.hosted.frame(of: "Breakpoints Armed") == nil }
    #expect(sheet.armed == [true])
  }

  @Test
  func `Why This Rule? opens the rules that acted and the ones it checks, but not a deleted one`() async throws {
    let deleted = UUID()
    let current = BreakpointRule(id: UUID(), name: "Pause orders", matchPattern: "api.example.test/*")
    let row = HostedSheet.transaction()
    row.appliedRules = [
      AppliedRule(ruleID: deleted, ruleName: "Old mock", kind: .mapLocal, phase: .response),
      AppliedRule(ruleID: current.id, ruleName: "Pause orders", kind: .breakpoint, phase: .request),
    ]
    let sheet = HostedCheck(row, rules: [current], deleted: [deleted])
    try await sheet.hosted.wait { sheet.hosted.labels(.button).count > 1 }

    #expect(sheet.hosted.labels(.button) == [
      "Pause orders, Breakpoint, Request",
      "Pause orders, Breakpoint, api.example.test/*, Conditions match",
    ])
    #expect(sheet.hosted.labels(.staticText).contains("Old mock, Map Local, Response, Deleted"))

    try await sheet.hosted.press("Pause orders, Breakpoint, api.example.test/*, Conditions match")
    #expect(sheet.opened == [current.id])
  }

  @Test
  func `the arrows bring a rule into view however far down the list it is, and Return opens it`() async throws {
    let rules = (1 ... 300).map { BreakpointRule(id: UUID(), name: "Rule \($0)", matchPattern: "api.example.test/*") }
    let sheet = HostedCheck(HostedSheet.transaction(), rules: rules)
    let first = "Rule 1, Breakpoint, api.example.test/*, Conditions match"
    let last = "Rule 300, Breakpoint, api.example.test/*, Conditions match"
    try await sheet.hosted.wait { sheet.hosted.shows(first) }
    #expect(!sheet.hosted.shows(last))

    try sheet.hosted.press(.up)
    try await sheet.hosted.wait { sheet.hosted.shows(last) }
    #expect(sheet.hosted.shows(last))

    try sheet.hosted.press(.enter)
    try await sheet.hosted.wait { !sheet.opened.isEmpty }
    #expect(sheet.opened == [rules[299].id])
  }
}

@MainActor
private final class HostedCheck {
  @MainActor
  private final class Record {
    var opened: [UUID] = []
  }

  let hosted: Hosted
  private let record: Record

  var opened: [UUID] {
    record.opened
  }

  init(_ row: HttpTransaction, rules current: [BreakpointRule], deleted: Set<UUID> = []) {
    let record = Record()
    var rules = RulesClient()
    rules.deviceChoices = { .init() }
    rules.snapshots = {
      AsyncStream { continuation in
        continuation.yield(RulesSnapshot(breakpoints: current, isBreakpointArmed: true))
      }
    }
    let links = RuleLinks(
      places: { ids in
        Dictionary(uniqueKeysWithValues: ids.map { ($0, deleted.contains($0) ? .deleted : .activeSpace) })
      },
      open: { _ in },
    )
    hosted = Hosted(TrafficRulesView(row: row) { record.opened.append($0) }
      .environment(\.ruleEditorRules, rules)
      .environment(\.ruleLinks, links))
    self.record = record
  }
}

@MainActor
private final class HostedSheet {
  let engine: BreakpointEngine = .init()
  let hosted: Hosted
  private let record: Record

  @MainActor
  private final class Record {
    var saves = 0
    var closes = 0
    var armed: [Bool] = []
    var asked: [String] = []
    var rules: RulesSnapshot = .init()
  }

  var saves: Int {
    record.saves
  }

  var closes: Int {
    record.closes
  }

  var armed: [Bool] {
    record.armed
  }

  var isRuleOn: Bool? {
    record.rules.mapLocal.first?.isEnabled
  }

  var asked: [String] {
    record.asked
  }

  convenience init(
    _ kind: RuleTree.Kind,
    saves: Bool = true,
    switchedOff: [UUID: String] = [:],
    ahead: MapLocalRule? = nil,
    traffic: TrafficStore = .init(),
  ) {
    self.init(
      TransactionRuleDraft(kind: kind, transaction: Self.transaction(), spaceId: UUID()),
      saved: saves ? SavedRule(switchedOff: switchedOff) : nil,
      ahead: ahead,
      traffic: traffic,
    )
  }

  convenience init(editing rule: MapLocalRule) {
    self.init(
      TransactionRuleDraft(editing: rule, transaction: Self.transaction(), spaceId: UUID()),
      saved: SavedRule(),
      stored: [rule],
    )
  }

  private init(
    _ context: TransactionRuleDraft,
    saved: SavedRule?,
    stored: [MapLocalRule] = [],
    ahead: MapLocalRule? = nil,
    traffic: TrafficStore = .init(),
  ) {
    let record = Record()
    var rules = RulesClient()
    rules.deviceChoices = { .init() }
    rules.saveRule = { _, _, _ in
      record.saves += 1
      return saved
    }
    rules.mapLocalRuleAhead = { _, url, method, _ in
      record.asked.append("\(method) \(url)")
      return ahead
    }
    rules.setBreakpointsArmed = { record.armed.append($0) }
    let (snapshots, continuation) = AsyncStream.makeStream(of: RulesSnapshot.self)
    record.rules = RulesSnapshot(mapLocal: stored)
    continuation.yield(record.rules)
    rules.snapshots = { snapshots }
    rules.setRuleEnabled = { id, isEnabled, _ in
      _ = record.rules.setRuleEnabled(id, isEnabled)
      continuation.yield(record.rules)
    }
    hosted = Hosted(TransactionRuleEditor(context: context, isBreakpointArmed: engine.isArmed, rules: rules) {
      record.closes += 1
    }
    .environment(engine)
    .environment(traffic))
    self.record = record
  }

  static func transaction() -> HttpTransaction {
    let transaction = HttpTransaction(
      sequenceNumber: 0,
      method: "GET",
      url: URL(string: "https://api.example.test/orders?page=1")!,
      host: "api.example.test",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = 200
    transaction.responseHeaders = [("Content-Type", "application/json")]
    transaction.responseBody = Data(#"{"orders":[]}"#.utf8)
    return transaction
  }
}

@MainActor
private final class Hosted {
  struct Key {
    static let enter: Self = .init(characters: "\r", code: 36)
    static let escape: Self = .init(characters: "\u{1b}", code: 53)
    static let s: Self = .init(characters: "s", code: 1)
    static let up: Self = .init(characters: "\u{F700}", code: 126)
    static let x: Self = .init(characters: "x", code: 7)

    let characters: String
    let code: UInt16
  }

  private final class KeyWindow: NSWindow {
    var takesKey = true

    override var isKeyWindow: Bool {
      true
    }

    override var canBecomeKey: Bool {
      takesKey
    }
  }

  private let window: KeyWindow
  private let host: NSView

  init(_ view: some View) {
    _ = NSApplication.shared
    host = NSHostingView(rootView: view)
    window = KeyWindow(
      contentRect: CGRect(x: 0, y: 0, width: 680, height: 620),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    if let screen = NSScreen.main?.frame, NSEvent.mouseLocation.x < screen.midX {
      window.setFrameOrigin(CGPoint(x: screen.maxX - window.frame.width, y: 0))
    }
    window.contentView = host
    window.orderFrontRegardless()
  }

  isolated deinit {
    window.close()
  }

  func wait(until isDone: () throws -> Bool) async throws {
    for _ in 0 ..< 400 {
      if try isDone() {
        return
      }
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(25))
    }
  }

  func labels(_ role: NSAccessibility.Role) -> [String] {
    elements(role).compactMap(label)
  }

  func press(_ label: String) async throws {
    try await wait { labels(.button).contains(label) }
    let button = try #require(elements(.button).first { self.label($0) == label })
    #expect(button.accessibilityPerformPress?() == true)
  }

  func pressSwitch(_ label: String) {
    _ = elements(.checkBox).contains { toggle in
      let title = (toggle.accessibilityTitleUIElement?() ?? nil).map { $0 as AnyObject }
      return [self.label(toggle), title.flatMap(self.label)].contains(label) && toggle.accessibilityPerformPress?() == true
    }
  }

  func focus(_ label: String) async throws {
    try await wait {
      guard let field = frame(of: label) else { return false }
      try click(field, count: 1)
      return isEditing(in: field)
    }
  }

  func isEditing(_ label: String) -> Bool {
    frame(of: label).map(isEditing(in:)) ?? false
  }

  private func isEditing(in field: CGRect) -> Bool {
    guard let editor = window.firstResponder as? NSTextView else { return false }
    return field.intersects(editor.convert(editor.bounds, to: nil))
  }

  func press(_ key: Key) throws {
    try NSApp.postEvent(event(for: key), atStart: true)
    try NSApp.sendEvent(#require(NSApp.nextEvent(matching: .keyDown, until: .now + 1, inMode: .default, dequeue: true)))
  }

  func pressWithCommand(_ key: Key) throws {
    try NSApp.postEvent(event(for: key, with: .command), atStart: true)
    let pressed = try #require(NSApp.nextEvent(matching: .keyDown, until: .now + 1, inMode: .default, dequeue: true))
    #expect(window.performKeyEquivalent(with: pressed))
  }

  func replaceText(with text: String) throws {
    let editor = try #require(window.firstResponder as? NSTextView)
    editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
  }

  private func event(for key: Key, with modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: key.characters,
      charactersIgnoringModifiers: key.characters,
      isARepeat: false,
      keyCode: key.code,
    ))
  }

  var isInFront: Bool {
    get { !window.takesKey }
    set { window.takesKey = !newValue }
  }

  var showsDialog: Bool {
    LensDialogPresence.isPresenting(in: window)
  }

  func scrollToTop() throws {
    let page = try #require(scrollView(in: host))
    page.contentView.scroll(to: .zero)
    page.reflectScrolledClipView(page.contentView)
  }

  func scrollToEnd() throws {
    let page = try #require(scrollView(in: host))
    let content = try #require(page.documentView)
    page.contentView.scroll(to: CGPoint(x: 0, y: max(0, content.frame.height - page.contentView.bounds.height)))
    page.reflectScrolledClipView(page.contentView)
  }

  var visibleBodyHeight: CGFloat {
    guard let content = scrollView(in: host)?.documentView, let body = scrollView(in: content) else { return 0 }
    return body.visibleRect.height
  }

  private func scrollView(in view: NSView) -> NSScrollView? {
    (view as? NSScrollView) ?? view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
  }

  func frame(of label: String) -> CGRect? {
    guard let frame = elements(nil).first(where: { self.label($0) == label })?.accessibilityFrame?() else { return nil }
    return window.convertFromScreen(frame)
  }

  func value(of label: String) -> String? {
    elements(nil).first { self.label($0) == label }.flatMap(accessibilityValue(of:))
  }

  func shows(_ label: String) -> Bool {
    frame(of: label).map(host.bounds.contains) ?? false
  }

  func click(_ frame: CGRect, count: Int) throws {
    func event(_ type: NSEvent.EventType) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(
        with: type,
        location: CGPoint(x: frame.midX, y: frame.midY),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: count,
        pressure: type == .leftMouseDown ? 1 : 0,
      ))
    }
    let press = try event(.leftMouseDown)
    try NSApp.postEvent(event(.leftMouseUp), atStart: true)
    window.sendEvent(press)
    if let release = NSApp.nextEvent(matching: .leftMouseUp, until: .now, inMode: .default, dequeue: true) {
      window.sendEvent(release)
    }
  }

  private func label(_ element: AnyObject) -> String? {
    (element.accessibilityLabel?() ?? nil) ?? accessibilityValue(of: element)
  }

  private func accessibilityValue(of element: AnyObject) -> String? {
    let key = "accessibilityValue"
    guard let object = element as? NSObject, object.responds(to: NSSelectorFromString(key)) else { return nil }
    return object.value(forKey: key) as? String
  }

  private func elements(_ role: NSAccessibility.Role?) -> [AnyObject] {
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    var found = [AnyObject]()
    func visit(_ element: AnyObject) {
      if role == nil || element.accessibilityRole?() == role {
        found.append(element)
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        visit(child as AnyObject)
      }
    }
    visit(host)
    return found
  }
}
