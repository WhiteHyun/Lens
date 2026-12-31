import DesignTokens
import LensFoundation
import ProxyEngine
import SwiftUI
import TooltipUI

public struct RuleDeviceBadge: View {
  private let devices: [RuleDevice]
  private let choices: RuleDeviceChoices

  public init(devices: [RuleDevice], choices: RuleDeviceChoices) {
    self.devices = devices
    self.choices = choices
  }

  public var body: some View {
    HStack(spacing: AppLayout.Padding.xxs) {
      Image(systemName: needsChoice ? "exclamationmark.triangle.fill" : devices.first?.symbolName ?? "iphone")
      Text(verbatim: Self.title(devices, choices: choices))
        .lineLimit(1)
    }
    .font(.appBadge)
    .foregroundStyle(needsChoice ? AnyShapeStyle(Color.lensTextWarning) : AnyShapeStyle(.secondary))
    .padding(.horizontal, AppLayout.Padding.xs)
    .padding(.vertical, AppLayout.Padding.xxs)
    .background(
      needsChoice ? Color.lensTextWarning.opacity(0.12) : Color.primary.opacity(0.06),
      in: Capsule(),
    )
    .lensTooltip(verbatim: tooltip)
  }

  private var needsChoice: Bool {
    choices.needsChoice(devices)
  }

  private var tooltip: String {
    needsChoice
      ? String(localized: "The devices chosen for it aren’t on this Mac, so it applies to nothing until you choose again.")
      : devices.map { choices.current($0).fullName }.joined(separator: "\n")
  }

  public static func title(_ devices: [RuleDevice], choices: RuleDeviceChoices) -> String {
    choices.needsChoice(devices) ? String(localized: "Choose Device Again") : devices.map(choices.current).summary
  }
}
