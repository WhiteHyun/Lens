import AlertUI
import Foundation
import LensFoundation
import ProxyEngine

@MainActor
final class ProxyDevicePrompt {
  private let present: (AlertContent) -> Void
  private let dismiss: () -> Void
  private var asked: ProxyDevice?

  convenience init() {
    let panel = AlertPanel()
    self.init(present: { panel.present($0) }, dismiss: { panel.dismiss() })
  }

  init(present: @escaping (AlertContent) -> Void, dismiss: @escaping () -> Void) {
    self.present = present
    self.dismiss = dismiss
  }

  func ask(about waiting: [ProxyDevice], answer: @escaping @MainActor (ProxyDevice, _ allows: Bool) -> Void) {
    if let asked {
      guard !waiting.contains(asked) else { return }
      dismiss()
      self.asked = nil
    }
    guard let device = waiting.first else { return }
    asked = device
    present(.proxyDevice(device) { allows in answer(device, allows) })
  }
}

extension AlertContent {
  static func proxyDevice(_ device: ProxyDevice, answer: @escaping @MainActor (_ allows: Bool) -> Void) -> Self {
    let title =
      if let platform = device.platform {
        String(localized: "\(platform.localizedName()) wants to use Lens’s proxy")
      } else {
        String(localized: "A device wants to use Lens’s proxy")
      }
    return Self(
      title: title,
      message: String(localized: """
        Its address is \(device.address). Allow it only if it’s yours: its traffic then goes through this Mac, and \
        it can reach the networks this Mac is on.
        """),
      actions: [
        AlertAction(title: "Deny", role: .secondary, shortcut: .cancel) { answer(false) },
        AlertAction(title: "Allow", role: .primary) { answer(true) },
      ],
      opensByItself: true,
    )
  }
}
