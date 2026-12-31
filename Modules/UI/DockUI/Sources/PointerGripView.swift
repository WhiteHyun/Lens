import AppKit
import SwiftUI

// AppKit: throws away keys pressed while a gesture has the button, so Esc would never come.
public final class PointerGripView: NSView {
  public enum Event: Equatable {
    case dragged(from: CGPoint, to: CGPoint)
    case letGo
    case takenBack
    case clicked(Int)
  }

  private enum Hold: Equatable {
    case none
    case pressed(CGPoint)
    case dragging(from: CGPoint)
    case takenBack
  }

  private static let dragDistance: CGFloat = 3
  private static let escapeKeyCode: UInt16 = 53

  public var axis: Axis?
  public var happened: (Event) -> Void = { _ in }

  private var hold: Hold = .none
  private var keys: Any?

  isolated deinit {
    stopListening()
  }

  public override var mouseDownCanMoveWindow: Bool {
    false
  }

  public override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
    true
  }

  public override func mouseDown(with event: NSEvent) {
    letGo()
    hold = .pressed(event.locationInWindow)
  }

  public override func mouseDragged(with event: NSEvent) {
    switch hold {
    case let .pressed(start):
      guard distance(from: start, to: event) >= Self.dragDistance else { return }
      hold = .dragging(from: start)
      listenForEscape()
      happened(.dragged(from: start, to: event.locationInWindow))

    case let .dragging(start):
      happened(.dragged(from: start, to: event.locationInWindow))

    case .none, .takenBack:
      break
    }
  }

  public override func mouseUp(with event: NSEvent) {
    let isClick =
      if case .pressed = hold {
        event.clickCount > 0
      } else {
        false
      }
    letGo()
    if isClick {
      happened(.clicked(event.clickCount))
    }
  }

  public override func mouseCancelled(with _: NSEvent) {
    letGo()
  }

  private func distance(from start: CGPoint, to event: NSEvent) -> CGFloat {
    let place = event.locationInWindow
    return switch axis {
    case .horizontal: abs(place.x - start.x)
    case .vertical: abs(place.y - start.y)
    case nil: hypot(place.x - start.x, place.y - start.y)
    }
  }

  private func letGo() {
    let last = hold
    forget()
    if case .dragging = last {
      happened(.letGo)
    }
  }

  public func forget() {
    hold = .none
    stopListening()
  }

  var takesEscape: Bool {
    keys != nil
  }

  private func listenForEscape() {
    stopListening()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(keyboardLeft),
      name: NSWindow.didResignKeyNotification,
      object: window,
    )
    keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved]) { [weak self] event in
      if event.type == .mouseMoved {
        self?.letGo()
        return event
      }
      guard event.keyCode == Self.escapeKeyCode else { return event }
      self?.escapePressed()
      return nil
    }
  }

  @objc
  private func keyboardLeft(_: Notification) {
    letGo()
  }

  private func escapePressed() {
    guard case .dragging = hold else { return }
    hold = .takenBack
    happened(.takenBack)
  }

  private func stopListening() {
    NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    if let keys {
      NSEvent.removeMonitor(keys)
      self.keys = nil
    }
  }
}
