import AppKit
import Foundation
import ProxyEngine
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import TransactionDetailUI

@Suite(.serialized)
@MainActor
struct BodyOutOfViewTests {
  @Test
  func `a body stays as it is behind another request`() async throws {
    let body = try await HiddenBody(lines: 2000)
    let textView = try #require(body.textView)
    body.scroll(to: 900)
    textView.setSelectedRange(NSRange(location: 60000, length: 30))
    let place = body.offset
    #expect(place > 1000)

    body.isInView = false
    body.layout()
    #expect(body.textView === textView)

    body.isInView = true
    body.layout()
    #expect(body.textView === textView)
    #expect(body.offset == place)
    #expect(textView.selectedRange() == NSRange(location: 60000, length: 30))
  }

  @Test
  func `a body of more than 5 MB gives its viewer up there, and is read on where it was left`() async throws {
    let body = try await HiddenBody(lines: 55000)
    body.scroll(to: 30000)
    let line = try #require(body.firstLineInSight)
    #expect(line > 29000)
    weak let before = body.textView

    body.isInView = false
    try await body.until("the viewer is gone") { body.textView == nil }
    #expect(body.places.starts(for: body.subject, of: body.endpoint).count == 1)
    try await body.until("nothing keeps its text") { before == nil }

    body.isInView = true
    try await body.until("the body is back") { body.isShown }
    #expect(body.firstLineInSight == line)
  }

  @Test
  func `a long body that comes while another request is looked at waits for its turn`() async throws {
    let body = try await HiddenBody(lines: 55000, isInView: false)
    for _ in 0 ..< 20 {
      try await Task.sleep(for: .milliseconds(10))
      body.layout()
    }
    #expect(body.textView == nil)

    body.isInView = true
    try await body.until("the body is there") { body.isShown }
  }

  @Test
  func `a body counts as it is once decoded`() async throws {
    let text = String(repeating: "a line of the text\n", count: 300_000)
    let packed = try (Data(text.utf8) as NSData).compressed(using: .zlib) as Data
    #expect(packed.count < 100_000)
    let input = HTTPBodyInput(
      data: packed,
      contentType: .plainText,
      contentTypeHeader: "text/plain",
      contentEncodingHeader: "deflate",
    )
    let size = try await sizeUntilOutOfView(input)
    #expect(size == text.utf8.count)
  }

  @Test
  func `an image counts as the pixels that are kept of it`() async throws {
    let png = try PictureFile.data(.png, width: 2400, height: 2400)
    #expect(png.count < BodyStage.keptSize)
    let input = HTTPBodyInput(png, headers: [("Content-Type", "image/png")], contentType: .image("png"))
    let size = try await sizeUntilOutOfView(input) ?? 0
    #expect(size >= 2400 * 2400)
  }

  private func sizeUntilOutOfView(_ input: HTTPBodyInput) async throws -> Int? {
    let target = BodyTarget(
      request: BodyRequest(
        subject: BodySubject(transactionID: UUID(), part: .response),
        endpoint: BodyEndpoint(part: .response, host: "api.example.com", route: "GET /log"),
        input: input,
        head: [],
        mode: .pretty,
        isDump: false,
      ),
      arrival: .here,
    )
    let stage = BodyStage(clock: ContinuousClock())
    stage.targetDidChange(to: target) { BodyOpeningPlan() }
    for _ in 0 ..< 1000 where stage.page == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    let size = stage.page?.size

    stage.targetDidChange(to: target, isInView: false) { BodyOpeningPlan() }
    #expect(stage.page == nil)
    return size
  }
}

@MainActor
private final class HiddenBody {
  @MainActor
  @Observable
  final class Model {
    var isInView: Bool

    init(isInView: Bool) {
      self.isInView = isInView
    }
  }

  private struct Pane: View {
    let model: Model
    let transaction: HttpTransaction

    var body: some View {
      ResponseBodyView(transaction: transaction)
        .environment(\.isBodyInView, model.isInView)
    }
  }

  let places: BodyReadingPlaces = .init()
  let subject: BodySubject
  let endpoint: BodyEndpoint = .init(part: .response, host: "api.example.com", route: "GET /log")

  private let model: Model
  private let host: NSView
  private let window: NSWindow
  private let text: String

  init(lines: Int, isInView: Bool = true) async throws {
    text = (0 ..< lines).map { index in
      "line \(index) " + String(repeating: "x", count: 88)
    }.joined(separator: "\n")
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      startTime: Date(timeIntervalSince1970: 0),
      method: "GET",
      url: #require(URL(string: "https://api.example.com/log")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
    transaction.statusCode = 200
    transaction.contentType = .plainText
    transaction.responseHeaders = [("Content-Type", "text/plain")]
    transaction.responseBody = Data(text.utf8)
    transaction.responseSize = text.utf8.count
    transaction.hasResponseBody = true
    subject = BodySubject(transactionID: transaction.id, part: .response)
    model = Model(isInView: isInView)
    host = NSHostingView(
      rootView: Pane(model: model, transaction: transaction)
        .environment(\.bodyReadingPlaces, places)
        .frame(width: 720, height: 360)
    )
    host.frame = NSRect(x: 0, y: 0, width: 720, height: 360)
    window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    layout()
    if isInView {
      try await until("the body is there") { self.isShown }
    }
  }

  isolated deinit {
    window.close()
  }

  var isInView: Bool {
    get { model.isInView }
    set { model.isInView = newValue }
  }

  func layout() {
    host.layoutSubtreeIfNeeded()
  }

  func until(_ what: Comment, _ isReached: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(60)
    while !isReached() {
      guard ContinuousClock.now < end else {
        Issue.record(what)
        return
      }
      try await Task.sleep(for: .milliseconds(10))
      autoreleasepool { layout() }
    }
  }

  var textView: BaseBodyTextView? {
    var waiting = [host]
    while let view = waiting.popLast() {
      if let textView = view as? BaseBodyTextView {
        return textView
      }
      waiting += view.subviews
    }
    return nil
  }

  var isShown: Bool {
    guard let textView, !textView.isHeld else { return false }
    return textView.string == text
  }

  var offset: CGFloat {
    textView?.enclosingScrollView?.contentView.bounds.minY ?? -1
  }

  func scroll(to line: Int) {
    guard let textView else { return }
    textView.scrollRangeToVisible((text as NSString).range(of: "line \(line) "))
    layout()
  }

  var firstLineInSight: Int? {
    guard let textView else { return nil }
    let top = NSPoint(x: 20, y: textView.visibleRect.minY + 8)
    let text = text as NSString
    let start = min(textView.characterIndexForInsertion(at: top), text.length - 1)
    let line = text.substring(with: text.lineRange(for: NSRange(location: start, length: 0)))
    return line.split(separator: " ").dropFirst().first.flatMap { Int($0) }
  }
}
