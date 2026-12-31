import ProxyEngine
import SwiftUI
import TooltipUI

public struct HeadersView: View {
  let headers: [(String, String)]

  public init(headers: [(String, String)]) {
    self.headers = headers
  }

  @State private var revealedKeys: Set<String> = []

  public var body: some View {
    if headers.isEmpty {
      Text("No headers")
        .foregroundStyle(.secondary)
        .italic()
    } else {
      Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
        ForEach(Array(headers.enumerated()), id: \.offset) { index, header in
          GridRow {
            Text(header.0)
              .font(.system(.body, design: .monospaced))
              .fontWeight(.bold)
              .textSelection(.enabled)
              .gridColumnAlignment(.trailing)

            valueColumn(index: index, name: header.0, value: header.1)
              .gridColumnAlignment(.leading)
          }
        }
      }
    }
  }

  @ViewBuilder
  private func valueColumn(index: Int, name: String, value: String) -> some View {
    let sensitive = SensitiveHeaderClassifier.isSensitive(headerName: name)
    let key = Self.revealKey(index: index, name: name)
    let revealed = revealedKeys.contains(key)

    if sensitive {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(revealed ? value : SensitiveHeaderClassifier.maskedValue(value))
          .font(.system(.body, design: .monospaced))
          .textSelection(.enabled)
          .foregroundStyle(revealed ? .primary : .secondary)

        Button {
          if revealed {
            revealedKeys.remove(key)
          } else {
            revealedKeys.insert(key)
          }
        } label: {
          Image(systemName: revealed ? "eye.slash" : "eye")
            .font(.caption)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .lensTooltip(revealed ? "Hide Value" : "Show Value")
        .accessibilityLabel(revealed ? "Hide \(name)" : "Reveal \(name)")
      }
    } else {
      Text(value)
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
    }
  }

  static func revealKey(index: Int, name: String) -> String {
    "\(index):\(name.lowercased())"
  }
}
