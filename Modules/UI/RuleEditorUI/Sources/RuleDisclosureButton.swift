import DesignTokens
import MotionUI
import SwiftUI

struct RuleDisclosureButton<Label: View>: View {
  @Binding var isExpanded: Bool
  @ViewBuilder let label: Label
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button {
      withAnimation(Animation.lensToggle.unlessReduced(reduceMotion)) {
        isExpanded.toggle()
      }
    } label: {
      HStack(spacing: AppLayout.Padding.xs) {
        Image(systemName: "chevron.right")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.secondary)
          .rotationEffect(.degrees(isExpanded ? 90 : 0))
          .frame(width: AppLayout.IconSize.sm)
        label
      }
      .frame(minHeight: 24)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
  }
}
