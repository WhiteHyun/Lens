import AlertUI
import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI
import WorkspaceChromeUI

struct SpaceManagerKeyboard: ViewModifier {
  let keys: SpaceManagerKeys
  let window: NSWindow?
  let page: PageKeyboard
  let isInFront: () -> Bool
  let escapePressed: () -> Void

  func body(content: Content) -> some View {
    content
      .onChange(of: window, initial: true) { _, window in windowChanged(window) }
      .onDisappear { keys.stop() }
  }

  private func windowChanged(_ window: NSWindow?) {
    if let window {
      keys.take(in: window, isInFront: isInFront, escapePressed: escapePressed)
    } else if page.isMoving {
      keys.forget()
    } else {
      Task { await keys.giveBack() }
    }
  }
}

struct SpaceManagerPage: ViewModifier {
  let keys: SpaceManagerKeys

  func body(content: Content) -> some View {
    content.disabled(keys.coversPage)
  }
}

@MainActor
@Observable
final class SpaceManagerKeys {
  private(set) var coversPage = false
  @ObservationIgnored private var cover: Task<Void, Never>?
  @ObservationIgnored private var monitor: Any?
  @ObservationIgnored private var place: KeyboardPlace?
  @ObservationIgnored private weak var window: NSWindow?
  private let slide: Duration

  init(slide: Duration = .milliseconds(350)) {
    self.slide = slide
  }

  private var isAsking: Bool {
    guard monitor == nil, let window else { return false }
    return LensDialogPresence.isPresenting(in: window)
  }

  func take(in window: NSWindow, isInFront: @escaping () -> Bool = { true }, escapePressed: @escaping () -> Void) {
    stop()
    self.window = window
    place = KeyboardPlace(in: window) ?? place
    window.makeFirstResponder(nil)
    cover = Task { [weak self, slide] in
      try? await Task.sleep(for: slide)
      guard !Task.isCancelled else { return }
      self?.coversPage = true
    }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
      guard let window, isInFront() else { return event }
      if Self.isEscape(event, in: window) {
        escapePressed()
        return nil
      }
      if Self.isTab(event, in: window) {
        window.makeFirstResponder(nil)
        return nil
      }
      return event
    }
  }

  func giveBack() async {
    stop()
    await place?.giveBack { monitor == nil && !isAsking }
    while isAsking, !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(50))
      await place?.giveBack { monitor == nil && !isAsking }
    }
    if monitor == nil {
      place = nil
    }
  }

  func forget() {
    stop()
    place = nil
  }

  func stop() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    cover?.cancel()
    coversPage = false
  }

  isolated deinit {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
  }

  static func isEscape(_ event: NSEvent, in window: NSWindow) -> Bool {
    event.keyCode == kVK_Escape && event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
      && isForManager(event, in: window) && (window.firstResponder as? NSText)?.isFieldEditor != true
  }

  static func isTab(_ event: NSEvent, in window: NSWindow) -> Bool {
    event.keyCode == kVK_Tab && event.modifierFlags.isDisjoint(with: [.command, .control, .option])
      && isForManager(event, in: window) && !NSApp.isFullKeyboardAccessEnabled
  }

  private static func isForManager(_ event: NSEvent, in window: NSWindow) -> Bool {
    event.window === window && window.attachedSheet == nil && !LensDialogPresence.isPresenting(in: window)
  }
}
