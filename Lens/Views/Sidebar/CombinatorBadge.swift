import DesignTokens
import ProxyEngine
import SwiftUI
import TooltipUI

struct CombinatorBadge: View {
  let combinator: FilterCombinator
  let onTap: () -> Void

  var body: some View {
    Button(action: onTap) {
      Text(combinator.displayText)
        .font(.appCaption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, AppLayout.Padding.xs + AppLayout.Padding.xxs)
        .padding(.vertical, AppLayout.Padding.xxs)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm))
    }
    .buttonStyle(.plain)
    .lensTooltip("Click to toggle between AND/OR")
  }

  private var color: Color {
    switch combinator {
    case .and: .purple
    case .or: .orange
    }
  }

  private var backgroundColor: Color {
    switch combinator {
    case .and: .purple.opacity(0.15)
    case .or: .orange.opacity(0.15)
    }
  }
}

#Preview {
  HStack(spacing: 8) {
    CombinatorBadge(combinator: .and, onTap: {
    })
    CombinatorBadge(combinator: .or, onTap: {
    })
  }
  .padding()
}
