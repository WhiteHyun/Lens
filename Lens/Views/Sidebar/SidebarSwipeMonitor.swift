import AppKit

@MainActor
final class SidebarSwipeMonitor {
  var window: NSWindow?
  var sidebarFrame: CGRect = .zero
  var isSidebarVisible = true
  var isEligible: () -> Bool = { false }
  var onOutput: (SpaceSwipeGestureModel.Output) -> Void = { _ in
  }

  private var model: SpaceSwipeGestureModel = .init()
  private var monitor: Any?

  func install() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
      self?.process(event)
      return event
    }
  }

  func remove() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
  }

  isolated deinit {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
  }

  private func process(_ event: NSEvent) {
    guard
      let window,
      event.window === window,
      isSidebarVisible,
      isEligible(),
      sidebarFrame.contains(location(of: event, in: window))
    else {
      if let output = model.interrupt(at: ProcessInfo.processInfo.systemUptime) {
        onOutput(output)
      }
      return
    }
    guard let gestureEvent = Self.gestureEvent(for: event) else { return }
    if let output = model.handle(gestureEvent, trackingWidth: sidebarFrame.width) {
      onOutput(output)
    }
  }

  private static func gestureEvent(for event: NSEvent) -> SpaceSwipeGestureModel.Event? {
    if event.momentumPhase != [] {
      return .init(
        phase: .changed,
        deltaX: event.scrollingDeltaX,
        deltaY: event.scrollingDeltaY,
        isMomentum: true,
        timestamp: event.timestamp,
      )
    }
    let phase: SpaceSwipeGestureModel.Phase? =
      switch event.phase {
      case .began: .began
      case .changed: .changed
      case .ended: .ended
      case .cancelled: .cancelled
      default: nil
      }

    guard let phase else { return nil }
    return .init(
      phase: phase,
      deltaX: event.scrollingDeltaX,
      deltaY: event.scrollingDeltaY,
      timestamp: event.timestamp,
    )
  }

  private func location(of event: NSEvent, in window: NSWindow) -> CGPoint {
    let point = event.locationInWindow
    let height = window.contentView?.bounds.height ?? window.frame.height
    return CGPoint(x: point.x, y: height - point.y)
  }
}

@MainActor
final class ShellSpaceDisplayLink {
  private var link: CADisplayLink?
  private var startTime = 0.0
  private var advance: ((TimeInterval) -> Bool)?

  func start(in view: NSView, advance: @escaping (TimeInterval) -> Bool) {
    stop()
    self.advance = advance
    startTime = CACurrentMediaTime()
    let link = view.displayLink(target: self, selector: #selector(tick))
    self.link = link
    link.add(to: .main, forMode: .common)
  }

  func stop() {
    link?.invalidate()
    link = nil
    advance = nil
  }

  @objc
  private func tick(_ link: CADisplayLink) {
    guard link === self.link else { return }
    if advance?(link.targetTimestamp - startTime) != false {
      stop()
    }
  }
}
