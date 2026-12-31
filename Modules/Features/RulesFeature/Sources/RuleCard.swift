import AlertUI
import ButtonsUI
import DesignTokens
import LensFoundation
import MethodBadgeUI
import MotionUI
import ProxyEngine
import RuleDevicesFeature
import SwiftUI
import TooltipUI

public struct RuleCard<Content: View>: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered = false
  let isExpanded: Bool
  var isSelected = false
  @ViewBuilder var content: () -> Content

  public init(isExpanded: Bool, isSelected: Bool = false, @ViewBuilder content: @escaping () -> Content) {
    self.isExpanded = isExpanded
    self.isSelected = isSelected
    self.content = content
  }

  public var body: some View {
    let shape = RoundedRectangle(cornerRadius: AppLayout.CornerRadius.xl, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      content().transition(.opacity)
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .padding(AppLayout.Padding.lg)
    .background {
      shape.fill(LensInk.panel(colorScheme))
      shape.fill(ink(isHovered && !isExpanded ? 0.025 : 0))
      if isSelected {
        shape.fill(Color.accentColor.opacity(0.08))
      }
    }
    .clipShape(shape)
    .overlay {
      shape
        .strokeBorder(
          isSelected ? Color.accentColor : ink(isExpanded ? 0.16 : isHovered ? 0.14 : 0.08),
          lineWidth: isSelected ? 1.5 : 1,
        )
        .allowsHitTesting(false)
    }
    .onHover { isHovered = $0 }
    .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: isExpanded)
    .animation(Animation.lensHover.unlessReduced(reduceMotion), value: isHovered)
  }

  private func ink(_ opacity: Double) -> Color {
    LensInk.color(opacity, scheme: colorScheme)
  }
}

struct RuleSummaryRow<MenuItems: View>: View {
  let title: String
  var shortTitle: String?
  let summary: String
  var fullSummary: String?
  var method: String?
  var status: Int?
  let systemImage: String
  @Binding var isEnabled: Bool
  let canEdit: Bool
  let onOpen: () -> Void
  var isAgentCreated = false
  var matchesLeft: Int?
  var devices: [RuleDevice]?
  var deviceChoices: RuleDeviceChoices = .init()
  @ViewBuilder var menuItems: () -> MenuItems

  private var spokenBadges: String {
    [
      devices.map { RuleDeviceBadge.title($0, choices: deviceChoices) },
      matchesLeft.map { $0 == 0 ? String(localized: "Used up") : String(localized: "\($0) left") },
    ]
    .compactMap(\.self)
    .joined(separator: ", ")
  }

  var body: some View {
    HStack(alignment: .center, spacing: AppLayout.Padding.md) {
      Button(action: onOpen) {
        VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
          HStack(spacing: AppLayout.Padding.sm) {
            if let method {
              MethodBadge(method: method)
            }
            if let status {
              StatusBadge(statusCode: status)
            }
            Text(shortTitle ?? title)
              .font(.body.weight(.medium))
              .foregroundStyle(.primary)
              .lineLimit(1)
            if let devices {
              RuleDeviceBadge(devices: devices, choices: deviceChoices)
            }
            if isAgentCreated {
              Text("via MCP")
                .font(.appBadge)
                .foregroundStyle(.secondary)
                .padding(.horizontal, AppLayout.Padding.xs)
                .padding(.vertical, AppLayout.Padding.xxs)
                .background(Color.primary.opacity(0.06), in: Capsule())
                .lensTooltip("Created by an AI client. Settings › MCP can turn off all of them.")
            }
            if let matchesLeft {
              Text(matchesLeft == 0 ? "Used up" : "\(matchesLeft) left")
                .font(.appBadge)
                .foregroundStyle(.secondary)
                .padding(.horizontal, AppLayout.Padding.xs)
                .padding(.vertical, AppLayout.Padding.xxs)
                .background(Color.primary.opacity(0.06), in: Capsule())
                .lensTooltip(
                  matchesLeft == 0
                    ? "Used up on this Mac. Reset Count or switch the rule off and on to use it again."
                    : "Answers \(matchesLeft) more on this Mac, then steps aside."
                )
            }
          }
          HStack(spacing: AppLayout.Padding.xs) {
            Image(systemName: systemImage)
              .font(.appCaption)
              .frame(width: AppLayout.IconSize.sm)
            Text(summary)
              .font(.appMonoSmall)
              .lineLimit(1)
              .truncationMode(.middle)
          }
          .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Open \(title)")
      .accessibilityValue(Text(verbatim: spokenBadges))
      .accessibilityHint("Expand this rule to view and edit it")
      .lensTooltip("\(title)\n\(fullSummary ?? summary)")

      Toggle("Enable \(title)", isOn: $isEnabled)
        .toggleStyle(.lensSwitch)
        .controlSize(.small)
        .labelsHidden()
        .disabled(!canEdit)

      Menu {
        menuItems()
      } label: {
        Image(systemName: "ellipsis")
          .foregroundStyle(.secondary)
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
      .accessibilityLabel("Actions for \(title)")

      Button(action: onOpen) {
        Image(systemName: "chevron.down")
          .font(.appCaption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .lensTooltip("Open rule")
      .accessibilityLabel("Open \(title)")
    }
    .accessibilityAction(named: "Edit Rule", onOpen)
  }
}
