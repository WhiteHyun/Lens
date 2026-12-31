import DesignTokens
import SwiftUI

public struct LensDisclosureRow<Content: View>: View {
  public let title: String
  public var count: Int?
  public var detail: String?
  @Binding public var isExpanded: Bool
  @ViewBuilder public var content: () -> Content

  public init(
    title: String,
    count: Int? = nil,
    detail: String? = nil,
    isExpanded: Binding<Bool>,
    @ViewBuilder content: @escaping () -> Content,
  ) {
    self.title = title
    self.count = count
    self.detail = detail
    _isExpanded = isExpanded
    self.content = content
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Button {
        isExpanded.toggle()
      } label: {
        HStack(spacing: AppLayout.Padding.xs) {
          Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .frame(width: AppLayout.IconSize.sm)
          Text(title)
            .font(.appBody.weight(.medium))
            .foregroundStyle(.primary)
          if let count {
            Text(count, format: .number)
              .font(.appCaption)
              .foregroundStyle(.tertiary)
              .monospacedDigit()
          }
          if let detail {
            Text(detail)
              .font(.appCaption)
              .foregroundStyle(.tertiary)
              .lineLimit(1)
          }
          Spacer(minLength: 0)
        }
        .frame(minHeight: 24)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

      if isExpanded {
        content()
      }
    }
  }
}
