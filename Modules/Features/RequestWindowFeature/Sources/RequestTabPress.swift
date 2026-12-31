import AlertUI
import AppKit
import MotionUI
import SwiftUI

struct RequestTabPress: NSViewRepresentable {
  let drag: RequestTabDragController
  let spot: (CGFloat) -> RequestTabLayout.Spot?
  let pointerMoved: (CGFloat?) -> Void
  let markHeld: (UUID?) -> Void
  let perform: (RequestTabCommand, UUID) -> Void
  let dragFinished: () -> Void

  func makeNSView(context _: Context) -> RequestTabPressView {
    RequestTabPressView(drag: drag)
  }

  func updateNSView(_ view: RequestTabPressView, context: Context) {
    view.spot = spot
    view.pointerMoved = pointerMoved
    view.markHeld = markHeld
    view.perform = perform
    view.isEnabled = context.environment.isEnabled
    drag.reduceMotion = context.environment.accessibilityReduceMotion
    drag.moved = { perform(.move(to: $1), $0) }
    drag.finished = dragFinished
  }

  static func dismantleNSView(_ view: RequestTabPressView, coordinator _: ()) {
    view.stop()
  }
}

final class RequestTabPressView: NSView {
  private static let middleButton = 2
  private static let escapeKeyCode: UInt16 = 53

  let drag: RequestTabDragController
  var spot: (CGFloat) -> RequestTabLayout.Spot? = { _ in nil }
  var pointerMoved: (CGFloat?) -> Void = { _ in }
  var markHeld: (UUID?) -> Void = { _ in }
  var perform: (RequestTabCommand, UUID) -> Void = { _, _ in }
  var isEnabled = true

  private var pressed: RequestTabLayout.Spot?
  private var lastTitle: UUID?
  private var edgeScroll: EdgeScroll = .init(zone: 24)
  private var link: CADisplayLink?
  private var monitor: Any?

  init(drag: RequestTabDragController) {
    self.drag = drag
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  isolated deinit {
    stopFollowing()
  }

  override var isFlipped: Bool {
    true
  }

  override var mouseDownCanMoveWindow: Bool {
    false
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      stop()
    }
  }

  func stop() {
    stopFollowing()
    drag.finish()
  }

  override func hitTest(_: NSPoint) -> NSView? {
    guard isEnabled, let event = NSApp.currentEvent, event.window === window else { return nil }
    let isPress =
      switch event.type {
      case .leftMouseDown: !event.modifierFlags.contains(.control)
      case .otherMouseDown: event.buttonNumber == Self.middleButton
      default: false
      }
    return isPress && spot(under: event) != nil ? self : nil
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    event.flatMap(spot(under:))?.part == .title
  }

  override func mouseDown(with event: NSEvent) {
    drag.finish()
    guard let spot = spot(under: event) else { return super.mouseDown(with: event) }
    pointerMoved(place(of: event))
    let firstTitle = lastTitle
    lastTitle = nil
    if event.clickCount == 2, let firstTitle {
      perform(.rename, firstTitle)
      return
    }
    pressed = spot
    switch spot.part {
    case .title:
      lastTitle = spot.id
      drag.titlePressed(spot.id, at: point(of: event))
      perform(.select, spot.id)

    case .mark:
      markHeld(spot.id)
    }
  }

  override func mouseDragged(with event: NSEvent) {
    guard let pressed else { return }
    if !drag.isFollowing {
      pointerMoved(place(of: event))
    }
    switch pressed.part {
    case .title:
      if !drag.isFollowing, let window, LensDialogPresence.isPresenting(in: window) {
        return drag.dragCancelled()
      }
      drag.pointerMoved(to: point(of: event))
      if drag.isFollowing {
        follow()
      }

    case .mark:
      markHeld(spot(under: event) == pressed ? pressed.id : nil)
    }
  }

  override func mouseUp(with event: NSEvent) {
    guard let pressed else { return }
    self.pressed = nil
    switch pressed.part {
    case .title:
      if drag.isFollowing {
        drag.pointerMoved(to: point(of: event))
        pointerMoved(place(of: event))
      }
      drag.pointerReleased()
      stopFollowing()

    case .mark:
      markHeld(nil)
      if spot(under: event) == pressed {
        perform(.close, pressed.id)
      }
    }
  }

  override func otherMouseDown(with event: NSEvent) {
    drag.finish()
    guard event.buttonNumber == Self.middleButton, let spot = spot(under: event) else {
      return super.otherMouseDown(with: event)
    }
    pointerMoved(place(of: event))
    pressed = spot
    lastTitle = nil
  }

  override func otherMouseUp(with event: NSEvent) {
    guard event.buttonNumber == Self.middleButton, let pressed else { return super.otherMouseUp(with: event) }
    self.pressed = nil
    if spot(under: event)?.id == pressed.id {
      perform(.close, pressed.id)
    }
  }

  private func point(of event: NSEvent) -> CGPoint {
    convert(event.locationInWindow, from: nil)
  }

  private func place(of event: NSEvent) -> CGFloat? {
    let point = point(of: event)
    return bounds.contains(point) ? point.x : nil
  }

  private func spot(under event: NSEvent) -> RequestTabLayout.Spot? {
    place(of: event).flatMap(spot)
  }

  private func follow() {
    guard link == nil else { return }
    lastTitle = nil
    edgeScroll = EdgeScroll(zone: 24)
    let link = displayLink(target: self, selector: #selector(frameWillShow))
    link.add(to: .main, forMode: .common)
    self.link = link
    monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] event in
      guard let self, drag.isFollowing else { return event }
      if event.type == .keyDown, event.keyCode == Self.escapeKeyCode {
        putBack()
      }
      return nil
    }
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(putBack), name: NSWindow.didResignKeyNotification, object: window)
    center.addObserver(self, selector: #selector(dialogChanged), name: LensDialogPresence.didChangeNotification, object: nil)
  }

  private func stopFollowing() {
    link?.invalidate()
    link = nil
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    let center = NotificationCenter.default
    center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    center.removeObserver(self, name: LensDialogPresence.didChangeNotification, object: nil)
  }

  @objc
  private func putBack() {
    drag.dragCancelled()
    stopFollowing()
  }

  @objc
  private func dialogChanged() {
    if let window, LensDialogPresence.isPresenting(in: window) {
      putBack()
    }
  }

  @objc
  private func frameWillShow(_ link: CADisplayLink) {
    guard drag.isFollowing else { return stopFollowing() }
    scroll(at: link.timestamp, frames: (link.targetTimestamp - link.timestamp) * 60)
  }

  func scroll(at time: TimeInterval, frames: Double) {
    let step = edgeScroll.step(pointer: drag.pointer, length: bounds.width, at: time)
    guard step != 0, let scrollView = drag.scrollView else { return }
    let clip = scrollView.contentView
    let bounds = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: step * frames, dy: 0))
    clip.scroll(to: bounds.origin)
    scrollView.reflectScrolledClipView(clip)
  }
}

struct RequestTabScrollProbe: NSViewRepresentable {
  let drag: RequestTabDragController

  func makeNSView(context _: Context) -> ProbeView {
    ProbeView(drag: drag)
  }

  func updateNSView(_: ProbeView, context _: Context) {
  }

  final class ProbeView: NSView {
    private let drag: RequestTabDragController

    init(drag: RequestTabDragController) {
      self.drag = drag
      super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      drag.scrollView = enclosingScrollView
    }
  }
}
