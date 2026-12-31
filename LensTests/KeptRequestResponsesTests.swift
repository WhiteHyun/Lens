import AppKit
import ComposableArchitecture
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
@testable import TransactionDetailUI

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct KeptRequestResponsesTests {
  @Test
  func `a response is as it was left when its request is looked at again`() async throws {
    let page = try await ResponsesPage(answers: [.json(items: 400), .json(items: 300)])
    let body = try #require(page.body)
    page.openFindBar(in: body)
    let holder = page.window.firstResponder
    #expect(holder !== body)
    try #require(page.folding).toggleFold(at: 2)
    let folded = body.string
    #expect(folded.contains("←"))
    page.scroll(body, to: "\"id\" : 250")
    let place = page.offset(of: body)
    #expect(place > 1000)
    let selected = (body.string as NSString).range(of: "\"id\" : 251")
    body.setSelectedRange(selected)
    #expect(page.window.firstResponder === holder)

    try await page.show(1)
    let other = try #require(page.body)
    #expect(other !== body)
    #expect(!page.isFindBarVisible(in: other))
    #expect(page.offset(of: other) < 1)

    try await page.show(0)
    #expect(page.body === body)
    #expect(body.string == folded)
    #expect(page.offset(of: body) == place)
    #expect(body.selectedRange() == selected)
    #expect(page.isFindBarVisible(in: body))
    try await page.until("the keyboard is back") { page.window.firstResponder === holder }
  }

  @Test
  func `a response of more than 5 MB is kept as a place only`() async throws {
    let page = try await ResponsesPage(answers: [.text(lines: 52000), .json(items: 3)])
    let body = try #require(page.body)
    page.scroll(body, to: "line 26000 ")
    let line = page.firstLine(of: body)
    #expect(line.hasPrefix("line 259"))

    try await page.show(1)
    try await page.until("its viewer is gone") { page.bodies.count == 1 }

    try await page.show(0)
    let again = try #require(page.body)
    #expect(again !== body)
    #expect(page.firstLine(of: again) == line)
  }

  @Test
  func `find looks in the response of the request in view only`() async throws {
    let page = try await ResponsesPage(answers: [.json(items: 4), .json(items: 3)])
    let first = try #require(page.body)
    try await page.show(1)
    let second = try #require(page.body)
    #expect(page.finder.canFind)

    page.finder.find()
    try await page.until("the find bar is open") { page.isFindBarVisible(in: second) }
    #expect(!page.isFindBarVisible(in: first))
    try await page.until("there is a match to go to") { page.finder.canStep }

    page.open("A request that was never sent")
    try await page.until("there is no response to look in") { !page.finder.canFind && !page.finder.canStep }

    try await page.show(1)
    try await page.until("the response can be looked in again") { page.finder.canFind && page.finder.canStep }
    #expect(page.isFindBarVisible(in: second))
  }
}

@MainActor
private final class ResponsesPage {
  enum Answer {
    case json(items: Int)
    case text(lines: Int)

    var type: String {
      switch self {
      case .json: "application/json"
      case .text: "text/plain"
      }
    }

    var body: String {
      switch self {
      case let .json(items):
        let items = (0 ..< items).map { #"{"id":\#($0),"price":\#($0 * 3),"tags":["a","b"]}"# }
        return #"{"items":[\#(items.joined(separator: ","))]}"#

      case let .text(lines):
        return (0 ..< lines).map { "line \($0) " + String(repeating: "x", count: 90) }.joined(separator: "\n")
      }
    }
  }

  let store: StoreOf<RequestWindowFeature>
  let window: FrontWindow
  let finder: BodyFinder = .init()
  private let appState: AppState = .init(systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled))

  init(answers: [Answer]) async throws {
    let database = try LensDatabase.makeTemporary()
    let traffic = appState.trafficMirror
    store = Store(initialState: RequestWindowFeature.State()) {
      RequestWindowFeature(tabbed: true)
    } withDependencies: {
      $0.defaultDatabase = database
      $0.spaceAccess = .personal
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.date.now = Date(timeIntervalSince1970: 0)
      $0.requestSender.send = { request, _, id in
        guard let index = Int(request.name) else { return "No answer" }
        return await Self.answer(request, with: answers[index], as: id, in: traffic)
      }
    }
    window = FrontWindow(
      contentRect: NSRect(x: -20000, y: -20000, width: 760, height: 900),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let view = RequestWindowView(
      store: store,
      place: .collections(openInNewWindow: {
      }),
    ) { [store] lastSend in
      let tabs = Array(store.scope(\.tabs, action: \.tabs))
      RequestWindowResponseView(
        lastSend: lastSend,
        requestTab: tabs.first { $0.editor.lastSend?.transactionID == lastSend.transactionID },
      )
    } saveLocation: {
      EmptyView()
    }
    .environment(appState)
    .environment(appState.trafficMirror)
    .environment(appState.breakpointMirror)
    .environment(\.bodyFinder, finder)
    window.contentView = NSHostingView(rootView: view)
    window.orderFrontRegardless()
    for index in answers.indices {
      open("\(index)")
      store.send(.editor(.sendButtonTapped))
      try await until("answer \(index) is there") { self.body.map { !$0.string.isEmpty && !$0.isHeld } == true }
    }
    try await show(0)
  }

  isolated deinit {
    window.close()
  }

  private static func answer(
    _ request: RepeatableRequest,
    with answer: Answer,
    as id: UUID,
    in traffic: TrafficStore,
  ) async -> String? {
    guard let url = URL(string: request.urlString) else { return "No address" }
    traffic.recordNewRequest(
      id: id,
      method: request.method,
      url: url,
      host: "example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(timeIntervalSince1970: 0),
    )
    while traffic.transaction(byId: id) == nil {
      try? await Task.sleep(for: .milliseconds(5))
    }
    traffic.recordResponse(
      transactionId: id,
      statusCode: 200,
      statusMessage: "OK",
      headers: [("Content-Type", answer.type)],
      body: Data(answer.body.utf8),
    )
    return nil
  }

  func open(_ name: String) {
    let number = UInt8(store.tabs.count)
    store.send(.open(RepeatableRequest(
      id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 9, number)),
      source: .transaction,
      name: name,
      method: "GET",
      urlString: "https://example.com/\(number)",
    )))
  }

  func show(_ index: Int) async throws {
    store.send(.selectTab(store.tabs[index].id))
    try await until("request \(index) is in view") {
      self.address == self.store.tabs[index].editor.urlString && self.body.map { !$0.string.isEmpty && !$0.isHeld } == true
    }
  }

  func until(_ what: Comment, _ isReached: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(60)
    while true {
      window.contentView?.layoutSubtreeIfNeeded()
      if isReached() {
        return
      }
      guard ContinuousClock.now < end else {
        Issue.record(what)
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  var bodies: [BaseBodyTextView] {
    views(BaseBodyTextView.self, includingHidden: true)
  }

  var body: BaseBodyTextView? {
    views(BaseBodyTextView.self).first
  }

  var folding: JSONBodyView.Coordinator? {
    (body?.enclosingScrollView?.verticalRulerView as? JSONBodyRulerView)?.coordinator
  }

  private var address: String? {
    views(NSTextField.self).first { $0.accessibilityIdentifier() == "editRepeatURL" }?.stringValue
  }

  private func views<Kind: NSView>(_: Kind.Type, includingHidden: Bool = false) -> [Kind] {
    var waiting = [window.contentView].compactMap(\.self)
    var found = [Kind]()
    while let view = waiting.popLast() {
      if view.isHidden, !includingHidden {
        continue
      }
      if let view = view as? Kind {
        found.append(view)
      }
      waiting += view.subviews
    }
    return found
  }

  func offset(of body: NSTextView) -> CGFloat {
    body.enclosingScrollView?.contentView.bounds.minY ?? -1
  }

  func scroll(_ body: NSTextView, to text: String) {
    body.scrollRangeToVisible((body.string as NSString).range(of: text))
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func firstLine(of body: NSTextView) -> String {
    let text = body.string as NSString
    let top = NSPoint(x: 20, y: body.visibleRect.minY + 8)
    let start = min(body.characterIndexForInsertion(at: top), text.length - 1)
    return text.substring(with: text.lineRange(for: NSRange(location: start, length: 0)))
  }

  func isFindBarVisible(in body: NSTextView) -> Bool {
    body.enclosingScrollView?.isFindBarVisible == true
  }

  func openFindBar(in body: NSTextView) {
    window.makeFirstResponder(body)
    let sender = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    sender.tag = NSTextFinder.Action.showFindInterface.rawValue
    body.performTextFinderAction(sender)
    window.contentView?.layoutSubtreeIfNeeded()
  }
}

private final class FrontWindow: NSWindow {
  override var isKeyWindow: Bool {
    true
  }
}
