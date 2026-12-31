import AppKit
import Carbon.HIToolbox
import LensFoundation
import ProxyEngine

@MainActor
final class TrafficShortcutMonitor {
  weak var window: NSWindow?
  var addMarker: (() -> Bool)?
  var onPaste: ((String) -> Void)?

  private var monitor: Any?

  func install() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      self?.consume(event) == true ? nil : event
    }
  }

  func remove() {
    onPaste = nil
    addMarker = nil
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

  private func consume(_ event: NSEvent) -> Bool {
    guard
      let window, event.window === window,
      window.attachedSheet == nil, !(window.firstResponder is NSText)
    else { return false }
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if Self.isMarkerShortcut(flags: flags, key: event.charactersIgnoringModifiers, keyCode: event.keyCode) {
      return event.isARepeat || addMarker?() == true
    }
    guard
      let onPaste, flags == .command,
      event.charactersIgnoringModifiers?.lowercased() == "v",
      let text = NSPasteboard.general.string(forType: .string),
      CurlCommandParser.looksLikeCurl(text)
    else { return false }
    onPaste(text)
    return true
  }

  static func isMarkerShortcut(flags: NSEvent.ModifierFlags, key: String?, keyCode: UInt16) -> Bool {
    guard flags.subtracting(.capsLock) == [.control, .option] else { return false }
    if let key, key.first?.isASCII == true {
      return key.lowercased() == "m"
    }
    return keyCode == kVK_ANSI_M
  }
}
