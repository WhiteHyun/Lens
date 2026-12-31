import Foundation
import ProxyEngine

public nonisolated enum TimingPhaseKind: String, CaseIterable, Identifiable {
  case requestSent
  case waitingTTFB
  case contentDownload

  public var id: String {
    rawValue
  }

  public var label: String {
    switch self {
    case .requestSent: String(localized: "Request Sent")
    case .waitingTTFB: String(localized: "Waiting (TTFB)")
    case .contentDownload: String(localized: "Content Download")
    }
  }
}

public nonisolated struct TimingPhase: Identifiable, Equatable {
  public let kind: TimingPhaseKind
  public let start: TimeInterval
  public let end: TimeInterval

  public var id: String {
    kind.id
  }

  public var duration: TimeInterval {
    end - start
  }
}

public nonisolated struct TransactionTiming: Equatable {
  public let phases: [TimingPhase]
  public let total: TimeInterval?
  public let startTime: Date

  public static func formatDuration(_ duration: TimeInterval) -> String {
    if duration < 1 {
      return String(format: "%.0f ms", duration * 1000)
    }
    return String(format: "%.2f s", duration)
  }

  public init(transaction: HttpTransaction) {
    let start = transaction.startTime
    let bounds: [(TimingPhaseKind, Date?, Date?)] = [
      (.requestSent, start, transaction.requestSentTime),
      (.waitingTTFB, transaction.requestSentTime, transaction.firstByteTime),
      (.contentDownload, transaction.firstByteTime, transaction.completionTime),
    ]
    phases = bounds.compactMap { kind, from, to in
      guard let from, let to, to >= from else { return nil }
      return TimingPhase(kind: kind, start: from.timeIntervalSince(start), end: to.timeIntervalSince(start))
    }
    startTime = start
    total = transaction.duration
  }

  public var ttfb: TimeInterval? {
    phases.first { $0.kind == .waitingTTFB }?.duration
  }

  public var waitingIncludesConnecting: Bool {
    ttfb != nil && !phases.contains { $0.kind == .requestSent }
  }
}
