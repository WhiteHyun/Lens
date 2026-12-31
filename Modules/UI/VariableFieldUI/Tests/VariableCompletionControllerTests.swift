import AppKit
import LensFoundation
import SwiftUI
import Testing
@testable import VariableFieldUI

@MainActor
struct VariableCompletionControllerTests {
  private func controller() -> VariableCompletionController {
    let controller = VariableCompletionController()
    controller.variables = Fixture.variables
    return controller
  }

  private func type(_ text: String, in textView: NSTextView, _ controller: VariableCompletionController) {
    textView.insertText(text, replacementRange: textView.selectedRange())
    controller.textDidChange(in: textView)
  }

  @Test
  func `typing two braces brings the list up with every name`() {
    let (textView, _) = Fixture.editor("Bearer ")
    let controller = controller()
    type("{", in: textView, controller)
    #expect(!controller.isShowing)
    type("{", in: textView, controller)
    #expect(controller.isShowing)
    #expect(controller.model.items.map(\.name) == ["baseUrl", "session", "token", "tokenExpiry"])
    #expect(controller.model.selected?.name == "baseUrl")
    controller.dismiss()
  }

  @Test
  func `what is typed narrows the list, and no match closes it`() {
    let (textView, _) = Fixture.editor("{{")
    let controller = controller()
    type("to", in: textView, controller)
    #expect(controller.model.items.map(\.name) == ["token", "tokenExpiry"])
    type("x", in: textView, controller)
    #expect(!controller.isShowing)
  }

  @Test
  func `Return writes the picked name and one undo takes it back`() {
    let (textView, _) = Fixture.editor("Bearer ")
    let controller = controller()
    type("{{to", in: textView, controller)
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    #expect(controller.handle(#selector(NSResponder.moveDown(_:))))
    #expect(controller.model.selected?.name == "tokenExpiry")
    #expect(controller.handle(#selector(NSResponder.insertNewline(_:))))
    #expect(textView.string == "Bearer {{tokenExpiry}}")
    #expect(textView.selectedRange() == NSRange(location: 22, length: 0))
    #expect(!controller.isShowing)

    textView.undoManager?.undo()
    #expect(textView.string == "Bearer {{to")
  }

  @Test
  func `Tab writes too, and braces already there are kept`() {
    let (textView, _) = Fixture.editor("{{}}")
    textView.setSelectedRange(NSRange(location: 2, length: 0))
    let controller = controller()
    type("tok", in: textView, controller)
    #expect(controller.isShowing)
    #expect(controller.handle(#selector(NSResponder.insertTab(_:))))
    #expect(textView.string == "{{token}}")
    #expect(textView.selectedRange() == NSRange(location: 9, length: 0))
  }

  @Test
  func `arrows stop at the ends`() {
    let (textView, _) = Fixture.editor()
    let controller = controller()
    type("{{", in: textView, controller)
    _ = controller.handle(#selector(NSResponder.moveUp(_:)))
    #expect(controller.model.selection == 0)
    for _ in 0 ..< 10 {
      _ = controller.handle(#selector(NSResponder.moveDown(_:)))
    }
    #expect(controller.model.selection == 3)
    controller.dismiss()
  }

  @Test
  func `Esc closes the list only, until the name changes`() {
    let (textView, _) = Fixture.editor()
    let controller = controller()
    type("{{to", in: textView, controller)
    #expect(controller.handle(#selector(NSResponder.cancelOperation(_:))))
    #expect(!controller.isShowing)
    #expect(textView.string == "{{to")
    controller.textDidChange(in: textView)
    #expect(!controller.isShowing)
    type("k", in: textView, controller)
    #expect(controller.isShowing)
    controller.dismiss()
  }

  @Test
  func `commands are the editor's while the list is closed`() {
    let (textView, _) = Fixture.editor("plain")
    let controller = controller()
    controller.textDidChange(in: textView)
    #expect(!controller.handle(#selector(NSResponder.insertNewline(_:))))
    #expect(!controller.handle(#selector(NSResponder.insertTab(_:))))
    #expect(!controller.handle(#selector(NSResponder.cancelOperation(_:))))
  }

  @Test
  func `moving the cursor closes the list and never opens it`() {
    let (textView, _) = Fixture.editor("{{to rest")
    let controller = controller()
    textView.setSelectedRange(NSRange(location: 4, length: 0))
    controller.selectionDidChange(in: textView)
    #expect(!controller.isShowing)

    type("k", in: textView, controller)
    #expect(controller.isShowing)
    textView.setSelectedRange(NSRange(location: 9, length: 0))
    controller.selectionDidChange(in: textView)
    #expect(!controller.isShowing)
  }

  @Test
  func `a selection, composed text or another first responder shows no list`() {
    let (textView, window) = Fixture.editor("{{to")
    let controller = controller()
    textView.setSelectedRange(NSRange(location: 2, length: 2))
    controller.textDidChange(in: textView)
    #expect(!controller.isShowing)

    textView.setSelectedRange(NSRange(location: 4, length: 0))
    textView.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 4, length: 0))
    controller.textDidChange(in: textView)
    #expect(!controller.isShowing)
    textView.unmarkText()

    window.makeFirstResponder(nil)
    controller.textDidChange(in: textView)
    #expect(!controller.isShowing)
  }

  @Test
  func `without variables nothing is listed`() {
    let (textView, _) = Fixture.editor()
    let controller = VariableCompletionController()
    type("{{", in: textView, controller)
    #expect(!controller.isShowing)
  }

  @Test
  func `the list is a child of the editor's window, under the braces`() throws {
    let (textView, window) = Fixture.editor("Bearer ")
    let controller = controller()
    type("{{", in: textView, controller)
    let frame = try #require(controller.panelFrame)
    #expect(frame.size == VariableCompletionList.size(forCount: 4))
    #expect(window.childWindows?.count == 1)
    let braces = textView.firstRect(forCharacterRange: NSRange(location: 7, length: 2), actualRange: nil)
    #expect(frame.maxY <= braces.minY)
    controller.dismiss()
    #expect(window.childWindows?.isEmpty != false)
  }

  @Test
  func `the pick stays in view past six rows`() {
    let model = VariableCompletionModel()
    model.show((0 ..< 10).map { VariableCandidate(name: "name\($0)", layer: .shared) })
    #expect(model.visibleItems.count == 6)
    for _ in 0 ..< 7 {
      model.moveSelection(by: 1)
    }
    #expect(model.selection == 7)
    #expect(model.firstVisible == 2)
    model.moveSelection(by: -7)
    #expect(model.firstVisible == 0)
    model.scroll(by: 100)
    #expect(model.firstVisible == 4)
    #expect(VariableCompletionList.size(forCount: 10) == VariableCompletionList.size(forCount: 6))
  }

  @Test
  func `a wheel moves a row a click, a trackpad a row for each row's height`() {
    let view = CompletionListView(model: VariableCompletionModel()) { _ in }
    #expect(view.rows(forScroll: -3, isPrecise: false) == 1)
    #expect(view.rows(forScroll: 0.5, isPrecise: false) == -1)
    #expect(view.rows(forScroll: 0, isPrecise: true) == 0)
    #expect(view.rows(forScroll: -20, isPrecise: true) == 0)
    #expect(view.rows(forScroll: -30, isPrecise: true) == 2)
    #expect(view.rows(forScroll: 26, isPrecise: true) == -1)
  }

  @Test
  func `the picked row takes the tint of the view the editor is in`() async throws {
    struct Probe: NSViewRepresentable {
      let onEnvironment: (EnvironmentValues) -> Void

      func makeNSView(context: Context) -> NSView {
        onEnvironment(context.environment)
        return NSView()
      }

      func updateNSView(_: NSView, context _: Context) {
      }
    }

    var captured: EnvironmentValues?
    let source = NSHostingView(
      rootView: Probe { captured = $0 }.tint(Color(red: 1, green: 0, blue: 0)).frame(width: 20, height: 20)
    )
    source.frame = NSRect(x: 0, y: 0, width: 20, height: 20)
    source.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(50))

    let model = VariableCompletionModel()
    model.show([VariableCandidate(name: "token", layer: .shared)])
    let list = CompletionListView(model: model) { _ in }
    let size = VariableCompletionList.size(forCount: 1)
    list.frame = NSRect(origin: .zero, size: size)
    list.environment = try #require(captured)
    let window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: 200, y: 500), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = list
    list.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(100))

    let bitmap = try #require(list.bitmapImageRepForCachingDisplay(in: list.bounds))
    list.cacheDisplay(in: list.bounds, to: bitmap)
    let color = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    #expect(color.redComponent > color.blueComponent + 0.05)
  }

  @Test
  func `a click finds its row`() {
    let inset = VariableCompletionList.inset
    let rowHeight = VariableCompletionList.rowHeight
    #expect(VariableCompletionList.row(atDistanceFromTop: inset + 1, firstVisible: 0, count: 3) == 0)
    #expect(VariableCompletionList.row(atDistanceFromTop: inset + rowHeight * 2.5, firstVisible: 2, count: 10) == 4)
    #expect(VariableCompletionList.row(atDistanceFromTop: inset + rowHeight * 3.5, firstVisible: 0, count: 3) == nil)
    #expect(VariableCompletionList.row(atDistanceFromTop: 1, firstVisible: 0, count: 3) == nil)
  }

  @Test
  func `the list goes under the braces, above them at the screen's bottom, and stays on screen`() {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let size = CGSize(width: 260, height: 100)
    let under = VariableCompletionPlacement.frame(
      size: size,
      anchor: CGRect(x: 300, y: 400, width: 14, height: 16),
      gap: 4,
      screen: screen,
    )
    #expect(under == CGRect(x: 288, y: 296, width: 260, height: 100))
    let above = VariableCompletionPlacement.frame(
      size: size,
      anchor: CGRect(x: 300, y: 50, width: 14, height: 16),
      gap: 4,
      screen: screen,
    )
    #expect(above.minY == 70)
    let atEdge = VariableCompletionPlacement.frame(
      size: size,
      anchor: CGRect(x: 950, y: 400, width: 14, height: 16),
      gap: 4,
      screen: screen,
    )
    #expect(atEdge.maxX == 992)
  }
}
