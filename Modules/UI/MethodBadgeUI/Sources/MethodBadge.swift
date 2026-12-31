import DesignTokens
import SwiftUI

public struct MethodBadge: View {
  let method: String
  @Environment(\.backgroundProminence) private var backgroundProminence

  public init(method: String) {
    self.method = method
  }

  public var body: some View {
    Text(method)
      .font(.appBadge)
      .monospaced()
      .foregroundStyle(color)
      .padding(.horizontal, AppLayout.Padding.sm - 2)
      .padding(.vertical, 2)
      .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm))
  }

  private var color: Color {
    backgroundProminence == .increased ? .primary : Color.forHTTPMethod(method)
  }
}
