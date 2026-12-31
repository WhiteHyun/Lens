import AppKit
import SwiftUI

extension View {
  public func standsInForMessageField(
    takesKeyboard: Bool,
    requests: Int,
    keyboardChanged: @escaping @MainActor (Bool) -> Void,
  ) -> some View {
    background {
      MessageStandIn(takesKeyboard: takesKeyboard, requests: requests, keyboardChanged: keyboardChanged)
        .accessibilityHidden(true)
    }
  }
}

private struct MessageStandIn: NSViewRepresentable {
  let takesKeyboard: Bool
  let requests: Int
  let keyboardChanged: @MainActor (Bool) -> Void

  func makeNSView(context _: Context) -> MessageStandInView {
    let view = MessageStandInView()
    view.requests = requests
    view.keyboardChanged = keyboardChanged
    if takesKeyboard {
      view.takeKeyboard()
    }
    return view
  }

  func updateNSView(_ view: MessageStandInView, context _: Context) {
    view.keyboardChanged = keyboardChanged
    if view.requests != requests {
      view.requests = requests
      view.takeKeyboard()
    }
  }
}

public final class MessageStandInView: NSControl {
  fileprivate var requests = 0
  fileprivate var keyboardChanged: (@MainActor (Bool) -> Void)?

  public override var acceptsFirstResponder: Bool {
    true
  }

  public override func hitTest(_: NSPoint) -> NSView? {
    nil
  }

  public override func becomeFirstResponder() -> Bool {
    keyboardChanged?(true)
    return true
  }

  public override func resignFirstResponder() -> Bool {
    keyboardChanged?(false)
    return true
  }

  public override func keyDown(with event: NSEvent) {
    guard !["\r", "\u{3}"].contains(event.charactersIgnoringModifiers) else { return }
    super.keyDown(with: event)
  }

  // SwiftUI: is still putting the view in place, so this waits a turn.
  fileprivate func takeKeyboard() {
    Task { [weak self] in
      guard let self, let window else { return }
      window.makeFirstResponder(self)
    }
  }
}
