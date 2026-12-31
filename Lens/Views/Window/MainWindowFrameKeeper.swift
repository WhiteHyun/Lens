import AppKit

@MainActor
final class MainWindowFrameKeeper {
  static let defaultsKey = "mainWindow.frame"
  static let swiftUIDefaultsKey = "NSWindow Frame lens-main-AppWindow-1"

  private let defaults: UserDefaults
  private weak var window: NSWindow?
  private var observers: [any NSObjectProtocol] = []
  private var isSaving = false

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  var savedFrame: NSWindow.PersistableFrameDescriptor? {
    defaults.string(forKey: Self.defaultsKey) ?? defaults.string(forKey: Self.swiftUIDefaultsKey)
  }

  func windowRevealed(_ window: NSWindow) {
    let saved = savedFrame
    observe(window)
    isSaving = false
    DispatchQueue.main.async { [weak self, weak window] in
      guard let self, let window, window === self.window else { return }
      if let saved {
        window.setFrame(from: saved)
      } else if window.frameAutosaveName.isEmpty {
        window.center()
      }
      isSaving = true
      save()
    }
  }

  private func observe(_ window: NSWindow) {
    guard window !== self.window else { return }
    stopObserving()
    self.window = window
    let center = NotificationCenter.default
    for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
      observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.save() }
      })
    }
    observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.stopObserving() }
    })
  }

  private func stopObserving() {
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    window = nil
  }

  private func save() {
    guard isSaving, let window, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
    defaults.set(window.frameDescriptor, forKey: Self.defaultsKey)
  }
}
