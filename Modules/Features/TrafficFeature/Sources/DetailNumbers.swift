import AppKit
import DesignTokens
import ProxyEngine
import SwiftUI
import TabStripUI
import TooltipUI
import TransactionDetailUI

struct DetailNumbers: Equatable {
  let duration: String
  let size: String?
  let details: [String]

  @MainActor
  init?(_ transaction: HttpTransaction) {
    guard let duration = transaction.duration else { return nil }
    self.duration = TransactionTiming.formatDuration(duration)
    size = transaction.responseSize.map {
      ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
    }
    let ttfb = TransactionTiming(transaction: transaction).ttfb.map(TransactionTiming.formatDuration)
    let lines: [String?] = [
      ttfb.map { "TTFB \($0)" },
      String(localized: "Started \(TrafficTransactionRow.preciseTimeLabel(transaction))"),
      size.map { "\(String(localized: "Body + headers")) \($0)" },
    ]
    details = lines.compactMap(\.self)
  }

  func text(in room: CGFloat) -> String? {
    if let size {
      let both = "\(duration) · \(size)"
      if Self.width(of: both) <= room {
        return both
      }
    }
    return Self.width(of: duration) <= room ? duration : nil
  }

  @MainActor
  static func room(in width: CGFloat, besideTabs titles: [String], buttons: CGFloat) -> CGFloat {
    width - 2 * margin - LensTabStripWidth.fitting(titles) - buttons - 2 * gap
  }

  @MainActor
  static var margin: CGFloat {
    AppLayout.Padding.md
  }

  @MainActor
  static var gap: CGFloat {
    AppLayout.Padding.lg
  }

  private static func width(of text: String) -> CGFloat {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    return ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }
}

struct DetailTabRow<Tabs: View, Buttons: View>: View {
  let numbers: DetailNumbers?
  let titles: [String]
  @ViewBuilder let tabs: Tabs
  @ViewBuilder let buttons: Buttons

  @State private var width: CGFloat = .infinity
  @State private var buttonsWidth: CGFloat = 0

  var body: some View {
    HStack(spacing: DetailNumbers.gap) {
      tabs
      if let numbers, let text = numbers.text(in: room) {
        DetailNumbersLabel(numbers: numbers, text: text)
      }
      buttons
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { buttonsWidth = $0 }
    }
    .padding(.horizontal, DetailNumbers.margin)
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
  }

  private var room: CGFloat {
    DetailNumbers.room(in: width, besideTabs: titles, buttons: buttonsWidth)
  }
}

private struct DetailNumbersLabel: View {
  let numbers: DetailNumbers
  let text: String

  var body: some View {
    Text(verbatim: text)
      .font(.appCaption)
      .monospacedDigit()
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .fixedSize()
      .frame(height: 22)
      .contentShape(Rectangle())
      .lensTooltip(verbatim: numbers.details.joined(separator: "\n"))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(numbers.size == nil ? "Duration" : "Duration and size")
      .accessibilityValue(Text(verbatim: ([numbers.duration] + numbers.details).joined(separator: ", ")))
      .accessibilityIdentifier("transactionNumbers")
  }
}
