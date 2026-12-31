import AppKit
import OSLog
import SwiftUI

struct WindowDragHandle: NSViewRepresentable {
  var allowsZoom = true

  func makeNSView(context _: Context) -> DragView {
    DragView()
  }

  func updateNSView(_ view: DragView, context _: Context) {
    view.allowsZoom = allowsZoom
  }

  final class DragView: NSView {
    var allowsZoom = true

    override var mouseDownCanMoveWindow: Bool {
      false
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
      true
    }

    override func mouseDown(with event: NSEvent) {
      guard let window else { return }
      #if DEBUG
      trace("mouseDown", window: window)
      #endif
      if allowsZoom, event.clickCount == 2 {
        window.performZoom(nil)
      } else {
        window.performDrag(with: event)
      }
      #if DEBUG
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak window] in
        guard let self, let window else { return }
        trace("afterDrag", window: window)
      }
      #endif
    }

    #if DEBUG
    private func trace(_ phase: String, window: NSWindow) {
      guard ProcessInfo.processInfo.environment["LENS_WINDOW_DRAG_TRACE"] == "1" else { return }
      Logger(subsystem: "com.whitehyun.Lens", category: "WindowDrag")
        .notice("\(phase, privacy: .public) frame=\(String(describing: window.frame), privacy: .public)")
    }
    #endif
  }
}
