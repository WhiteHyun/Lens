import AppKit
import SwiftUI

// SwiftUI: DragGesture doesn't get two-finger scroll phases on macOS.
struct PeekBackInput: NSViewRepresentable {
  enum Input {
    case begin
    case delta(CGSize)
    case end(cancelled: Bool)
  }

  let send: (Input) -> Bool

  func makeNSView(context _: Context) -> Receiver {
    Receiver()
  }

  func updateNSView(_ view: Receiver, context _: Context) {
    view.send = send
  }

  static func dismantleNSView(_ view: Receiver, coordinator _: ()) {
    view.stop()
  }

  final class Receiver: NSView {
    var send: ((Input) -> Bool)?
    private var token: Any?
    private var tracking = false
    private var isBack = false

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    override func viewDidMoveToWindow() {
      stop()
      guard let window else { return }
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(cancelSwipe),
        name: NSWindow.didResignKeyNotification,
        object: window,
      )
      token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
        guard let self, let window = self.window, event.window === window, window.isKeyWindow else { return event }
        return handle(event) ? nil : event
      }
    }

    func stop() {
      NotificationCenter.default.removeObserver(self)
      if let token {
        NSEvent.removeMonitor(token)
      }
      token = nil
      tracking = false
    }

    @objc
    private func cancelSwipe() {
      guard tracking else { return }
      tracking = false
      _ = send?(.end(cancelled: true))
    }

    private func handle(_ event: NSEvent) -> Bool {
      if !event.momentumPhase.isEmpty {
        return isBack
      }
      guard event.hasPreciseScrollingDeltas, !event.phase.isEmpty else { return false }
      if event.phase.contains(.began) {
        isBack = false
        tracking = bounds.contains(convert(event.locationInWindow, from: nil))
        guard tracking else { return false }
        _ = send?(.begin)
      }
      guard tracking else { return false }
      if event.phase.contains(.cancelled) || event.phase.contains(.ended) {
        tracking = false
        _ = send?(.end(cancelled: event.phase.contains(.cancelled)))
      } else {
        let dx = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        let delta = CGSize(width: dx, height: event.scrollingDeltaY)
        isBack = send?(.delta(delta)) ?? false
      }
      return isBack
    }
  }
}
