import AppKit
import SwiftUI
import Testing
@testable import CodeEditorUI

@MainActor
struct CodeEditorDocumentTests {
  @MainActor
  @Observable
  fileprivate final class Page {
    var texts: [String]
    var shown = 0

    init(_ texts: [String]) {
      self.texts = texts
    }
  }

  private struct PageView: View {
    @Bindable var page: Page

    var body: some View {
      CodeTextEditor(text: $page.texts[page.shown], format: .text, document: page.shown)
        .frame(width: 300, height: 80)
    }
  }

  @MainActor
  private struct Hosted {
    let page: Page
    let window: NSWindow
    let textView: CodeNSTextView

    init(_ texts: [String]) async throws {
      page = Page(texts)
      window = NSWindow(
        contentRect: NSRect(x: 200, y: 500, width: 300, height: 80),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false,
      )
      window.isReleasedWhenClosed = false
      let host = NSHostingView(rootView: PageView(page: page))
      window.contentView = host
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(50))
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

    func show(_ index: Int) async throws {
      page.shown = index
      try await Task.sleep(for: .milliseconds(100))
    }

    func type(_ text: String) {
      textView.insertText(text, replacementRange: NSRange(location: 0, length: 0))
    }

    func undo() -> Bool {
      let item = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
      let target = sequence(first: textView as NSResponder, next: \.nextResponder).first { $0.responds(to: item.action) }
      guard (target as? any NSMenuItemValidation)?.validateMenuItem(item) == true else { return false }
      return textView.tryToPerform(item.action!, with: item)
    }
  }

  private static let long: String = (1 ... 60).map { "line \($0)" }.joined(separator: "\n")

  @Test
  func `each text starts at its top, with the keyboard still in the editor`() async throws {
    let editor = try await Hosted([Self.long, Self.long + "\nend"])
    #expect(editor.textView.selectedRange() == NSRange(location: 0, length: 0))
    editor.textView.scrollToEndOfDocument(nil)
    editor.textView.setSelectedRange(NSRange(location: 40, length: 0))

    try await editor.show(1)

    #expect(editor.textView.string == Self.long + "\nend")
    #expect(editor.textView.selectedRange() == NSRange(location: 0, length: 0))
    #expect(editor.textView.visibleRect.minY <= 0)
    #expect(editor.window.firstResponder === editor.textView)
  }

  @Test
  func `Undo takes back what was typed in the shown text only`() async throws {
    let editor = try await Hosted(["first", "second"])
    editor.type("typed ")
    #expect(editor.page.texts == ["typed first", "second"])

    try await editor.show(1)
    #expect(!editor.undo())
    #expect(editor.page.texts == ["typed first", "second"])

    editor.type("typed ")
    #expect(editor.page.texts == ["typed first", "typed second"])
    #expect(editor.undo())
    #expect(editor.page.texts == ["typed first", "second"])
  }

  @Test
  func `text being composed stays with the text it was typed in`() async throws {
    let editor = try await Hosted(["", "second"])
    editor.textView.setMarkedText(
      "하",
      selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0),
    )

    try await editor.show(1)

    #expect(!editor.textView.hasMarkedText())
    #expect(editor.textView.string == "second")
    #expect(editor.page.texts[1] == "second")
  }

  @Test
  func `Command-Return that no button takes starts no line`() async throws {
    let editor = try await Hosted(["{}"])
    try editor.textView.keyDown(with: #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: .command,
      timestamp: 0,
      windowNumber: editor.window.windowNumber,
      context: nil,
      characters: "\r",
      charactersIgnoringModifiers: "\r",
      isARepeat: false,
      keyCode: 36,
    )))
    #expect(editor.page.texts == ["{}"])
  }
}
