import Foundation

@MainActor
public struct DuplicateCallDetector {
  public static let window: TimeInterval = 2
  public static let waitingWindow: TimeInterval = 10

  private struct Signature: Hashable {
    let method: String
    let url: String
    let client: TrafficClientID
    let clientApp: TrafficClientApp.ID?
    let bodySize: Int
  }

  private struct Entry {
    let id: UUID
    let start: Date
    let body: Data?
  }

  private struct Progress {
    let isWaiting: Bool
    let wantsRetry: Bool

    init(of call: HttpTransaction) {
      isWaiting = call.completionTime == nil
      wantsRetry = call.connectionState == .failed || DuplicateCallDetector.asksForRetry(call.statusCode)
    }

    init(of call: HttpTransaction, at moment: Date) {
      let hasEnded = call.completionTime.map { $0 <= moment } ?? false
      let hasAnswered = (call.firstByteTime ?? call.completionTime).map { $0 <= moment } ?? false
      isWaiting = !hasEnded
      wantsRetry = (hasEnded && call.connectionState == .failed)
        || (hasAnswered && DuplicateCallDetector.asksForRetry(call.statusCode))
    }
  }

  private var recent: [Signature: [Entry]] = [:]
  private var sincePrune = 0

  public init() {
  }

  public mutating func duplicate(
    of transaction: HttpTransaction,
    asOf moment: Date? = nil,
    earlier: (UUID) -> HttpTransaction?,
  ) -> UUID? {
    guard !transaction.isSentByLens, transaction.method.uppercased() != "CONNECT" else { return nil }
    let signature = Signature(
      method: transaction.method.uppercased(),
      url: CacheBuster.url(of: transaction.url, at: transaction.startTime),
      client: transaction.clientID,
      clientApp: transaction.clientApp?.id,
      bodySize: transaction.requestBody?.count ?? 0,
    )
    let start = transaction.startTime
    var entries = (recent[signature] ?? []).filter { start.timeIntervalSince($0.start) <= Self.waitingWindow }
    defer {
      entries.append(Entry(id: transaction.id, start: start, body: transaction.requestBody))
      recent[signature] = entries
      sincePrune += 1
      if sincePrune >= Self.pruneInterval {
        sincePrune = 0
        prune(before: start)
      }
    }
    for entry in entries.reversed() where (entry.body ?? Data()) == (transaction.requestBody ?? Data()) {
      guard let call = earlier(entry.id), !call.isWebSocket else { continue }
      let progress = moment.map { Progress(of: call, at: $0) } ?? Progress(of: call)
      if progress.wantsRetry {
        continue
      }
      if call.isBreakpointed || call.appliedRules.contains(where: { $0.kind == .breakpoint }) {
        continue
      }
      if progress.isWaiting || start.timeIntervalSince(entry.start) <= Self.window {
        return call.duplicateOf ?? call.id
      }
    }
    return nil
  }

  public mutating func removeAll() {
    recent.removeAll()
  }

  public mutating func forget(_ removed: Set<UUID>) {
    recent = recent.compactMapValues { entries in
      let kept = entries.filter { !removed.contains($0.id) }
      return kept.isEmpty ? nil : kept
    }
  }

  private nonisolated static func asksForRetry(_ status: Int?) -> Bool {
    guard let status else { return false }
    return status == 408 || status == 429 || status >= 500
  }

  private static let pruneInterval = 64

  mutating func prune(before now: Date) {
    recent = recent.filter { _, entries in
      entries.contains { now.timeIntervalSince($0.start) <= Self.waitingWindow }
    }
  }
}
