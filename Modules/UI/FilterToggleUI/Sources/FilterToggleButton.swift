import ButtonsUI
import DesignTokens
import SwiftUI

public struct FilterToggleButton: View {
  let label: String
  var identifier: String?
  let isSelected: Bool
  let color: Color
  var isMonospaced = true
  let action: () -> Void

  public init(
    label: String,
    identifier: String? = nil,
    isSelected: Bool,
    color: Color,
    isMonospaced: Bool = true,
    action: @escaping () -> Void,
  ) {
    self.label = label
    self.identifier = identifier
    self.isSelected = isSelected
    self.color = color
    self.isMonospaced = isMonospaced
    self.action = action
  }

  public var body: some View {
    Button(action: action) {
      Text(label)
        .font(.appBadge)
        .monospaced(isMonospaced)
        .foregroundStyle(isSelected ? color : .secondary)
        .padding(.horizontal, AppLayout.Padding.xs + 2)
        .padding(.vertical, 3)
        .background(
          isSelected ? color.opacity(0.12) : Color.clear,
          in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm),
        )
        .overlay(
          RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm)
            .strokeBorder(
              isSelected ? color.opacity(0.3) : Color("AppBorder", bundle: .main).opacity(0.6),
              lineWidth: 1,
            )
        )
        .hoverHighlight(cornerRadius: AppLayout.CornerRadius.sm, isActive: !isSelected)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("quick-filter-\(identifier ?? label)")
  }
}
