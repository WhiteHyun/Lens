import DesignTokens
import Foundation
import ProxyEngine
import SwiftUI
import TooltipUI

struct RequestStatus: Equatable {
  enum Tone: Equatable {
    case code(Int)
    case failed
    case waiting
  }

  let code: Int?
  let phrase: String
  let tone: Tone

  init(code: Int? = nil, phrase: String, tone: Tone) {
    self.code = code
    self.phrase = phrase
    self.tone = tone
  }

  @MainActor
  init?(_ transaction: HttpTransaction, isPaused: Bool = false) {
    let hasFailed = transaction.connectionState == .failed
    guard let code = transaction.statusCode else {
      guard transaction.connectionState != .completed else { return nil }
      self.init(
        phrase: isPaused && !hasFailed
          ? String(localized: "Paused")
          : TrafficTransactionRow.durationLabel(transaction),
        tone: hasFailed && !transaction.isCancelled ? .failed : .waiting,
      )
      return
    }
    let reason = transaction.statusMessage.flatMap { $0.isEmpty ? nil : $0 }
      ?? HTTPStatusPhrase.standard(for: code)
    guard hasFailed else {
      self.init(code: code, phrase: reason, tone: .code(code))
      return
    }
    self.init(
      code: code,
      phrase: [reason, TrafficTransactionRow.durationLabel(transaction)].filter { !$0.isEmpty }.joined(separator: " · "),
      tone: transaction.isCancelled ? .code(code) : .failed,
    )
  }
}

extension BreakpointEngine {
  func holds(_ transaction: HttpTransaction) -> Bool {
    activeInterceptions.contains { $0.transactionId == transaction.id }
  }
}

struct RequestStatusPill: View {
  let status: RequestStatus
  let isCompact: Bool

  private var color: Color {
    switch status.tone {
    case let .code(code): .forStatusCode(code)
    case .failed: .lensTextDanger
    case .waiting: .secondary
    }
  }

  var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      if let code = status.code {
        Text(verbatim: "\(code)")
          .fontWeight(.semibold)
          .monospacedDigit()
          .fixedSize()
      }
      if showsPhrase {
        Text(verbatim: status.phrase)
          .lineLimit(1)
          .truncationMode(.tail)
      }
    }
    .font(.appCaption)
    .foregroundStyle(color)
    .padding(.horizontal, AppLayout.Padding.sm)
    .padding(.vertical, 2)
    .background(color.opacity(0.12), in: Capsule())
    .fixedSize(horizontal: false, vertical: true)
    .lensTooltip(verbatim: status.phrase)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Status")
    .accessibilityValue([status.code.map(String.init), status.phrase].compactMap(\.self).joined(separator: " "))
    .accessibilityIdentifier("transactionStatus")
  }

  private var showsPhrase: Bool {
    !status.phrase.isEmpty && (!isCompact || status.code == nil)
  }
}
