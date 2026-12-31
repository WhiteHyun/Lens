import AppKit
import SwiftUI

struct HistoryMouseButtons: ViewModifier {
  let buttonPressed: (Int, NSWindow?) -> Bool
  @State private var monitor: Any?

  func body(content: Content) -> some View {
    content
      .onAppear { startListening() }
      .onDisappear { stopListening() }
  }

  private func startListening() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
      buttonPressed(event.buttonNumber, event.window) ? nil : event
    }
  }

  private func stopListening() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
  }
}
