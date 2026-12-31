import ButtonsUI
import DesignTokens
import ProxyEngine
import SwiftUI

struct NPlusOneNotice: View {
  let transaction: HttpTransaction
  let calls: [HttpTransaction]
  let onShow: (UUID) -> Void

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "square.stack.3d.down.right")
        .font(.appCaption)
      Text(Self.sentence(
        call: "\(transaction.method.uppercased()) \(NPlusOneDetector.pattern(of: transaction.url))",
        count: calls.count,
        span: span,
      ))
      .font(.appCaption)
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: AppLayout.Padding.sm)
      if let first = calls.first, first.id != transaction.id {
        Button("Show First Call") { onShow(first.id) }
          .buttonStyle(.lensQuiet)
          .accessibilityIdentifier("nPlusOneShowFirst")
      }
    }
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background(Color.lensBackgroundLower)
    .accessibilityIdentifier("nPlusOneNotice")
  }

  private var span: TimeInterval? {
    guard let first = calls.first, let last = calls.last, calls.count > 1 else { return nil }
    return last.startTime.timeIntervalSince(first.startTime)
  }

  static func sentence(call: String, count: Int, span: TimeInterval?) -> String {
    let what =
      if let span, count > 1 {
        String(localized: "\(call) was called \(String(count)) times in \(DuplicateCallNotice.span(span)), once per item.")
      } else {
        String(localized: "\(call) was called once per item, in a quick run.")
      }
    return what + " " + String(localized: "One request could return them all.")
  }
}
