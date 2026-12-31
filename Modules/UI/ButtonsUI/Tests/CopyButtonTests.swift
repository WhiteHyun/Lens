import AppKit
import ComposableArchitecture
import SwiftUI
import Testing
@testable import ButtonsUI

@MainActor
struct CopyFeedbackTests {
  private let clock: TestClock = .init()

  @Test
  func `the checkmark leaves 1,2 seconds after the copy`() async {
    let feedback = CopyFeedback(clock: clock)
    #expect(!feedback.isShown)

    feedback.copied()
    #expect(feedback.isShown)
    await clock.advance(by: .milliseconds(1190))
    #expect(feedback.isShown)
    await clock.advance(by: .milliseconds(10))
    #expect(!feedback.isShown)
  }

  @Test
  func `a second copy starts the time again`() async {
    let feedback = CopyFeedback(clock: clock)
    feedback.copied()
    await clock.advance(by: .milliseconds(1000))
    feedback.copied()
    await clock.advance(by: .milliseconds(1000))
    #expect(feedback.isShown)
    await clock.advance(by: .milliseconds(200))
    #expect(!feedback.isShown)
  }
}

@MainActor
struct CopyButtonTests {
  private let clock: TestClock = .init()

  @Test
  func `a press copies the text and shows the checkmark`() async throws {
    let feedback = CopyFeedback(clock: clock)
    let page = CopyPage(feedback: feedback) { "10.0.2.2:9090" }
    defer { page.close() }

    try await page.press()
    #expect(page.pasteboard.string(forType: .string) == "10.0.2.2:9090")
    #expect(feedback.isShown)
  }

  @Test
  func `with nothing to copy the clipboard keeps what it had, and there is no checkmark`() async throws {
    let feedback = CopyFeedback(clock: clock)
    let page = CopyPage(feedback: feedback) { nil }
    defer { page.close() }
    page.pasteboard.setString("earlier", forType: .string)

    try await page.press()
    #expect(page.pasteboard.string(forType: .string) == "earlier")
    #expect(!feedback.isShown)
  }

  @Test
  func `what is copied while a text loads stays on the clipboard`() async throws {
    let feedback = CopyFeedback(clock: clock)
    let loading = AsyncStream<String>.makeStream()
    let page = CopyPage(feedback: feedback) {
      for await text in loading.stream {
        return text
      }
      return nil
    }
    defer { page.close() }

    try await page.press()
    #expect(!feedback.isShown)
    page.pasteboard.clearContents()
    page.pasteboard.setString("newer", forType: .string)
    loading.continuation.yield("the slow body")
    try await Task.sleep(for: .milliseconds(50))
    #expect(page.pasteboard.string(forType: .string) == "newer")
    #expect(!feedback.isShown)
  }

  @Test(arguments: [false, true])
  func `a button that shows only its glyph is still called by its title`(isCopied: Bool) {
    let button = Button {
    } label: {
      CopyLabel(title: "Copy answer", isCopied: isCopied)
    }
    #expect(buttonNames(in: button.labelStyle(.iconOnly)) == ["Copy answer"])
  }
}

@MainActor
private final class CopyPage {
  let pasteboard: NSPasteboard = .withUniqueName()
  private let window: NSWindow

  init(feedback: CopyFeedback, text: @escaping @MainActor () async -> String?) {
    _ = NSApplication.shared
    let size = CGSize(width: 120, height: 40)
    pasteboard.clearContents()
    window = NSWindow(
      contentRect: NSRect(origin: CGPoint(x: -21000, y: -21000), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: CopyButton(to: pasteboard, feedback: feedback, text: text) { isCopied in
        CopyGlyph(isCopied: isCopied)
          .frame(width: size.width, height: size.height)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    )
    window.orderFrontRegardless()
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func press() async throws {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      try window.sendEvent(#require(NSEvent.mouseEvent(
        with: type,
        location: CGPoint(x: 60, y: 20),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1,
      )))
    }
    try await Task.sleep(for: .milliseconds(50))
  }

  func close() {
    window.close()
    pasteboard.releaseGlobally()
  }
}

@MainActor
private func buttonNames(in view: some View) -> [String?] {
  let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
  _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
  let window = NSWindow(
    contentRect: NSRect(x: -21000, y: -21000, width: 120, height: 40),
    styleMask: [.borderless],
    backing: .buffered,
    defer: false,
  )
  window.isReleasedWhenClosed = false
  defer { window.close() }
  let host = NSHostingView(rootView: view)
  window.contentView = host
  window.orderFrontRegardless()
  host.layoutSubtreeIfNeeded()
  RunLoop.main.run(until: Date().addingTimeInterval(0.1))
  var names = [String?]()
  func visit(_ element: AnyObject) {
    if element.accessibilityRole?() == .button {
      names.append(element.accessibilityLabel?() ?? nil)
    }
    for child in (element.accessibilityChildren?() ?? nil) ?? [] {
      visit(child as AnyObject)
    }
  }
  visit(host)
  return names
}
