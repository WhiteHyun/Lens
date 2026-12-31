import AppKit
import SwiftUI
import Testing
@testable import CollectionsFeature

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RequestNameFieldTests {
  @Observable
  final class Page {
    var isShown = true
    var saved: [String] = []
    var cancels = 0
  }

  private struct Tab: View {
    let page: Page

    var body: some View {
      VStack {
        if page.isShown {
          OutlineNameField(requestName: "List orders") { page.saved.append($0) } onCancel: { page.cancels += 1 }
        }
      }
      .frame(width: 240, height: 60)
    }
  }

  private func hosted(_ page: Page) async throws -> (window: NSWindow, editor: NSTextView) {
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 240, height: 60),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Tab(page: page))
    window.orderFrontRegardless()
    try await until { window.firstResponder is NSTextView }
    return try (window, #require(window.firstResponder as? NSTextView))
  }

  private func until(_ isDone: () -> Bool) async throws {
    for _ in 0 ..< 500 where !isDone() {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(isDone())
  }

  @Test
  func `a name being typed is saved when another page comes`() async throws {
    let page = Page()
    let (window, editor) = try await hosted(page)
    defer { window.close() }
    editor.insertText("Orders", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))

    page.isShown = false
    try await until { !page.saved.isEmpty }
    try await Task.sleep(for: .milliseconds(100))
    #expect(page.saved == ["Orders"])
    #expect(page.cancels == 0)
  }

  @Test
  func `a syllable that is still being composed is saved with the name`() async throws {
    let page = Page()
    let (window, editor) = try await hosted(page)
    defer { window.close() }
    editor.insertText("주문 목", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    editor.setMarkedText(
      "록",
      selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0),
    )
    try #require(editor.hasMarkedText())

    page.isShown = false
    try await until { !page.saved.isEmpty }
    #expect(page.saved == ["주문 목록"])
  }

  @Test
  func `Esc still keeps the old name when the field goes`() async throws {
    let page = Page()
    let (window, editor) = try await hosted(page)
    defer { window.close() }
    editor.insertText("Orders", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))

    let escape = try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "\u{1B}",
      charactersIgnoringModifiers: "\u{1B}",
      isARepeat: false,
      keyCode: 53,
    ))
    window.sendEvent(escape)
    try await until { page.cancels == 1 }
    page.isShown = false
    try await Task.sleep(for: .milliseconds(150))
    #expect(page.saved.isEmpty)
  }
}
