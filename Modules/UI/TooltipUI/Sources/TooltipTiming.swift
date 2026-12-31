import Foundation

public nonisolated struct TooltipTiming: Equatable, Sendable {
  public var restDelay: TimeInterval
  public var warmWindow: TimeInterval

  public init(restDelay: TimeInterval = 0.5, warmWindow: TimeInterval = 0.25) {
    self.restDelay = restDelay
    self.warmWindow = warmWindow
  }

  public func delay(now: Date, lastDismissedAt: Date?) -> TimeInterval {
    guard let lastDismissedAt else { return restDelay }
    return now.timeIntervalSince(lastDismissedAt) <= warmWindow ? 0 : restDelay
  }
}
