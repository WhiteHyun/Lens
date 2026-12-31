import AppKit
import ComposableArchitecture
import CustomDump
import SwiftUI
import Testing
import WorkspaceChromeUI
@testable import ProxyEngine
@testable import TrafficFeature
@testable import TransactionDetailUI

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct DetailSectionsInDockTests {
  @Test
  func `the strips say how much each section holds`() async throws {
    let dock = try await Dock(row(1, requestHeaders: 14, responseHeaders: 3, body: "{}"))
    try expectNoDifference(
      RequestSegment.inStrip.map { try dock.value(of: "sideBySideRequestSection-\($0.id)") },
      ["", "14", "1", "Empty", ""],
    )
    try expectNoDifference(
      ["body", "headers", "cookies", "raw"].map { try dock.value(of: "sideBySideResponseSection-\($0)") },
      ["Empty", "3", "Empty", ""],
    )
    #expect(dock.element("responseVersionToggle") == nil)
  }

  @Test
  func `no section moves as the response comes in`() async throws {
    let sections = ["body", "headers", "cookies", "raw"].map { "sideBySideResponseSection-\($0)" }
    let awaited = row(1, body: "{}")
    awaited.connectionState = .requestSent
    awaited.statusCode = nil
    awaited.completionTime = nil
    awaited.responseHeaders = nil
    let dock = try await Dock(awaited)
    try expectNoDifference(sections.map { try dock.value(of: $0) }, ["", "", "", ""])
    let places = try sections.map { try dock.frame(of: $0).minX }

    dock.model.row = row(1, responseHeaders: 14, body: "{}")
    try await dock.wait { dock.element(sections[1]) != nil && (try? dock.value(of: sections[1])) == "14" }
    try expectNoDifference(sections.map { try dock.value(of: $0) }, ["Empty", "14", "Empty", ""])
    try expectNoDifference(sections.map { try dock.frame(of: $0).minX }, places)
  }

  @Test
  func `a request opens on its body, and one without a body on its parameters`() async throws {
    let dock = try await Dock(row(1, body: "{}"))
    #expect(dock.chosenSections == ["request-body", "response-body"])
    dock.model.row = row(2)
    try await dock.wait { dock.chosenSections == ["request-query", "response-body"] }
    #expect(dock.chosenSections == ["request-query", "response-body"])
  }

  @Test
  func `a changed response is the client's until its line leads to the server's, in the same section`() async throws {
    let sections = ["body", "headers", "cookies", "raw"].map { "sideBySideResponseSection-\($0)" }
    let dock = try await Dock(changed(1))
    try expectNoDifference(sections.map { try dock.value(of: $0) }, ["", "1", "Empty", ""])
    expectNoDifference(dock.label(of: "responseVersionToggle"), "Show Original")
    try dock.press("sideBySideResponseSection-headers")
    try await dock.wait { dock.chosenSections == ["request-query", "response-headers"] }

    try dock.press("responseVersionToggle")
    try await dock.wait { dock.label(of: "responseVersionToggle") == "Show Modified" }
    try expectNoDifference(sections.map { try dock.value(of: $0) }, ["Empty", "3", "Empty", ""])
    expectNoDifference(dock.chosenSections, ["request-query", "response-headers"])

    dock.model.row = row(2)
    try await dock.wait { dock.element("responseVersionToggle") == nil }
    #expect(dock.element("responseVersionToggle") == nil)
    dock.model.row = changed(3)
    try await dock.wait { dock.element("responseVersionToggle") != nil }
    expectNoDifference(dock.label(of: "responseVersionToggle"), "Show Modified")

    try dock.press("responseVersionToggle")
    try await dock.wait { dock.label(of: "responseVersionToggle") == "Show Original" }
    try expectNoDifference(dock.value(of: sections[1]), "1")
  }

  @Test
  func `the duration, the size and the rules are at the end of the tabs' line`() async throws {
    let finished = changed(1)
    let dock = try await Dock(finished)
    let numbers = try #require(DetailNumbers(finished))
    try expectNoDifference(
      dock.value(of: "transactionNumbers"),
      ([numbers.duration] + numbers.details).joined(separator: ", "),
    )
    expectNoDifference(dock.label(of: "transactionNumbers"), "Duration and size")

    let line = ["transactionNumbers", "transactionAppliedRules", "transactionSideBySide"]
    let places = try [dock.frame(label: "Timeline")] + line.map { try dock.frame(of: $0) }
    for (place, next) in zip(places, places.dropFirst()) {
      #expect(place.maxX < next.minX)
      #expect(abs(place.midY - next.midY) <= 1)
    }

    let awaited = changed(2)
    awaited.completionTime = nil
    dock.model.row = awaited
    try await dock.wait { dock.element("transactionNumbers") == nil }
    #expect(dock.element("transactionNumbers") == nil)
    try expectNoDifference(
      [dock.frame(label: "Timeline")] + line.dropFirst().map { try dock.frame(of: $0) },
      [places[0], places[2], places[3]],
    )
  }

  @Test
  func `chosen sections are still there after another tab, another row and a closed dock`() async throws {
    let dock = try await Dock(row(1, body: "{}"))
    let chosen = ["request-headers", "response-cookies"]
    try dock.press("sideBySideRequestSection-headers")
    try dock.press("sideBySideResponseSection-cookies")
    try await dock.wait { dock.chosenSections == chosen }
    #expect(dock.chosenSections == chosen)

    try dock.press(label: "Timeline")
    try await dock.wait { dock.chosenSections.isEmpty }
    #expect(dock.chosenSections.isEmpty)
    try dock.press(label: "Request and Response")
    try await dock.wait { dock.chosenSections == chosen }
    #expect(dock.chosenSections == chosen)

    dock.model.isOpen = false
    try await dock.wait { dock.chosenSections.isEmpty }
    #expect(dock.chosenSections.isEmpty)
    dock.model.row = row(2)
    dock.model.isOpen = true
    try await dock.wait { dock.chosenSections == chosen }
    #expect(dock.chosenSections == chosen)
  }

  @Test
  func `Raw is given up with its row, also while Timeline is open`() async throws {
    let first = row(1)
    let dock = try await Dock(first)
    try dock.press("sideBySideResponseSection-raw")
    try await dock.wait { dock.chosenSections == ["request-query", "response-raw"] }
    #expect(dock.chosenSections == ["request-query", "response-raw"])

    try dock.press(label: "Timeline")
    try await dock.wait { dock.chosenSections.isEmpty }
    dock.model.row = row(2)
    try await dock.settle()
    dock.model.row = first
    try await dock.settle()
    try dock.press(label: "Request and Response")
    try await dock.wait { !dock.chosenSections.isEmpty }
    #expect(dock.chosenSections == ["request-query", "response-body"])
  }

  @Test
  func `a WebSocket opens on its messages until another tab is chosen on one`() async throws {
    let dock = try await Dock(row(1, body: "{}"))
    try dock.press(label: "Timeline")
    try await dock.wait { dock.chosenTab == "Timeline" }
    try dock.press(label: "Request and Response")
    try await dock.wait { dock.chosenTab == "Request and Response" }
    dock.model.row = webSocket(2)
    try await dock.wait { dock.chosenTab == "Messages (1)" }
    #expect(dock.chosenTab == "Messages (1)")

    try dock.press(label: "Request and Response")
    try await dock.wait { dock.chosenTab == "Request and Response" }
    dock.model.row = webSocket(3)
    try await dock.settle()
    try await dock.settle()
    #expect(dock.chosenTab == "Request and Response")

    try dock.press(label: "Messages (1)")
    try await dock.wait { dock.chosenTab == "Messages (1)" }
    dock.model.row = row(4, body: "{}")
    try await dock.wait { dock.chosenTab == "Request and Response" }
    #expect(dock.chosenTab == "Request and Response")
    dock.model.row = webSocket(5)
    try await dock.wait { dock.chosenTab == "Messages (1)" }
    #expect(dock.chosenTab == "Messages (1)")
  }

  @Test
  func `the tabs stand at the same height for a short path and a long one, wide and narrow`() async throws {
    let short = row(1, body: "{}")
    let long = row(2, body: "{}", query: String(repeating: "&filter=in-progress", count: 20))
    long.statusCode = 500
    long.statusMessage = "Internal Server Error"
    let dock = try await Dock(short)
    let top = try dock.top(label: "Timeline")
    for width in [CGFloat(1100), 834, 604] {
      dock.model.width = width
      for row in [short, long] {
        dock.model.row = row
        try await dock.settle()
        try await dock.settle()
        #expect(try abs(dock.top(label: "Timeline") - top) < 0.5, "\(row.url.path) at \(width)")
      }
    }
    try expectNoDifference(dock.value(of: "transactionStatus"), "500 Internal Server Error")
  }

  @Test(arguments: [CGFloat(604), 834])
  func `the close button is in the dock, whatever the server's words`(width: CGFloat) async throws {
    let row = row(1, body: "{}")
    row.statusCode = 431
    row.statusMessage = width < 800
      ? "Request Header Fields Too Large"
      : String(repeating: "The upstream service is not ready yet. ", count: 4)
    let dock = try await Dock(row, width: width)
    try await dock.settle()
    try await dock.settle()
    let close = try dock.frame(label: "Close request details")
    #expect(close.maxX <= width)
    #expect(try dock.frame(of: "transactionStatus").maxX <= close.minX)
  }

  private func row(
    _ number: Int,
    requestHeaders: Int = 2,
    responseHeaders: Int = 2,
    body: String? = nil,
    query: String = "",
  ) -> HttpTransaction {
    let row = HttpTransaction(
      sequenceNumber: number,
      method: body == nil ? "GET" : "POST",
      url: URL(string: "https://api.example.test/users/\(number)?page=1\(query)")!,
      host: "api.example.test",
      requestHeaders: (0 ..< requestHeaders).map { ("X-Request-\($0)", "\($0)") },
      requestBody: body.map { Data($0.utf8) },
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    row.statusCode = 200
    row.completionTime = row.startTime
    row.responseHeaders = (0 ..< responseHeaders).map { ("X-Response-\($0)", "\($0)") }
    return row
  }

  private func changed(_ number: Int) -> HttpTransaction {
    let row = row(number, responseHeaders: 3)
    row.completionTime = row.startTime.addingTimeInterval(0.2)
    row.responseSize = 12400
    row.modifiedResponse = ModifiedResponse(
      statusCode: 500,
      statusMessage: nil,
      headers: [("X-Response-0", "changed")],
      body: Data("{}".utf8),
    )
    row.noteAppliedRule(AppliedRule(ruleID: UUID(), ruleName: "Fail users", kind: .rewrite, phase: .response))
    return row
  }

  private func webSocket(_ number: Int) -> HttpTransaction {
    let row = row(number)
    row.statusCode = 101
    row.connectionState = .webSocket
    row.isWebSocket = true
    row.webSocketMessages = [WebSocketMessage(direction: .sent, opcode: .text, payload: Data("hello".utf8))]
    row.webSocketMessageCount = 1
    return row
  }
}

@MainActor
private final class Dock {
  @MainActor
  @Observable
  final class Model {
    var row: HttpTransaction
    var isOpen = true
    var width: CGFloat

    init(row: HttpTransaction, width: CGFloat) {
      self.row = row
      self.width = width
    }
  }

  private struct Page: View {
    let model: Model
    let store: StoreOf<TrafficFeature>

    var body: some View {
      TrafficDockPanel(
        store: store,
        detail: model.isOpen ? .transaction(model.row) : nil,
        spaceTint: .clear,
        onClose: {
        },
      ) {
        Color.clear
      }
      .environment(\._accessibilityReduceMotion, true)
      .frame(width: model.width, height: 700)
      .frame(width: 1100, height: 700, alignment: .topLeading)
    }
  }

  let model: Model
  private let store: StoreOf<TrafficFeature> = .init(initialState: TrafficFeature.State()) { TrafficFeature() }
  private let window: NSWindow
  private let host: NSView

  init(_ row: HttpTransaction, width: CGFloat = 1100) async throws {
    _ = NSApplication.shared
    model = Model(row: row, width: width)
    host = NSHostingView(rootView: Page(model: model, store: store)
      .environment(TrafficStore())
      .environment(BreakpointEngine())
      .environment(PageKeyboard()))
    window = NSWindow(
      contentRect: CGRect(x: -20000, y: -24000, width: 1100, height: 700),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    try await wait { !chosenSections.isEmpty }
  }

  isolated deinit {
    window.close()
  }

  var chosenSections: [String] {
    elements.compactMap { element in
      guard
        element.isAccessibilitySelected?() == true, let identifier = element.accessibilityIdentifier?(),
        identifier.hasPrefix("sideBySide"), identifier.contains("Section-")
      else { return nil }
      return identifier.dropFirst("sideBySide".count).replacing("Section", with: "").lowercased()
    }
  }

  var chosenTab: String? {
    let tabs = ["Request and Response", "Messages (1)", "Timeline"]
    return elements
      .filter { $0.isAccessibilitySelected?() == true }
      .compactMap { $0.accessibilityLabel?() ?? nil }
      .first { tabs.contains($0) }
  }

  func value(of identifier: String) throws -> String {
    let tab = try #require(element(identifier), "No \(identifier)")
    let value = ["accessibilityValue", "accessibilityValueDescription"].lazy
      .compactMap { (tab as? NSObject)?.value(forKey: $0) as? String }
      .first
    return value ?? ""
  }

  func label(of identifier: String) -> String? {
    element(identifier).flatMap { $0.accessibilityLabel?() ?? nil }
  }

  func element(_ identifier: String) -> AnyObject? {
    elements.first { $0.accessibilityIdentifier?() == identifier }
  }

  func press(_ identifier: String) throws {
    let button = try #require(element(identifier), "No \(identifier)")
    #expect(button.accessibilityPerformPress?() == true)
  }

  func press(label: String) throws {
    let button = try #require(elements.first {
      $0.accessibilityRole?() == .button && ($0.accessibilityLabel?() ?? nil) == label
    }, "No \(label)")
    #expect(button.accessibilityPerformPress?() == true)
  }

  func top(label: String) throws -> CGFloat {
    try window.frame.height - frame(label: label).maxY
  }

  func frame(label: String) throws -> CGRect {
    try frame(#require(elements.first {
      $0.accessibilityRole?() == .button && ($0.accessibilityLabel?() ?? nil) == label
    }, "No \(label)"))
  }

  func frame(of identifier: String) throws -> CGRect {
    try frame(#require(element(identifier), "No \(identifier)"))
  }

  private func frame(_ element: AnyObject) throws -> CGRect {
    try #require(element.accessibilityFrame?()).offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(60))
    host.layoutSubtreeIfNeeded()
  }

  func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 150 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
      host.layoutSubtreeIfNeeded()
    }
  }

  private var elements: [AnyObject] {
    var found = [AnyObject]()
    func visit(_ element: AnyObject) {
      found.append(element)
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        visit(child as AnyObject)
      }
    }
    visit(host)
    return found
  }
}
