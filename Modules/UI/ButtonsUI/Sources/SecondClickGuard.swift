import AppKit

@MainActor
public final class SecondClickGuard {
  public static let shared: SecondClickGuard = .init()

  static let reach: CGFloat = 6

  private var monitor: Any?
  private var isPressKeptBack = false

  init() {
  }

  public func start() {
    guard
      let click = NSApplication.shared.currentEvent, click.type == .leftMouseUp,
      let place = Self.place(of: click)
    else { return }
    stop()
    let end = click.timestamp + NSEvent.doubleClickInterval
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
      self.keepsBack(event, from: place, until: end) ? nil : event
    }
  }

  private func keepsBack(_ event: NSEvent, from place: CGPoint, until end: TimeInterval) -> Bool {
    guard event.type == .leftMouseDown else { return isPressKeptBack }
    guard event.timestamp <= end else {
      stop()
      return false
    }
    isPressKeptBack = Self.place(of: event).map { click in
      abs(click.x - place.x) <= Self.reach && abs(click.y - place.y) <= Self.reach
    } ?? false
    return isPressKeptBack
  }

  private func stop() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    isPressKeptBack = false
  }

  private static func place(of event: NSEvent) -> CGPoint? {
    event.window?.convertPoint(toScreen: event.locationInWindow)
  }
}
