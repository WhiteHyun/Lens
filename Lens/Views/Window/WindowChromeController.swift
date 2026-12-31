import AppKit

// AppKit: brings the traffic-light buttons back, so they are hidden again.
@MainActor
final class WindowChromeController {
  private weak var window: NSWindow?
  private var observers: [any NSObjectProtocol] = []

  func attach(to window: NSWindow) {
    guard window !== self.window else {
      applyChrome()
      return
    }
    teardown()
    self.window = window
    applyChrome()
    DispatchQueue.main.async { [weak self] in self?.applyChrome() }

    let center = NotificationCenter.default
    for name in [
      NSWindow.didBecomeKeyNotification,
      NSWindow.didBecomeMainNotification,
      NSWindow.didChangeScreenNotification,
    ] {
      let token = center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.applyChrome() }
      }
      observers.append(token)
    }
  }

  private func applyChrome() {
    hideNativeButtons()
    applyTransparency()
  }

  private func applyTransparency() {
    guard let window else { return }
    window.isOpaque = false
    window.backgroundColor = .clear
  }

  private func hideNativeButtons() {
    guard let window else { return }
    for button: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
      window.standardWindowButton(button)?.isHidden = true
    }
  }

  private func teardown() {
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
  }
}
