import DesignTokens
import SwiftUI

public struct StatusBadge: View {
  let statusCode: Int?
  @Environment(\.backgroundProminence) private var backgroundProminence

  public init(statusCode: Int?) {
    self.statusCode = statusCode
  }

  public var body: some View {
    if let code = statusCode {
      HStack(spacing: 4) {
        Circle()
          .fill(color)
          .frame(width: 6, height: 6)
        Text("\(code)")
          .font(.appMonoSmall)
          .foregroundStyle(color)
      }
    } else {
      Text("---")
        .font(.appMonoSmall)
        .foregroundStyle(.tertiary)
    }
  }

  private var color: Color {
    guard let code = statusCode else { return .secondary }
    return backgroundProminence == .increased ? .primary : Color.forStatusCode(code)
  }
}
