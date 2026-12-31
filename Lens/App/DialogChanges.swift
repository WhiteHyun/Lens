import AlertUI
import AppKit
import Observation

@Observable
final class DialogChanges: NSObject {
  private(set) var count = 0

  init(center: NotificationCenter = .default) {
    super.init()
    let names = [
      LensDialogPresence.didChangeNotification,
      NSWindow.willBeginSheetNotification,
      NSWindow.didEndSheetNotification,
    ]
    for name in names {
      center.addObserver(self, selector: #selector(dialogChanged), name: name, object: nil)
    }
  }

  @objc
  private func dialogChanged() {
    Task { count += 1 }
  }
}
