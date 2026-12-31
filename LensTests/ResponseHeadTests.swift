import AppKit
import ComposableArchitecture
import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import RequestSenderClient
import RequestWindowFeature
import SpaceAccessClient
import SQLiteData
import SwiftUI
import Testing
@testable import Lens

@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct ResponseHeadTests {
  @Test
  func `a response has one row over it, and no numbers that Timeline has`() async throws {
    let card = try await ResponseCard(answers: [.response(200)])
    #expect(card.shows("200"))
    #expect(card.shows("No rules matched"))
    #expect(card.element("requestWindowShowInTraffic") != nil)
    #expect(!card.shows("TTFB"))
    #expect(!card.shows("Body + headers"))
    #expect(card.element("requestHistory") == nil)
    #expect(card.element("requestCompare") == nil)
  }

  @Test
  func `earlier sends are in reach while the next one is on its way, and after it failed`() async throws {
    let card = try await ResponseCard(answers: [.response(200), .failure("The proxy closed."), .silence])
    try await card.sendAgain()
    try await card.wait { card.shows("The proxy closed.") }
    #expect(card.shows("The proxy closed."))
    #expect(card.value(of: "requestHistory") == "#2 · Failed · No Environment")
    #expect(card.element("requestCompare") == nil)
    #expect(card.element("requestWindowShowInTraffic") == nil)

    card.tab.send(.editor(.sendButtonTapped))
    try await card.wait { card.value(of: "requestHistory")?.hasPrefix("#3") == true }
    #expect(card.value(of: "requestHistory") == "#3 · Sending… · No Environment")
    #expect(card.shows("Sending…"))

    let first = try #require(card.tab.history.entries.first)
    card.tab.send(.history(.inspect(first.id)))
    try await card.wait { card.shows("Viewing a previous send.") }
    #expect(card.shows("Viewing a previous send."))
    #expect(card.shows("200"))
    #expect(!card.shows("Sending…"))
  }

  @Test
  func `a send that failed on its way to the server says why, as Traffic does`() async throws {
    let card = try await ResponseCard(answers: [.response(200), .failedRow(.connectionRefused)])
    try await card.sendAgain()
    try await card.wait { card.shows("The server refused the connection.") }
    #expect(card.shows("The server refused the connection."))
    #expect(card.element("requestWindowShowInTraffic") != nil)
  }

  @Test
  func `a comparison has the two sends in its head and goes back to the response`() async throws {
    let card = try await ResponseCard(answers: [.response(200), .response(201)])
    try await card.sendAgain()
    try await card.wait { card.element("requestCompare") != nil }
    try card.press("requestCompare")
    try await card.wait { card.element("requestComparison-1-2") != nil }
    #expect(card.element("requestComparison-1-2") != nil)
    #expect(card.element("requestHistory") == nil)
    #expect(card.label(of: "requestCompare") == "Show Response")

    try card.press("requestCompare")
    try await card.wait { card.element("requestHistory") != nil }
    #expect(card.label(of: "requestCompare") == "Compare")
    #expect(card.shows("201"))
  }

  @Test(arguments: [340, 464, 700] as [CGFloat])
  func `every control is in the card however narrow it is`(width: CGFloat) async throws {
    let card = try await ResponseCard(answers: [.response(200), .response(201)], width: width)
    try await card.sendAgain()
    try await card.wait { card.element("requestCompare") != nil }
    let controls = ["requestHistory", "requestCompare", "requestResponseMore", "requestCloseResponse"]
    let frames = try controls.map { try card.frame(of: $0) }
    #expect(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= width })
    for (left, right) in zip(frames, frames.dropFirst()) {
      #expect(left.maxX <= right.minX)
    }
    #expect(Set(frames.map { $0.midY.rounded() }).count == 1)
  }

  @Test
  func `sending again opens the next response on the section that was read`() async throws {
    let card = try await ResponseCard(answers: [.response(200), .response(201)])
    try await card.wait { card.has("Headers") }
    try card.press(label: "Headers")
    try await card.wait { card.isSelected("Headers") }
    #expect(card.isSelected("Headers"))
    try await card.sendAgain()
    try await card.wait { card.shows("201") }
    #expect(card.shows("201"))
    #expect(card.isSelected("Headers"))
  }

  @Test
  func `a saved value says where it went and leads to the rule that saved it`() async throws {
    let card = try await ResponseCard(answers: [.response(200)], savesToken: true)
    try await card.wait { card.element("requestWindowCapture") != nil }
    try card.press("requestWindowCapture")
    try await card.wait { card.tab.editor.selectedSection == .captures }
    #expect(card.tab.editor.selectedSection == .captures)
  }

  @Test
  func `the history says of each send how it went`() throws {
    let row = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    row.statusCode = 200
    row.completionTime = row.startTime.addingTimeInterval(0.014)
    func text(
      _ change: (inout RequestEditor.LastSend) -> Void = { _ in },
      row: HttpTransaction?,
      isSending: Bool = false,
    ) -> String {
      var send = RequestEditor.LastSend(transactionID: UUID(1))
      change(&send)
      return SendOutcome(send, row: row, isSending: isSending).text
    }
    expectNoDifference(
      [
        text(row: row),
        text({ $0.failure = "No route" }, row: nil),
        text({ $0.cancellation = .init(after: 3, hasResponse: false) }, row: row),
        text({ $0.cancellation = .init(after: 3, hasResponse: true) }, row: row),
        text(row: nil, isSending: true),
        text(row: nil),
      ],
      ["200 · 14 ms", "Failed", "Cancelled", "200 · Cancelled", "Sending…", "Unavailable"],
    )
  }
}

@MainActor
private final class ResponseCard {
  enum Answer {
    case response(Int)
    case failure(String)
    case failedRow(FailureReason)
    case silence
  }

  private let store: StoreOf<RequestWindowFeature>
  private let window: NSWindow
  private let host: NSView
  private let appState: AppState = .init(systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled))

  init(answers: [Answer], width: CGFloat = 700, savesToken: Bool = false) async throws {
    let database = try LensDatabase.makeTemporary()
    let traffic = appState.trafficMirror
    let waiting = LockIsolated(answers)
    store = Store(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.defaultDatabase = database
      $0.spaceAccess = .personal
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = Date(timeIntervalSince1970: 0)
      $0.requestSender.response = { _ in
        CapturedResponse(
          statusCode: 200,
          headers: [OrderedRequestHeader(name: "Content-Type", value: "application/json")],
          body: Data(#"{"token":"abc"}"#.utf8),
        )
      }
      $0.requestSender.send = { request, _, id in
        let answer = waiting.withValue { $0.isEmpty ? Answer.silence : $0.removeFirst() }
        switch answer {
        case let .response(code):
          await Self.record(request, as: id, in: traffic)
          traffic.recordResponse(
            transactionId: id,
            statusCode: code,
            statusMessage: "",
            headers: [("Content-Type", "application/json")],
            body: Data(#"{"token":"abc"}"#.utf8),
          )
          return nil

        case let .failure(reason): return reason

        case let .failedRow(reason):
          await Self.record(request, as: id, in: traffic)
          traffic.recordFailure(transactionId: id, reason: reason)
          return "The connection closed before the whole response came."

        case .silence:
          try? await Task.sleep(for: .seconds(600))
          return nil
        }
      }
    }
    store.send(.open(RepeatableRequest(
      id: UUID(1),
      source: .new,
      name: "Get user",
      method: "GET",
      urlString: "https://example.com/me",
      captures: savesToken
        ? [VariableCapture(id: UUID(2), variable: "token", kind: .jsonPath, expression: "$.token")]
        : [],
    )))
    host = NSHostingView(rootView: Card(store: store)
      .frame(width: width, height: 600)
      .frame(width: 800, height: 600, alignment: .topLeading)
      .environment(appState)
      .environment(appState.trafficMirror)
      .environment(appState.breakpointMirror))
    window = NSWindow(
      contentRect: CGRect(x: -20000, y: -36000, width: 800, height: 600),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    try await sendAgain()
    try await wait { element("requestWindowShowInTraffic") != nil || element("requestResponseMore") != nil }
  }

  isolated deinit {
    window.close()
  }

  private struct Card: View {
    let store: StoreOf<RequestWindowFeature>

    var body: some View {
      if
        let tab = store.scope(\.tabs, action: \.tabs).first, let lastSend = tab.editor.lastSend {
        RequestWindowResponseView(lastSend: lastSend, requestTab: tab)
          .environment(\.showSaveFromResponse) { tab.send(.editor(.binding(.set(\.selectedSection, .captures)))) }
          .environment(\.closeResponseDock) {
          }
      }
    }
  }

  private static func record(_ request: RepeatableRequest, as id: UUID, in traffic: TrafficStore) async {
    guard let url = URL(string: request.urlString) else { return }
    traffic.recordNewRequest(
      id: id,
      method: request.method,
      url: url,
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    while await traffic.transaction(byId: id) == nil {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  var tab: StoreOf<RequestTab> {
    Array(store.scope(\.tabs, action: \.tabs))[0]
  }

  func sendAgain() async throws {
    let count = tab.history.entries.count
    tab.send(.editor(.sendButtonTapped))
    try await wait { tab.history.entries.count > count && !tab.editor.isSending }
  }

  func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 500 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
      host.layoutSubtreeIfNeeded()
    }
  }

  func press(_ identifier: String) throws {
    let button = try #require(element(identifier), "No \(identifier)")
    #expect(button.accessibilityPerformPress?() == true)
  }

  func press(label: String) throws {
    let button = try #require(elements.first { ($0.accessibilityLabel?() ?? nil) == label }, "No \(label)")
    #expect(button.accessibilityPerformPress?() == true)
  }

  func element(_ identifier: String) -> AnyObject? {
    elements.first { $0.accessibilityIdentifier?() == identifier }
  }

  func label(of identifier: String) -> String? {
    element(identifier).flatMap { $0.accessibilityLabel?() ?? nil }
  }

  func value(of identifier: String) -> String? {
    element(identifier).flatMap(value)
  }

  func has(_ label: String) -> Bool {
    elements.contains { ($0.accessibilityLabel?() ?? nil) == label }
  }

  func isSelected(_ label: String) -> Bool {
    elements.contains { ($0.accessibilityLabel?() ?? nil) == label && $0.isAccessibilitySelected?() == true }
  }

  func shows(_ text: String) -> Bool {
    elements.contains { [value(of: $0), $0.accessibilityLabel?() ?? nil].contains(text) }
  }

  func frame(of identifier: String) throws -> CGRect {
    let found = try #require(element(identifier), "No \(identifier)")
    return try #require(found.accessibilityFrame?()).offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
  }

  private func value(of element: AnyObject) -> String? {
    ["accessibilityValue", "accessibilityValueDescription"].lazy
      .filter { element.responds(to: NSSelectorFromString($0)) }
      .compactMap { (element as? NSObject)?.value(forKey: $0) as? String }
      .first { !$0.isEmpty }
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
