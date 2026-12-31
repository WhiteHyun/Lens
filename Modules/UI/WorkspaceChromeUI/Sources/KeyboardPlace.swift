import AppKit
import SwiftUI
import WebKit

public struct KeyboardPlace {
  private weak var window: NSWindow?
  private weak var view: NSView?
  private let selection: NSRange?

  private static let attempts = 50
  private static let interval: Duration = .milliseconds(10)

  public init?(in window: NSWindow) {
    guard let view = window.keyboardView, view.takesKeys else { return nil }
    self.window = window
    self.view = view
    selection = (view as? NSControl)?.currentEditor()?.selectedRange
  }

  public func giveBack(while isWanted: () -> Bool = { true }) async {
    let cover = window?.keyboardView
    for _ in 0 ..< Self.attempts {
      guard let window, let view, view.isShowing(in: window), isWanted() else { return }
      let holder = window.keyboardView
      if holder === view {
        return
      }
      if holder == nil || holder === cover, take(view, in: window) {
        return
      }
      try? await Task.sleep(for: Self.interval)
      guard !Task.isCancelled else { return }
    }
  }

  private func take(_ view: NSView, in window: NSWindow) -> Bool {
    if let standIn = view as? FocusStandInView {
      if standIn.takesInput {
        standIn.focus?.wrappedValue = true
      }
      return false
    }
    let control = view as? NSControl
    guard view.acceptsFirstResponder, control?.isEnabled != false else { return false }
    window.makeFirstResponder(view)
    guard window.keyboardView === view else { return false }
    if let selection, let editor = control?.currentEditor() {
      let end = (editor.string as NSString).length
      let start = min(selection.location, end)
      editor.selectedRange = NSRange(location: start, length: min(selection.length, end - start))
      editor.scrollRangeToVisible(editor.selectedRange)
    }
    return true
  }
}

extension NSWindow {
  var keyboardView: NSView? {
    if let editor = firstResponder as? NSTextView, editor.isFieldEditor {
      return editor.delegate as? NSView
    }
    guard let responder = firstResponder as? NSView else { return nil }
    if responder.takesKeys {
      return responder
    }
    return contentView?.focusedStandIn ?? (responder === contentView ? nil : responder)
  }
}

extension NSView {
  fileprivate var takesKeys: Bool {
    self is NSControl || self is NSText || self is WKWebView || self is FocusStandInView
  }

  fileprivate var focusedStandIn: FocusStandInView? {
    if let standIn = self as? FocusStandInView {
      return standIn.focus?.wrappedValue == true ? standIn : nil
    }
    for view in subviews {
      if let found = view.focusedStandIn {
        return found
      }
    }
    return nil
  }

  func isShowing(in window: NSWindow) -> Bool {
    self.window === window && !isHiddenOrHasHiddenAncestor
      && window.contentView?.frame.intersects(convert(bounds, to: nil)) == true
  }
}

extension View {
  public func holdsKeyboard(_ focus: FocusState<Bool>.Binding) -> some View {
    focused(focus)
      .background { FocusStandIn(focus: focus).accessibilityHidden(true) }
  }
}

private struct FocusStandIn: NSViewRepresentable {
  let focus: FocusState<Bool>.Binding

  func makeNSView(context _: Context) -> FocusStandInView {
    FocusStandInView()
  }

  func updateNSView(_ view: FocusStandInView, context: Context) {
    view.focus = focus
    view.takesInput = context.environment.isEnabled
  }
}

private final class FocusStandInView: NSView {
  var focus: FocusState<Bool>.Binding?
  var takesInput = true

  override func hitTest(_: NSPoint) -> NSView? {
    nil
  }
}
