import DesignTokens
import ProxyEngine
import SwiftUI

enum TimelinePalette {
  static func color(for kind: TimingPhaseKind) -> Color {
    switch kind {
    case .requestSent: .green
    case .waitingTTFB: .orange
    case .contentDownload: .red
    }
  }
}

public struct TimelinePane: View {
  let transaction: HttpTransaction

  public init(transaction: HttpTransaction) {
    self.transaction = transaction
  }

  private static let clockFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter
  }()

  public var body: some View {
    if let hint {
      PaneEmptyHint(text: hint)
    } else {
      let timing = TransactionTiming(transaction: transaction)
      ScrollView {
        VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
          Text("Started \(Self.clockFormatter.string(from: timing.startTime))")
            .monospacedDigit()
          if timing.phases.isEmpty, let total = timing.total {
            LabeledContent("Duration", value: TransactionTiming.formatDuration(total))
              .monospacedDigit()
              .fixedSize()
          } else {
            ruler(timing.total)
            waterfall(timing)
          }
          if let failure {
            Text(failure)
              .fixedSize(horizontal: false, vertical: true)
          }
          if timing.waitingIncludesConnecting {
            Text("Waiting includes connecting to the server and any time held by a rule or a breakpoint.")
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppLayout.Padding.lg)
      }
    }
  }

  var failure: LocalizedStringResource? {
    guard transaction.connectionState == .failed else { return nil }
    return transaction.isCancelled
      ? "Cancelled before the whole response arrived."
      : transaction.failureReason.sentence
  }

  var hint: LocalizedStringResource? {
    guard transaction.firstByteTime == nil else { return nil }
    if let failure {
      return failure
    }
    if BodyArrival.isAwaitingResponse(transaction) {
      return "Waiting for the response…"
    }
    return transaction.duration == nil ? "No timings were recorded for this request." : nil
  }

  @ViewBuilder
  private func ruler(_ total: TimeInterval?) -> some View {
    if let total, total > 0 {
      HStack {
        Text("0 ms")
        Spacer()
        Text(TransactionTiming.formatDuration(total / 2))
        Spacer()
        Text(TransactionTiming.formatDuration(total))
      }
      .foregroundStyle(.tertiary)
      .monospacedDigit()
      .padding(.leading, TimelineRow.labelWidth + AppLayout.Padding.sm)
      .padding(.trailing, TimelineRow.valueWidth + AppLayout.Padding.sm)
    }
  }

  private func waterfall(_ timing: TransactionTiming) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      ForEach(timing.phases) { phase in
        TimelineRow(phase: phase, total: timing.total)
      }
    }
  }
}

struct TimelineRow: View {
  static let labelWidth: CGFloat = 132
  static let valueWidth: CGFloat = 64

  let phase: TimingPhase
  let total: TimeInterval?

  var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      HStack(spacing: AppLayout.Padding.sm) {
        Circle()
          .fill(TimelinePalette.color(for: phase.kind))
          .frame(width: 8, height: 8)
        Text(phase.kind.label)
          .font(.appBody)
          .foregroundStyle(.primary)
          .lineLimit(1)
      }
      .frame(width: Self.labelWidth, alignment: .leading)

      barTrack

      Text(TransactionTiming.formatDuration(phase.duration))
        .font(.appMonoSmall)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .frame(width: Self.valueWidth, alignment: .trailing)
    }
    .accessibilityElement(children: .combine)
  }

  private var barTrack: some View {
    GeometryReader { geo in
      if let total, total > 0 {
        let width = max(geo.size.width, 1)
        let start = min(max(phase.start / total, 0), 1) * width
        let end = min(max(phase.end / total, 0), 1) * width
        let barWidth = max(end - start, 2)
        RoundedRectangle(cornerRadius: 2)
          .fill(TimelinePalette.color(for: phase.kind))
          .frame(width: barWidth, height: 10)
          .offset(x: min(start, width - barWidth))
      } else {
        Rectangle()
          .fill(Color.secondary.opacity(0.08))
          .frame(height: 1)
          .frame(maxHeight: .infinity)
      }
    }
    .frame(height: 10)
    .frame(maxWidth: .infinity)
  }
}
