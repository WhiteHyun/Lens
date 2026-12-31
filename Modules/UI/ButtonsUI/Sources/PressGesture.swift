import AppKit
import SwiftUI

public struct Press {
  public let modifiers: EventModifiers
  public let clickCount: Int
  fileprivate let converter: NSGestureRecognizerRepresentableCoordinateSpaceConverter

  public func location(in space: some CoordinateSpaceProtocol) -> CGPoint {
    converter.location(in: space)
  }
}

extension View {
  public func onPress(
    _ pressed: @escaping (Press) -> Void,
    clicked: @escaping (Press) -> Void = { _ in
    },
    ended: @escaping () -> Void = {
    },
  ) -> some View {
    modifier(PressListener(pressed: pressed, clicked: clicked, ended: ended))
  }
}

private struct PressListener: ViewModifier {
  let pressed: (Press) -> Void
  let clicked: (Press) -> Void
  let ended: () -> Void
  @Environment(\.isEnabled) private var isEnabled

  func body(content: Content) -> some View {
    content
      .gesture(PressGesture(pressed: isEnabled ? pressed : nil, clicked: clicked, ended: ended))
      .allowsWindowActivationEvents()
  }
}

private struct PressGesture: NSGestureRecognizerRepresentable {
  let pressed: ((Press) -> Void)?
  let clicked: (Press) -> Void
  let ended: () -> Void

  func makeNSGestureRecognizer(context _: Context) -> PressRecognizer {
    PressRecognizer()
  }

  func updateNSGestureRecognizer(_ recognizer: PressRecognizer, context: Context) {
    recognizer.pressed = pressed
    recognizer.clicked = clicked
    recognizer.ended = ended
    recognizer.converter = context.converter
  }
}

private final class PressRecognizer: NSGestureRecognizer {
  private static let reach: CGFloat = 5

  var pressed: ((Press) -> Void)?
  var clicked: (Press) -> Void = { _ in
  }

  var ended: () -> Void = {
  }

  var converter: NSGestureRecognizerRepresentableCoordinateSpaceConverter?

  private var start: CGPoint?
  private var press: Press?
  private var place: CGPoint = .zero

  init() {
    super.init(target: nil, action: nil)
    delaysPrimaryMouseButtonEvents = false
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func location(in view: NSView?) -> NSPoint {
    view?.convert(place, from: nil) ?? place
  }

  override func mouseDown(with event: NSEvent) {
    guard let pressed, let converter, !event.modifierFlags.contains(.control) else {
      state = .failed
      return
    }
    let press = Press(
      modifiers: EventModifiers(event.modifierFlags),
      clickCount: event.clickCount,
      converter: converter,
    )
    place = event.locationInWindow
    start = place
    self.press = press
    pressed(press)
  }

  override func mouseDragged(with event: NSEvent) {
    pointerMoved(to: event.locationInWindow)
  }

  override func mouseUp(with event: NSEvent) {
    pointerMoved(to: event.locationInWindow)
    if let press {
      clicked(press)
    }
    state = .failed
  }

  override func mouseCancelled(with _: NSEvent) {
    state = .failed
  }

  override func reset() {
    super.reset()
    guard start != nil else { return }
    start = nil
    press = nil
    ended()
  }

  private func pointerMoved(to place: CGPoint) {
    self.place = place
    if let start, hypot(place.x - start.x, place.y - start.y) > Self.reach {
      press = nil
    }
  }
}

extension EventModifiers {
  fileprivate init(_ flags: NSEvent.ModifierFlags) {
    self = []
    if flags.contains(.command) {
      insert(.command)
    }
    if flags.contains(.shift) {
      insert(.shift)
    }
    if flags.contains(.option) {
      insert(.option)
    }
  }
}
