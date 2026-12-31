import DesignTokens
import LensFoundation
import SwiftUI
import TooltipUI

public struct LensSearchField: View {
  public let placeholder: String
  @Binding public var text: String
  public var minWidth: CGFloat = 120
  public var idealWidth: CGFloat = 200
  public var maxWidth: CGFloat? = 240
  public var identifier: String?
  var fill: Color?

  public init(
    placeholder: LocalizedStringResource,
    text: Binding<String>,
    minWidth: CGFloat = 120,
    idealWidth: CGFloat = 200,
    maxWidth: CGFloat? = 240,
    identifier: String? = nil,
  ) {
    self.init(
      verbatimPlaceholder: catalogText(placeholder),
      text: text,
      minWidth: minWidth,
      idealWidth: idealWidth,
      maxWidth: maxWidth,
      identifier: identifier,
    )
  }

  public init(
    verbatimPlaceholder placeholder: String,
    text: Binding<String>,
    minWidth: CGFloat = 120,
    idealWidth: CGFloat = 200,
    maxWidth: CGFloat? = 240,
    identifier: String? = nil,
  ) {
    self.placeholder = placeholder
    _text = text
    self.minWidth = minWidth
    self.idealWidth = idealWidth
    self.maxWidth = maxWidth
    self.identifier = identifier
  }

  public func fill(_ color: Color?) -> Self {
    var field = self
    field.fill = color
    return field
  }

  public var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      TextField(placeholder, text: $text)
        .textFieldStyle(.plain)
        .accessibilityLabel(placeholder)
        .accessibilityIdentifier(identifier ?? "")
      if !text.isEmpty {
        Button {
          text = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .lensTooltip("Clear search")
        .accessibilityLabel("Clear search")
      }
    }
    .font(.appBody)
    .padding(.horizontal, AppLayout.Padding.sm)
    .frame(height: 28)
    .frame(minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth)
    .background(
      fill ?? Color("AppSurfaceSecondary", bundle: .main),
      in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous),
    )
  }
}
