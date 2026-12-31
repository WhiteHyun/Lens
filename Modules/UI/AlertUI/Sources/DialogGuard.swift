import AppKit
import SwiftUI

@MainActor
@Observable
final class DialogGuard {
  nonisolated static let duration: Duration = .seconds(1)

  private(set) var isOn = false
  @ObservationIgnored private var expiry: Task<Void, Never>?

  func begin(on clock: any Clock<Duration>) {
    isOn = true
    expiry?.cancel()
    expiry = Task { [weak self] in
      try? await clock.sleep(for: Self.duration)
      guard !Task.isCancelled else { return }
      self?.isOn = false
    }
  }

  func end() {
    expiry?.cancel()
    isOn = false
  }

  func holdsBack(_ event: NSEvent) -> Bool {
    DialogKey(event) != nil && (isOn || event.isARepeat)
  }
}

enum DialogKey {
  case escape
  case `return`

  init?(_ event: NSEvent) {
    switch event.keyCode {
    case 53: self = .escape
    case 36, 76: self = .return
    case _ where event.isCommandPeriod: self = .escape
    default: return nil
    }
  }
}

extension NSEvent {
  public var isCommandPeriod: Bool {
    type == .keyDown && charactersIgnoringModifiers == "."
      && modifierFlags.intersection([.command, .control, .option]) == .command
  }
}

extension EnvironmentValues {
  @Entry var dialogGuardClock: any Clock<Duration> = ContinuousClock()
}
