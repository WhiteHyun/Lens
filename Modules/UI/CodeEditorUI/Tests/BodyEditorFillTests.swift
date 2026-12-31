import AppKit
import SwiftUI
import Testing
@testable import CodeEditorUI

@MainActor
struct BodyEditorFillTests {
  @Test
  func `the row being typed stays in sight when the JSON stops parsing`() async throws {
    let page = try await Page()
    let row = try page.putCaret(after: "  30,", showingItLast: true)
    let height = page.shown.height

    page.textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await page.until("the line about it is there") { page.shown.height < height }

    #expect(row.minY >= page.shown.minY)
    #expect(row.maxY <= page.shown.maxY + 1)
  }

  @Test
  func `a text that was scrolled away from the caret keeps still`() async throws {
    let page = try await Page()
    let row = try page.putCaret(after: "  50,", showingItLast: false)
    let place = page.shown
    #expect(row.minY > place.maxY)

    page.model.height = 200
    try await page.until("it is shorter") { page.shown.height == place.height - 100 }
    #expect(page.shown.origin == place.origin)
  }

  @Test
  func `a long text isn't laid out down to a caret far below`() throws {
    let storage = NSTextStorage(string: (1 ... 5000).map(String.init).joined(separator: "\n"))
    let layoutManager = NSLayoutManager()
    layoutManager.backgroundLayoutEnabled = false
    storage.addLayoutManager(layoutManager)
    let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
    layoutManager.addTextContainer(container)
    let textView = CodeNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), textContainer: container)
    let text = NSRange(location: 0, length: storage.length)

    textView.setSelectedRange(NSRange(location: 0, length: 0))
    let first = try #require(textView.caretRow(above: 300))
    #expect(first.height > 0)

    textView.setSelectedRange(NSRange(location: text.length, length: 0))
    layoutManager.invalidateLayout(forCharacterRange: text, actualCharacterRange: nil)
    #expect(textView.caretRow(above: 300) == nil)
    #expect(layoutManager.firstUnlaidCharacterIndex() < storage.length)
  }
}

@MainActor
private final class Page {
  @Observable
  final class Model {
    var text = "[\n" + (1 ... 60).map { "  \($0)," }.joined(separator: "\n") + "\n  61\n]"
    var format: CodeEditorFormat = .json
    var height: CGFloat = 300
  }

  let model: Model = .init()
  let textView: CodeNSTextView
  private let window: NSWindow

  init() async throws {
    window = NSWindow(
      contentRect: NSRect(x: 200, y: 500, width: 480, height: 300),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: Content(model: model))
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(50))
    host.layoutSubtreeIfNeeded()
    textView = try #require(Self.textView(in: host))
    #expect(window.makeFirstResponder(textView))
  }

  private static func textView(in view: NSView) -> CodeNSTextView? {
    for subview in view.subviews {
      if let found = subview as? CodeNSTextView ?? textView(in: subview) {
        return found
      }
    }
    return nil
  }

  var shown: NSRect {
    window.contentView?.layoutSubtreeIfNeeded()
    return textView.enclosingScrollView?.documentVisibleRect ?? .zero
  }

  func putCaret(after text: String, showingItLast isLast: Bool) throws -> NSRect {
    let range = (textView.string as NSString).range(of: text)
    #expect(range.location != NSNotFound)
    textView.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
    let row = try #require(textView.caretRow)
    textView.scroll(NSPoint(x: shown.minX, y: isLast ? row.maxY - shown.height : 0))
    #expect(abs(shown.minY - (isLast ? row.maxY - shown.height : 0)) <= 1)
    return row
  }

  func until(_ what: Comment, _ isReached: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while !isReached() {
      guard ContinuousClock.now < end else {
        Issue.record(what)
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  private struct Content: View {
    @Bindable var model: Model

    var body: some View {
      BodyEditor(text: $model.text, format: $model.format, height: nil)
        .frame(height: model.height)
        .frame(width: 480, height: 300, alignment: .top)
    }
  }
}
