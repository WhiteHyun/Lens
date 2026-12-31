import ButtonsUI
import DesignTokens
import LensFoundation
import MethodBadgeUI
import ProxyEngine
import SwiftUI
import TooltipUI

struct TrafficComparisonDetail<Differences: View>: View {
  let older: HttpTransaction
  let newer: HttpTransaction
  let headTapped: (UUID) -> Void
  let onClose: () -> Void
  @ViewBuilder let differences: Differences
  @Environment(\.recordFeatureUse) private var recordFeatureUse

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: AppLayout.Padding.md) {
        head(older)
        HStack(spacing: AppLayout.Padding.md) {
          head(newer)
          closeButton
        }
      }
      .padding(.horizontal, AppLayout.Padding.md)
      .padding(.vertical, AppLayout.Padding.xs)
      Divider()
      differences
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .onChange(of: [older.id, newer.id], initial: true) { recordFeatureUse(.compare) }
  }

  private func head(_ request: HttpTransaction) -> some View {
    ComparedRequestHead(request: request) { headTapped(request.id) }
  }

  private var closeButton: some View {
    Button(action: onClose) {
      Image(systemName: "xmark")
        .font(.system(size: AppLayout.IconSize.sm, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(width: 22, height: 22)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .lensTooltip("Close")
    .accessibilityLabel("Close request details")
  }
}

private struct ComparedRequestHead: View {
  let request: HttpTransaction
  let tapped: () -> Void

  private static let reach = AppLayout.Padding.sm

  var body: some View {
    Button(action: headTapped) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: AppLayout.Padding.sm) {
          MethodBadge(method: method).fixedSize()
          Text(verbatim: path)
            .font(.appBody.weight(.semibold))
            .truncationMode(.middle)
          status.fixedSize()
          Spacer(minLength: 0)
        }
        Text(verbatim: numbers.joined(separator: " · "))
          .font(.appMonoSmall)
          .foregroundStyle(.secondary)
      }
      .lineLimit(1)
      .padding(.vertical, AppLayout.Padding.xs)
      .padding(.horizontal, Self.reach)
      .contentShape(Rectangle())
      .hoverHighlight(cornerRadius: AppLayout.CornerRadius.md)
    }
    .buttonStyle(.plain)
    .padding(.horizontal, -Self.reach)
    .frame(maxWidth: .infinity)
    .lensTooltip("Show This Request")
    .accessibilityLabel(Text(verbatim: spokenLabel))
    .accessibilityHint("Show This Request")
    .accessibilityIdentifier("comparedRequest-\(request.sequenceNumber)")
  }

  @ViewBuilder
  private var status: some View {
    if request.statusCode == nil {
      Text(verbatim: statusLabel).font(.appCaption).foregroundStyle(.red)
    } else {
      StatusBadge(statusCode: request.statusCode)
    }
  }

  private var method: String {
    request.isWebSocket ? "WS" : request.method
  }

  private var path: String {
    TrafficTransactionRow.pathLabel(request)
  }

  private var numbers: [String] {
    ["#\(request.sequenceNumber)", TrafficTransactionRow.timeLabel(request)] + TrafficTransactionRow.measures(request)
  }

  private var spokenLabel: String {
    var parts = numbers
    parts.insert(contentsOf: ["\(method) \(path)", statusLabel], at: 1)
    return parts.joined(separator: ", ")
  }

  private var statusLabel: String {
    request.statusCode.map(String.init) ?? TrafficTransactionRow.durationLabel(request)
  }

  private func headTapped() {
    SecondClickGuard.shared.start()
    tapped()
  }
}

extension TrafficTransactionRow {
  public static func measures(_ transaction: HttpTransaction) -> [String] {
    guard transaction.statusCode != nil else { return [] }
    var measures = [String]()
    if transaction.duration != nil || transaction.connectionState == .failed {
      measures.append(durationLabel(transaction))
    }
    if transaction.responseSize != nil || transaction.isWebSocket {
      measures.append(sizeLabel(transaction))
    }
    return measures
  }
}
