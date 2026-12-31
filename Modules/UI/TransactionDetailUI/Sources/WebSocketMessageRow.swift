import DesignTokens
import Foundation
import ProxyEngine
import SwiftUI
import TooltipUI

struct WebSocketMessageRow: View {
  let message: WebSocketMessage

  private static let previewLength = 200

  private static let clockFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter
  }()

  static func time(of message: WebSocketMessage) -> String {
    clockFormatter.string(from: message.timestamp)
  }

  static func preview(of text: String) -> String {
    text.prefix(previewLength).split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: message.direction == .sent ? "arrow.up" : "arrow.down")
        .font(.appCaption.weight(.medium))
        .foregroundStyle(.secondary)
        .lensTooltip(message.direction == .sent ? "Sent" : "Received")
        .accessibilityLabel(message.direction == .sent ? "Sent" : "Received")

      content
        .lineLimit(1)

      Spacer(minLength: 0)

      Group {
        Text(ByteCountFormatter.string(fromByteCount: Int64(message.payload.count), countStyle: .file))
        Text(verbatim: Self.time(of: message))
      }
      .font(.appCaption)
      .monospacedDigit()
      .foregroundStyle(.tertiary)
      .fixedSize()
    }
  }

  @ViewBuilder
  private var content: some View {
    if let text = message.text {
      if text.isEmpty {
        Text("Empty payload")
          .font(.appCaption)
          .foregroundStyle(.tertiary)
      } else {
        Text(verbatim: Self.preview(of: text))
          .font(.appMonoSmall)
      }
    } else {
      Text(verbatim: message.opcode.rawValue.uppercased())
        .font(.appMonoSmall)
        .foregroundStyle(.secondary)
    }
  }
}

nonisolated extension WebSocketMessage {
  var text: String? {
    opcode == .text ? String(data: payload, encoding: .utf8) : nil
  }
}
