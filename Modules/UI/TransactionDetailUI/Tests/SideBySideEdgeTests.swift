import AppKit
import DockUI
import Foundation
import ProxyEngine
import SwiftUI
import Testing
@testable import TransactionDetailUI

struct SideBySideGeometryTests {
  @Test
  func `a half keeps a quarter of a wide window and 240 points of a narrow one`() {
    #expect(SideBySideGeometry.range(in: 1601) == PaneRange(minimum: 400, limit: 1200))
    #expect(SideBySideGeometry.range(in: 601) == PaneRange(minimum: 240, limit: 360))
    #expect(SideBySideGeometry.requestWidth(share: 0.1, in: 1601) == 400)
    #expect(SideBySideGeometry.requestWidth(share: 0.9, in: 601) == 360)
  }

  @Test
  func `too narrow for two halves, the request and the response have the same`() {
    #expect(SideBySideGeometry.range(in: 401) == PaneRange(minimum: 200, limit: 200))
    #expect(SideBySideGeometry.requestWidth(share: 0.7, in: 401) == 200)
    #expect(SideBySideGeometry.range(in: 0) == PaneRange(minimum: 0, limit: 0))
    #expect(SideBySideGeometry.share(ofRequest: 0, in: 0) == 0.5)
  }

  @Test
  func `a share is the same width again, and follows the window`() {
    let share = SideBySideGeometry.share(ofRequest: 520, in: 801)
    #expect(SideBySideGeometry.requestWidth(share: share, in: 801) == 520)
    #expect(SideBySideGeometry.requestWidth(share: share, in: 1601) == 1040)
  }
}

@MainActor
@Suite(.serialized)
struct SideBySideEdgeTests {
  @Test
  func `the line stays under the pointer, and is kept once it is let go`() async throws {
    let halves = try await Halves(items: 3)
    defer { halves.close() }

    try await halves.press()
    halves.drag(by: 60)
    #expect(halves.requestWidth == 460)
    #expect(halves.keptShare == nil)
    halves.drag(by: -90)
    #expect(halves.requestWidth == 310)
    halves.drag(by: -700)
    #expect(halves.requestWidth == 240)
    halves.drag(by: 120)
    halves.release(at: 120)
    try await halves.wait { halves.keptShare == 0.65 }
    #expect(halves.requestWidth == 520)

    try await halves.doubleClick()
    try await halves.wait { halves.keptShare == 0.5 }
    #expect(halves.requestWidth == 400)
  }

  @Test
  func `a short body is wrapped as the line goes, with the reader's line where it was`() async throws {
    let halves = try await Halves(items: 60)
    defer { halves.close() }
    try halves.scroll(to: #""id" : 40,"#)
    let height = try #require(halves.height(of: #""id" : 40,"#))
    let width = try #require(halves.wrapWidth)

    try await halves.press()
    for distance in stride(from: CGFloat(20), through: 140, by: 40) {
      halves.drag(by: distance)
      let wrapped = try #require(halves.wrapWidth)
      #expect(abs(wrapped - (width - distance)) < 1)
      #expect(halves.stands(#""id" : 40,"#, at: height))
    }
    halves.release(at: 140)
    try await halves.wait { halves.keptShare != nil }
    #expect(halves.stands(#""id" : 40,"#, at: height))
  }

  @Test
  func `a long body keeps its line breaks until the line is let go`() async throws {
    let halves = try await Halves(items: 700)
    defer { halves.close() }
    #expect(halves.length > BaseBodyViewerCoordinator.liveWrapLength)
    try halves.scroll(to: #""id" : 500,"#)
    let height = try #require(halves.height(of: #""id" : 500,"#))
    let width = try #require(halves.wrapWidth)

    try await halves.press()
    for distance in stride(from: CGFloat(-20), through: -140, by: -40) {
      halves.drag(by: distance)
      #expect(halves.wrapWidth == width)
      #expect(halves.height(of: #""id" : 500,"#) == height)
    }
    halves.release(at: -140)
    try await halves.wait { halves.wrapWidth == width + 140 }
    #expect(halves.stands(#""id" : 500,"#, at: height))

    try await halves.doubleClick()
    try await halves.wait { halves.wrapWidth == width }
  }

  @Test(arguments: [60, 700])
  func `an answer that comes in during the drag stays where it opens`(itemsBefore: Int) async throws {
    let halves = try await Halves(items: itemsBefore)
    defer { halves.close() }
    try halves.scroll(to: #""id" : 40,"#)
    try await halves.openUnanswered()

    try await halves.press()
    halves.drag(by: 20)
    halves.answer(items: 30)
    try await halves.wait { halves.has(#""id" : 29,"#) && !halves.has(#""id" : 30,"#) }
    let height = try #require(halves.height(of: #""id" : 0,"#))
    #expect(height > 0)
    for distance in [CGFloat(60), 100] {
      halves.drag(by: distance)
      #expect(halves.stands(#""id" : 0,"#, at: height))
      #expect(halves.wrapWidth == halves.textWidth)
    }
    halves.release(at: 100)
    try await halves.wait { halves.keptShare != nil }
    #expect(halves.stands(#""id" : 0,"#, at: height))
  }

  @Test
  func `with hardly any height each half still starts at the top`() async throws {
    let halves = try await Halves(items: 3, size: CGSize(width: 591, height: 92))
    defer { halves.close() }
    #expect(halves.stripHeights == [0, 0])
  }
}

@MainActor
struct SideBySideShareTests {
  @Test
  func `halves start at the share they are given, and keep theirs apart from the detail's`() async throws {
    let halves = try await PlainHalves(shareKey: "queueRequestShare", initialShare: 0.4)
    defer { halves.close() }
    #expect(halves.widths == [320, 480])
    #expect(halves.heights == [200, 200])

    try await halves.doubleClickTheLine()
    try await halves.wait { halves.widths == [400, 400] }
    #expect(halves.widths == [400, 400])
    #expect(halves.defaults.object(forKey: "queueRequestShare") as? Double == 0.5)
    #expect(halves.defaults.object(forKey: "detailRequestShare") == nil)
  }
}

@MainActor
private final class PlainHalves {
  private final class HalfView: NSView {
  }

  private struct Half: NSViewRepresentable {
    func makeNSView(context _: Context) -> HalfView {
      HalfView()
    }

    func updateNSView(_: HalfView, context _: Context) {
    }
  }

  let defaults: UserDefaults
  private let suite: String = "SideBySideShareTests.\(UUID())"
  private let window: NSWindow
  private let host: NSView

  init(shareKey: String, initialShare: Double) async throws {
    defaults = try #require(UserDefaults(suiteName: suite))
    let size = CGSize(width: 801, height: 200)
    let root = SideBySideHalves(shareKey: shareKey, initialShare: initialShare, identifier: "test") {
      Half()
    } response: {
      Half()
    }
    .defaultAppStorage(defaults)
    .environment(\._accessibilityReduceMotion, true)
    .frame(width: size.width, height: size.height)
    host = NSHostingView(rootView: root)
    window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    try await wait { self.widths.count == 2 }
  }

  func close() {
    window.close()
    defaults.removePersistentDomain(forName: suite)
  }

  private var frames: [CGRect] {
    func halves(in view: NSView) -> [NSView] {
      view.subviews.flatMap { $0 is HalfView ? [$0] : halves(in: $0) }
    }
    return halves(in: host).map { $0.convert($0.bounds, to: nil) }.sorted { $0.minX < $1.minX }
  }

  var widths: [CGFloat] {
    frames.map { $0.width.rounded() }
  }

  var heights: [CGFloat] {
    frames.map { $0.height.rounded() }
  }

  func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 250 {
      host.layoutSubtreeIfNeeded()
      if isDone() {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func doubleClickTheLine() async throws {
    for _ in 0 ..< 3 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
    let line = CGPoint(x: frames[0].maxX, y: 100)
    for click in 1 ... 2 {
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        try window.sendEvent(#require(NSEvent.mouseEvent(
          with: type,
          location: line,
          modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber,
          context: nil,
          eventNumber: 0,
          clickCount: click,
          pressure: 1,
        )))
        host.layoutSubtreeIfNeeded()
      }
    }
  }
}

@MainActor
private final class Halves {
  private let size: CGSize
  private let window: NSWindow
  private let host: NSView
  private let opened: Opened
  private let suite: String = "SideBySideEdgeTests.\(UUID())"
  private let defaults: UserDefaults
  private var inset: CGFloat = 0
  private var pressed: CGPoint = .zero

  init(items: Int, size: CGSize = CGSize(width: 801, height: 360)) async throws {
    self.size = size
    defaults = try #require(UserDefaults(suiteName: suite))
    opened = Opened(Self.transaction(items: items))
    let root = Pane(opened: opened)
      .defaultAppStorage(defaults)
      .environment(\._accessibilityReduceMotion, true)
      .frame(width: size.width, height: size.height)
    host = NSHostingView(rootView: root)
    window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    try await wait { self.textView?.string.isEmpty == false }
    inset = requestWidth - (size.width - SideBySideGeometry.lineWidth) / 2
  }

  func close() {
    window.close()
    defaults.removePersistentDomain(forName: suite)
  }

  private static func transaction(items: Int) -> HttpTransaction {
    let transaction = unanswered("items")
    answer(transaction, items: items)
    return transaction
  }

  private static func unanswered(_ path: String) -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: URL(string: "https://api.example.com/\(path)")!,
      host: "api.example.com",
      requestHeaders: [("Accept", "application/json")],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .requestSent,
    )
  }

  private static func answer(_ transaction: HttpTransaction, items: Int) {
    let text = String(repeating: "a value that is longer than its line ", count: 4)
    let list = (0 ..< items).map { #"{"id":\#($0),"text":"\#(text)"}"# }.joined(separator: ",")
    let body = Data("[\(list)]".utf8)
    transaction.statusCode = 200
    transaction.contentType = .json
    transaction.responseHeaders = [("Content-Type", "application/json")]
    transaction.responseBody = body
    transaction.responseSize = body.count
    transaction.hasResponseBody = true
    transaction.completionTime = Date()
    transaction.connectionState = .completed
  }

  func openUnanswered() async throws {
    opened.transaction = Self.unanswered("orders")
    try await settle()
  }

  func answer(items: Int) {
    Self.answer(opened.transaction, items: items)
  }

  private func layOut() {
    host.layoutSubtreeIfNeeded()
  }

  func wait(until isTrue: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 250 {
      layOut()
      if isTrue() {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    let share = keptShare.map(String.init(describing:)) ?? "none"
    Issue.record("request \(requestWidth), share \(share), wrapped at \(wrapWidth ?? 0)", sourceLocation: sourceLocation)
  }

  private var textView: BaseBodyTextView? {
    func find(in view: NSView) -> BaseBodyTextView? {
      for subview in view.subviews {
        if let found = subview as? BaseBodyTextView ?? find(in: subview) {
          return found
        }
      }
      return nil
    }
    return find(in: host)
  }

  var requestWidth: CGFloat {
    guard let scrollView = textView?.enclosingScrollView else { return 0 }
    return (scrollView.convert(scrollView.bounds, to: nil).minX - SideBySideGeometry.lineWidth - inset).rounded()
  }

  var stripHeights: [CGFloat] {
    func scrollViews(in view: NSView) -> [NSScrollView] {
      view.subviews.flatMap { ($0 as? NSScrollView).map { [$0] } ?? scrollViews(in: $0) }
    }
    let frames = scrollViews(in: host).map { $0.convert($0.bounds, to: nil) }
    let middle = size.width / 2
    return [frames.filter { $0.maxX <= middle }, frames.filter { $0.minX >= middle }]
      .map { half in size.height - (half.map(\.maxY).max() ?? 0) }
  }

  var keptShare: Double? {
    (defaults.object(forKey: "detailRequestShare") as? Double).map { ($0 * 1000).rounded() / 1000 }
  }

  var length: Int {
    textView?.string.utf16.count ?? 0
  }

  func has(_ part: String) -> Bool {
    textView?.string.contains(part) == true
  }

  var wrapWidth: CGFloat? {
    textView?.textContainer?.size.width
  }

  var textWidth: CGFloat? {
    textView?.bounds.width
  }

  func scroll(to part: String) throws {
    let textView = try #require(textView)
    let manager = try #require(textView.layoutManager)
    try manager.ensureLayout(for: #require(textView.textContainer))
    let row = try rect(of: part)
    textView.enclosingScrollView?.scrollDocument(to: row.minY)
    layOut()
  }

  func height(of part: String) -> CGFloat? {
    guard let clip = textView?.enclosingScrollView?.contentView, let row = try? rect(of: part) else { return nil }
    return row.minY - clip.bounds.minY
  }

  func stands(_ part: String, at expected: CGFloat) -> Bool {
    height(of: part).map { abs($0 - expected) < 1 } ?? false
  }

  private func rect(of part: String) throws -> CGRect {
    let textView = try #require(textView)
    let manager = try #require(textView.layoutManager)
    let range = (textView.string as NSString).range(of: part)
    try #require(range.length > 0)
    let row = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: range.location), effectiveRange: nil)
    return row.offsetBy(dx: 0, dy: textView.textContainerInset.height)
  }

  private func settle() async throws {
    for _ in 0 ..< 3 {
      layOut()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func press() async throws {
    try await settle()
    pressed = CGPoint(x: requestWidth, y: 100)
    send(.leftMouseDown, at: pressed)
  }

  func drag(by distance: CGFloat) {
    send(.leftMouseDragged, at: CGPoint(x: pressed.x + distance, y: pressed.y))
  }

  func release(at distance: CGFloat) {
    send(.leftMouseUp, at: CGPoint(x: pressed.x + distance, y: pressed.y))
  }

  func doubleClick() async throws {
    try await settle()
    let point = CGPoint(x: requestWidth, y: 100)
    for click in 1 ... 2 {
      send(.leftMouseDown, at: point, clicks: click)
      send(.leftMouseUp, at: point, clicks: click)
    }
  }

  private func send(_ type: NSEvent.EventType, at point: CGPoint, clicks: Int = 1) {
    let event = NSEvent.mouseEvent(
      with: type,
      location: point,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: clicks,
      pressure: 1,
    )
    event.map(window.sendEvent)
    layOut()
  }
}

@MainActor
@Observable
private final class Opened {
  var transaction: HttpTransaction

  init(_ transaction: HttpTransaction) {
    self.transaction = transaction
  }
}

private struct Pane: View {
  let opened: Opened

  var body: some View {
    TransactionSideBySidePane(transaction: opened.transaction, sections: .constant(DetailSections()))
  }
}
