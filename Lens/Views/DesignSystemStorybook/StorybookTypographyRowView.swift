import DesignTokens
import SwiftUI

#if DEBUG
struct StorybookTypographyRowView: View {
  let token: String
  let sample: String
  let spec: String?
  let usage: String
  private let font: Font?

  init(token: String, sample: String, font: Font, spec: String? = nil, usage: String) {
    self.token = token
    self.sample = sample
    self.spec = spec
    self.font = font
    self.usage = usage
  }

  var body: some View {
    GridRow {
      Text(token)
        .font(.appMonoSmall)
        .foregroundStyle(Color.lensTextSecondary)
        .frame(width: 132, alignment: .leading)

      sampleView

      Text(spec ?? "")
        .font(.appMonoSmall)
        .foregroundStyle(Color.lensTextSecondary)
        .frame(width: 88, alignment: .leading)

      Text(usage)
        .font(.callout)
        .foregroundStyle(Color.lensTextSecondary)
    }
  }

  @ViewBuilder
  private var sampleView: some View {
    if let font {
      Text(sample)
        .font(font)
        .foregroundStyle(Color.lensTextPrimary)
        .textSelection(.enabled)
    }
  }
}
#endif
