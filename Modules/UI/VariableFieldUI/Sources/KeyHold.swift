import AppKit

final class KeyHold {
  static let limit: Duration = .seconds(1)

  private var monitor: Any?
  private var events: [NSEvent] = []
  private var timeout: Task<Void, Never>?

  func start(in window: NSWindow, giveUp: @escaping () -> Void) {
    guard monitor == nil else { return }
    let kinds: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
    monitor = NSEvent.addLocalMonitorForEvents(matching: kinds) { [weak self, weak window] event in
      guard let self, event.window === window else { return event }
      events.append(event)
      return nil
    }
    timeout = Task {
      try? await Task.sleep(for: Self.limit)
      if !Task.isCancelled {
        giveUp()
      }
    }
  }

  func stop() {
    timeout?.cancel()
    timeout = nil
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    for event in events.reversed() {
      NSApplication.shared.postEvent(event, atStart: true)
    }
    events = []
  }
}
