import AppKit

final class MainWindowDouble: NSWindow {
  var isInFront = true
  var hasSheet = false
  private let sheetDouble: NSWindow = .init()

  init() {
    super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    isReleasedWhenClosed = false
  }

  override var isMainWindow: Bool {
    isInFront
  }

  override var isVisible: Bool {
    isInFront
  }

  override var attachedSheet: NSWindow? {
    hasSheet ? sheetDouble : nil
  }
}
