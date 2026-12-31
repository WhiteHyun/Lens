import AppKit
import LensFoundation
import SwiftUI
import Testing
import ToastUI
@testable import TransactionDetailUI

@MainActor
@Suite(.serialized)
struct KVRowViewTests {
  private let long: String = .init(repeating: "a value that is longer than its line, ", count: 12)

  @Test
  func `the menu copies the value, the name and both, before it saves a variable`() throws {
    let table = Table(KVRow(id: 0, key: "X-Trace", value: "7f3a"))
    defer { table.close() }

    let menu = try #require(table.menu())
    #expect(menu.items.prefix(5).map(\.title) == [
      "Copy Value",
      "Copy Name",
      "Copy as “name: value”",
      "",
      "Save as Variable…",
    ])
    #expect(try table.copied(by: "Copy Value", in: menu) == "7f3a")
    #expect(try table.copied(by: "Copy Name", in: menu) == "X-Trace")
    #expect(try table.copied(by: "Copy as “name: value”", in: menu) == "X-Trace: 7f3a")
  }

  @Test
  func `a row without a value has only its name to copy`() throws {
    let table = Table(KVRow(id: 0, key: "X-Empty", value: ""))
    defer { table.close() }
    #expect(try #require(table.menu()).items.map(\.title) == ["Copy Name"])
  }

  @Test
  func `a form's row copies what a query's does, decoded, and saves no variable`() async throws {
    let form = try #require(FormBody(Data("full+name=Ann%20Lee".utf8)))
    let table = try Table(#require(form.rows.first), inForm: true)
    defer { table.close() }

    let menu = try #require(try await table.waitForMenu())
    #expect(menu.items.map(\.title) == ["Copy Value", "Copy Name", "Copy as “name: value”"])
    #expect(try table.copied(by: "Copy Value", in: menu) == "Ann Lee")
    #expect(try table.copied(by: "Copy Name", in: menu) == "full name")
    #expect(try table.copied(by: "Copy as “name: value”", in: menu) == "full name: Ann Lee")
  }

  @Test
  func `a masked value is copied, and neither shown, read out nor put in the toast`() throws {
    let table = Table(KVRow(id: 0, key: "Authorization", value: "Bearer s3cr3t-value", isSensitive: true))
    defer { table.close() }

    let menu = try #require(table.menu())
    #expect(try table.copied(by: "Copy Value", in: menu) == "Bearer s3cr3t-value")
    #expect(try table.copied(by: "Copy as “name: value”", in: menu) == "Authorization: Bearer s3cr3t-value")

    let messages = ToastCenter.shared.queue.toasts.map(\.message)
    #expect(messages.contains { $0.contains("Authorization") })
    #expect(!messages.contains { $0.contains("s3cr3t") })
    let read = table.read()
    #expect(read.contains { $0.contains("Authorization") }, "\(read)")
    #expect(read.contains { $0.contains("Hidden") }, "\(read)")
    #expect(!read.contains { $0.contains("s3cr3t") }, "\(read)")
  }

  @Test
  func `a click on the name opens a value that is cut off, and the next one closes it`() async throws {
    let table = Table(KVRow(id: 0, key: "X-Long", value: long))
    defer { table.close() }
    let line = try await table.settledHeight()

    try await table.waitForSomethingToOpen()
    try await table.clickName()
    try await table.wait { $0 > line * 3 }
    try await table.clickName()
    try await table.wait { $0 == line }
  }

  @Test
  func `a value that fits has nothing to open`() async throws {
    let table = Table(KVRow(id: 0, key: "X-Short", value: "7f3a"))
    defer { table.close() }
    let line = try await table.settledHeight()

    try await table.clickName()
    #expect(try await table.settledHeight() == line)
  }

  @Test
  func `the click that brings Lens to the front opens a value and unmasks none`() async throws {
    let table = Table(KVRow(id: 0, key: "X-Long", value: long))
    defer { table.close() }
    try await table.waitForSomethingToOpen()

    table.show(KVRow(id: 0, key: "Cookie", value: long, isSensitive: true))
    _ = try await table.settledHeight()
    #expect(!table.takesActivatingClick())
  }

  @Test
  func `another request's row starts closed, and opens by its own value`() async throws {
    let table = Table(KVRow(id: 0, key: "X-Trace", value: "7f3a"))
    defer { table.close() }
    let line = try await table.settledHeight()

    table.show(KVRow(id: 0, key: "X-Trace", value: long))
    #expect(try await table.settledHeight() == line)
    try await table.waitForSomethingToOpen()
    try await table.clickName()
    try await table.wait { $0 > line * 3 }

    table.show(KVRow(id: 0, key: "X-Trace", value: long + "and more"))
    try await table.wait { $0 == line }
    table.show(KVRow(id: 0, key: "X-Trace", value: "7f3a"))
    #expect(try await table.settledHeight() == line)
    try await table.clickName()
    #expect(try await table.settledHeight() == line)
  }

  @Test
  func `a click shows a masked value whole, and the next one hides it`() async throws {
    let table = Table(KVRow(id: 0, key: "Cookie", value: long, isSensitive: true))
    defer { table.close() }
    let line = try await table.settledHeight()

    try await table.clickName()
    try await table.wait { $0 > line * 3 }
    #expect(table.read().contains { $0.contains(long) }, "\(table.read())")
    try await table.clickName()
    try await table.wait { $0 == line }
    #expect(!table.read().contains { $0.contains("a value that") }, "\(table.read())")
  }
}

private final class KeyWindow: NSWindow {
  override var isKeyWindow: Bool {
    true
  }
}

@MainActor
private final class Table {
  @Observable
  final class Model {
    var row: KVRow
    var transactionID: UUID = .init()
    let isInForm: Bool
    @ObservationIgnored var height: CGFloat = 0

    init(row: KVRow, isInForm: Bool) {
      self.row = row
      self.isInForm = isInForm
    }
  }

  private let model: Model
  private let window: NSWindow
  private let host: NSView

  init(_ row: KVRow, inForm isInForm: Bool = false) {
    model = Model(row: row, isInForm: isInForm)
    host = NSHostingView(rootView: Content(model: model))
    window = KeyWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    host.layoutSubtreeIfNeeded()
  }

  func close() {
    window.close()
  }

  func show(_ row: KVRow) {
    model.row = row
    model.transactionID = UUID()
  }

  private var height: CGFloat {
    host.layoutSubtreeIfNeeded()
    return model.height
  }

  func settledHeight() async throws -> CGFloat {
    var last = height
    var turns = 0
    while turns < 5 {
      try await Task.sleep(for: .milliseconds(20))
      turns = height == last ? turns + 1 : 0
      last = height
    }
    return last
  }

  func wait(until isTrue: (CGFloat) -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 250 {
      if isTrue(height) {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("height \(height)", sourceLocation: sourceLocation)
  }

  func waitForSomethingToOpen(sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 250 {
      host.layoutSubtreeIfNeeded()
      if takesActivatingClick() {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("nothing to open", sourceLocation: sourceLocation)
  }

  private var name: NSPoint {
    NSPoint(x: 40, y: 400 - 15)
  }

  func clickName() async throws {
    arrive(over: host)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      for _ in 0 ..< 3 {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
      }
      event(type).map(window.sendEvent)
    }
    host.layoutSubtreeIfNeeded()
  }

  func takesActivatingClick() -> Bool {
    host.hitTest(name)?.acceptsFirstMouse(for: event(.leftMouseDown)) == true
  }

  private func arrive(over view: NSView) {
    for area in view.trackingAreas {
      let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
      guard view.convert(rect, to: nil).contains(name), let owner = area.owner as? NSResponder else { continue }
      if area.options.contains(.mouseEnteredAndExited) {
        entered(area).map(owner.mouseEntered)
      }
      if area.options.contains(.mouseMoved) {
        event(.mouseMoved).map(owner.mouseMoved)
      }
    }
    for subview in view.subviews {
      arrive(over: subview)
    }
  }

  private func entered(_ area: NSTrackingArea) -> NSEvent? {
    NSEvent.enterExitEvent(
      with: .mouseEntered,
      location: name,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()),
      userData: nil,
    )
  }

  func menu() -> NSMenu? {
    let click = event(.rightMouseDown)
    route(click, in: host)
    return click.flatMap { host.hitTest(name)?.menu(for: $0) }
  }

  func waitForMenu() async throws -> NSMenu? {
    for _ in 0 ..< 250 {
      host.layoutSubtreeIfNeeded()
      if let menu = menu() {
        return menu
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    return nil
  }

  private func event(_ type: NSEvent.EventType) -> NSEvent? {
    NSEvent.mouseEvent(
      with: type,
      location: name,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    )
  }

  private func route(_ event: NSEvent?, in view: NSView) {
    (view as? SecondaryClickMenuView)?.routedEvent = { event }
    for subview in view.subviews {
      route(event, in: subview)
    }
  }

  func copied(by title: String, in menu: NSMenu) throws -> String? {
    let item = try #require(menu.items.first { $0.title == title })
    let pasteboard = NSPasteboard.withUniqueName()
    let general = TransactionCopyService.pasteboard
    TransactionCopyService.pasteboard = pasteboard
    defer {
      TransactionCopyService.pasteboard = general
      pasteboard.releaseGlobally()
    }
    _ = try #require(item.target).perform(#require(item.action))
    return pasteboard.string(forType: .string)
  }

  func read() -> [String] {
    var found = [String]()
    func visit(_ element: AnyObject) {
      for key in Self.spoken where element.responds?(to: NSSelectorFromString(key)) == true {
        if let said = (element as? NSObject)?.value(forKey: key) {
          found.append((said as? NSAttributedString)?.string ?? String(describing: said))
        }
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        visit(child as AnyObject)
      }
    }
    _ = AccessibilityTree.elements(.staticText, in: host)
    visit(host)
    return found
  }

  private static let spoken = [
    "accessibilityLabel",
    "accessibilityValue",
    "accessibilityValueDescription",
    "accessibilityTitle",
    "accessibilityHelp",
  ]

  private struct Content: View {
    let model: Model

    var body: some View {
      Group {
        if model.isInForm {
          FormRows(rows: [model.row], transactionID: model.transactionID)
        } else {
          ScrollView {
            KVTable(rows: [model.row], transactionID: model.transactionID, variableKind: .requestHeader)
              .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.height = $0 }
          }
        }
      }
      .environment(\.saveAsVariable, SaveAsVariableAction { _ in })
      .environment(\._accessibilityReduceMotion, true)
      .frame(width: 600, height: 400, alignment: .top)
    }
  }
}
