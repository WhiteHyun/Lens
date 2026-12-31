import Foundation

nonisolated struct IntroClock: Equatable {
  private var startedAt: ContinuousClock.Instant?
  private var restedAt: ContinuousClock.Instant?

  var hasStarted: Bool {
    startedAt != nil
  }

  var isResting: Bool {
    restedAt != nil
  }

  func elapsed(at now: ContinuousClock.Instant) -> TimeInterval {
    guard let startedAt else { return 0 }
    return startedAt.duration(to: restedAt ?? now) / .seconds(1)
  }

  mutating func start(at now: ContinuousClock.Instant) {
    startedAt = startedAt ?? now
  }

  mutating func setResting(_ rests: Bool, at now: ContinuousClock.Instant) {
    if rests {
      restedAt = restedAt ?? now
    } else if let restedAt {
      startedAt = startedAt?.advanced(by: restedAt.duration(to: now))
      self.restedAt = nil
    }
  }
}
