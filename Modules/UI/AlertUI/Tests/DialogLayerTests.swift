import AppKit
import SwiftUI
import Testing
@testable import AlertUI

@MainActor
@Suite(.serialized)
struct DialogLayerTests {
  @Test
  func `an alert sits beside the window's hosting view, not inside it`() async throws {
    let window = try await windowShowingAlert()
    defer { window.close() }
    let contentView = try #require(window.contentView)
    let frameView = try #require(contentView.superview)

    #expect(dialogLayers(in: contentView.subviews).isEmpty)

    let layer = try #require(dialogLayers(in: frameView.subviews).first)
    let order = frameView.subviews
    let contentIndex = try #require(order.firstIndex(of: contentView))
    #expect(order.firstIndex(of: layer) == contentIndex + 1)
    window.layoutIfNeeded()
    #expect(layer.frame == contentView.frame)
    #expect(contentView.frame.size == NSSize(width: 600, height: 400))
  }

  @Test
  func `the alert covers the content after the window resizes`() async throws {
    let window = try await windowShowingAlert()
    defer { window.close() }
    let contentView = try #require(window.contentView)
    let siblings = contentView.superview?.subviews ?? []
    let layer = try #require(dialogLayers(in: siblings).first)

    window.setContentSize(NSSize(width: 900, height: 700))
    window.layoutIfNeeded()

    #expect(layer.frame == contentView.frame)
  }

  @Test
  func `the alert takes key input while it shows`() async throws {
    let window = try await windowShowingAlert()
    defer { window.close() }
    let siblings = window.contentView?.superview?.subviews ?? []
    let layer = try #require(dialogLayers(in: siblings).first)
    let responder = try #require(window.firstResponder as? NSView)

    #expect(responder === layer || responder.isDescendant(of: layer))
  }

  @Test
  func `the alert follows the content view by its frame, never by a constraint on it`() async throws {
    let window = try await windowShowingAlert()
    defer { window.close() }
    let contentView = try #require(window.contentView)
    let frameView = try #require(contentView.superview)
    let layer = try #require(dialogLayers(in: frameView.subviews).first)

    let tying = frameView.constraints.filter { constraint in
      let items = [constraint.firstItem, constraint.secondItem].compactMap { $0 as? NSView }
      return items.contains(layer) && items.contains(contentView)
    }
    #expect(tying.isEmpty)
    #expect(layer.translatesAutoresizingMaskIntoConstraints)
    #expect(contentView.constraintsAffectingLayout(for: .horizontal).isEmpty)
    #expect(contentView.constraintsAffectingLayout(for: .vertical).isEmpty)
  }

  @Test
  func `an alert shown as the window opens takes the content's size once it has one`() async throws {
    let content = Color.clear
      .lensAlert(isPresented: .constant(true)) {
        AlertContent(title: "Title", message: "Message", actions: [])
      }
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 1, height: 1),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(rootView: content)
    window.orderFrontRegardless()
    defer { window.close() }
    for _ in 0 ..< 50 where dialogLayers(in: allViews(of: window)).isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    let contentView = try #require(window.contentView)
    let frameView = try #require(contentView.superview)
    let layer = try #require(dialogLayers(in: frameView.subviews).first)

    window.setContentSize(NSSize(width: 700, height: 500))
    window.layoutIfNeeded()
    #expect(layer.frame == contentView.frame)
    #expect(layer.frame.size == NSSize(width: 700, height: 500))
  }

  @Test
  func `a window says it shows a dialog until the dialog has gone`() async throws {
    let flag = PresentedFlag()
    let content = PresentedFlagHost(flag: flag)
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(rootView: content)
    var changes = 0
    let observer = NotificationCenter.default.addObserver(
      forName: LensDialogPresence.didChangeNotification,
      object: window,
      queue: .main,
    ) { _ in MainActor.assumeIsolated { changes += 1 } }
    defer {
      NotificationCenter.default.removeObserver(observer)
      window.close()
    }
    window.orderFrontRegardless()
    for _ in 0 ..< 50 where !LensDialogPresence.isPresenting(in: window) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(LensDialogPresence.isPresenting(in: window))
    #expect(changes == 1)

    flag.isPresented = false
    for _ in 0 ..< 50 where LensDialogPresence.isPresenting(in: window) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!LensDialogPresence.isPresenting(in: window))
    #expect(changes == 2)
  }

  @Test
  func `a dialog has the keys until it starts to fade out`() async throws {
    let flag = PresentedFlag(isPresented: false)
    let window = try await windowShowingField(under: flag)
    defer { window.close() }
    try #require(window.makeFirstResponder(textField(in: window)))
    #expect(!LensDialogPresence.takesKeys(in: window))
    flag.isPresented = true
    for _ in 0 ..< 50 where !LensDialogPresence.takesKeys(in: window) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(LensDialogPresence.takesKeys(in: window))

    var asCaretReturned = [(isPresenting: Bool, takesKeys: Bool)]()
    let focus = window.observe(\.firstResponder) { window, _ in
      MainActor.assumeIsolated {
        asCaretReturned.append((
          LensDialogPresence.isPresenting(in: window),
          LensDialogPresence.takesKeys(in: window),
        ))
      }
    }
    defer { focus.invalidate() }
    flag.isPresented = false
    for _ in 0 ..< 50 where asCaretReturned.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    let first = try #require(asCaretReturned.first)
    #expect(first.isPresenting)
    #expect(!first.takesKeys)
  }

  @Test(arguments: [NSRange(location: 3, length: 0), NSRange(location: 1, length: 4)])
  func `a text field gets its caret back when the dialog goes`(selection: NSRange) async throws {
    let flag = PresentedFlag(isPresented: false)
    let window = try await windowShowingField(under: flag)
    defer { window.close() }
    let field = try #require(textField(in: window))
    try #require(window.makeFirstResponder(field))
    field.currentEditor()?.selectedRange = selection

    flag.isPresented = true
    for _ in 0 ..< 50 where !LensDialogPresence.isPresenting(in: window) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(field.currentEditor() == nil)

    flag.isPresented = false
    for _ in 0 ..< 50 where LensDialogPresence.isPresenting(in: window) {
      try await Task.sleep(for: .milliseconds(20))
    }
    let editor = try #require(field.currentEditor())
    #expect(window.firstResponder === editor)
    #expect(editor.selectedRange == selection)
  }

  @Test
  func `a text field that went with the dialog's answer gets nothing back`() async throws {
    let flag = PresentedFlag(isPresented: false)
    let window = try await windowShowingField(under: flag)
    defer { window.close() }
    let field = try #require(textField(in: window))
    try #require(window.makeFirstResponder(field))
    flag.isPresented = true
    for _ in 0 ..< 50 where !LensDialogPresence.isPresenting(in: window) {
      try await Task.sleep(for: .milliseconds(20))
    }

    flag.showsField = false
    flag.isPresented = false
    for _ in 0 ..< 50 where LensDialogPresence.isPresenting(in: window) {
      try await Task.sleep(for: .milliseconds(20))
    }

    #expect(field.window == nil)
    #expect(window.firstResponder === window)
  }

  @Test(arguments: [true, false])
  func `a text field gets its caret back after one dialog led to another`(outerIsNext: Bool) async throws {
    let flag = PresentedFlag(isPresented: false)
    let window = try await windowShowingField(under: flag)
    defer { window.close() }
    let field = try #require(textField(in: window))
    try #require(window.makeFirstResponder(field))
    let caret = NSRange(location: 3, length: 0)
    field.currentEditor()?.selectedRange = caret
    let (first, next) = outerIsNext
      ? (\PresentedFlag.isPresented, \PresentedFlag.isOuterPresented)
      : (\PresentedFlag.isOuterPresented, \PresentedFlag.isPresented)

    flag[keyPath: first] = true
    let before = try #require(await dialogs(in: window, count: 1).first)
    flag[keyPath: first] = false
    flag[keyPath: next] = true
    for _ in 0 ..< 50 where before.superview != nil {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(await dialogs(in: window, count: 1).count == 1)
    #expect(field.currentEditor() == nil)

    flag[keyPath: next] = false
    #expect(await dialogs(in: window, count: 0).isEmpty)
    let editor = try #require(field.currentEditor())
    #expect(window.firstResponder === editor)
    #expect(editor.selectedRange == caret)
  }

  @Test(arguments: [true, false])
  func `a dialog that comes over another is on top and has the keys`(outerIsNext: Bool) async throws {
    let flag = PresentedFlag(isPresented: false)
    let window = try await windowShowingField(under: flag)
    defer { window.close() }
    let (first, next) = outerIsNext
      ? (\PresentedFlag.isPresented, \PresentedFlag.isOuterPresented)
      : (\PresentedFlag.isOuterPresented, \PresentedFlag.isPresented)
    flag[keyPath: first] = true
    let below = try #require(await dialogs(in: window, count: 1).first)

    flag[keyPath: next] = true
    let both = await dialogs(in: window, count: 2)
    #expect(both.count == 2)
    #expect(both.first === below)

    try pressEscape(in: window)
    #expect(flag[keyPath: first])
    #expect(!flag[keyPath: next])
    #expect(await dialogs(in: window, count: 1).first === below)
    try pressEscape(in: window)
    #expect(!flag[keyPath: first])
  }

  @Test
  func `a panel over every window counts as a dialog in each`() {
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }
    var changes = 0
    let observer = NotificationCenter.default.addObserver(
      forName: LensDialogPresence.didChangeNotification,
      object: nil,
      queue: .main,
    ) { _ in MainActor.assumeIsolated { changes += 1 } }
    defer { NotificationCenter.default.removeObserver(observer) }
    let panel = AlertPanel()

    panel.present(AlertContent(title: "Title", message: "Message", actions: []))
    #expect(LensDialogPresence.isPresenting(in: window))
    panel.dismiss()
    #expect(!LensDialogPresence.isPresenting(in: window))
    #expect(changes == 2)
  }

  @Test
  func `a dialog in a dark window draws dark`() async throws {
    let recorder = SchemeRecorder()
    let window = try await windowShowingDialog(
      appearance: .darkAqua,
      content: Color.clear.lensDialog(isPresented: .constant(true), onEscape: {
      }) { SchemeProbe(recorder: recorder) },
    )
    defer { window.close() }
    for _ in 0 ..< 50 where recorder.scheme != .dark {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(recorder.scheme == .dark)
  }

  @Test
  func `a dialog takes the app's color scheme over the page's`() async throws {
    let recorder = SchemeRecorder()
    let window = try await windowShowingDialog(
      appearance: .aqua,
      content: Color.clear
        .lensDialog(isPresented: .constant(true), onEscape: {
        }) { SchemeProbe(recorder: recorder) }
        .environment(\.colorScheme, .light)
        .environment(\.lensAppColorScheme, .dark),
    )
    defer { window.close() }
    for _ in 0 ..< 50 where recorder.scheme != .dark {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(recorder.scheme == .dark)
  }

  private func windowShowingAlert() async throws -> NSWindow {
    let content = Color.clear
      .frame(minWidth: 600, minHeight: 400)
      .lensAlert(isPresented: .constant(true)) {
        AlertContent(title: "Title", message: "Message", actions: [])
      }
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(rootView: content)
    window.orderFrontRegardless()
    for _ in 0 ..< 50 where dialogLayers(in: allViews(of: window)).isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    return window
  }

  private func windowShowingDialog(appearance: NSAppearance.Name, content: some View) async throws -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    window.contentViewController = NSHostingController(rootView: content.frame(minWidth: 600, minHeight: 400))
    window.orderFrontRegardless()
    for _ in 0 ..< 50 where dialogLayers(in: allViews(of: window)).isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    return window
  }

  private func windowShowingField(under flag: PresentedFlag) async throws -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(rootView: PresentedFlagHost(flag: flag))
    window.orderFrontRegardless()
    for _ in 0 ..< 50 where textField(in: window) == nil {
      try await Task.sleep(for: .milliseconds(20))
    }
    return window
  }

  private func textField(in window: NSWindow) -> NSTextField? {
    allViews(of: window).lazy.compactMap { $0 as? NSTextField }.first { $0.isEditable }
  }

  private func dialogs(in window: NSWindow, count: Int) async -> [NSView] {
    let frameView = window.contentView?.superview
    for _ in 0 ..< 50 where dialogLayers(in: frameView?.subviews ?? []).count != count {
      try? await Task.sleep(for: .milliseconds(20))
    }
    return dialogLayers(in: frameView?.subviews ?? [])
  }

  private func pressEscape(in window: NSWindow) throws {
    let event = try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "\u{1b}",
      charactersIgnoringModifiers: "\u{1b}",
      isARepeat: false,
      keyCode: 53,
    ))
    NSApplication.shared.sendEvent(event)
  }

  private func dialogLayers(in views: [NSView]) -> [NSView] {
    views.filter { String(describing: type(of: $0)).contains("DialogHostingView") }
  }

  private func allViews(of window: NSWindow) -> [NSView] {
    var views = [NSView]()
    var queue = window.contentView?.superview.map { [$0] } ?? []
    while let view = queue.popLast() {
      views.append(view)
      queue.append(contentsOf: view.subviews)
    }
    return views
  }
}

@Observable
private final class PresentedFlag {
  var isPresented: Bool
  var isOuterPresented = false
  var showsField = true
  var text = "Checkout"

  init(isPresented: Bool = true) {
    self.isPresented = isPresented
  }
}

private struct PresentedFlagHost: View {
  @Bindable var flag: PresentedFlag

  var body: some View {
    VStack {
      if flag.showsField {
        TextField("Name", text: $flag.text)
      }
    }
    .frame(minWidth: 600, minHeight: 400)
    .lensAlert(isPresented: $flag.isPresented) {
      AlertContent(title: "Title", message: "Message", actions: [])
    }
    .lensAlert(isPresented: $flag.isOuterPresented) {
      AlertContent(title: "Outer", message: "Message", actions: [])
    }
  }
}

@MainActor
private final class SchemeRecorder {
  var scheme: ColorScheme?
}

private struct SchemeProbe: View {
  @Environment(\.colorScheme) private var colorScheme
  let recorder: SchemeRecorder

  var body: some View {
    Color.clear
      .frame(width: 100, height: 100)
      .onChange(of: colorScheme, initial: true) { recorder.scheme = colorScheme }
  }
}
