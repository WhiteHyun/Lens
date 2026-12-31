import Foundation

nonisolated enum ShellSpaceMotionPolicy {
  static let dragGain = -0.5
  static let velocityWindow = 0.1
  static let slowVelocity = 5.0
  static let rubberBandCoefficient = 0.15
  static let rubberBandDimension = 255.0

  struct ThemeBlend: Equatable {
    let lower: Int
    let upper: Int
    let fraction: Double
  }

  static func themeBlend(
    position: Double,
    count: Int,
    transition: ClosedRange<Int>? = nil,
  ) -> ThemeBlend? {
    guard count > 0, position.isFinite else { return nil }
    let position = max(0, min(Double(count - 1), position))
    let lower = max(0, min(count - 1, transition?.lowerBound ?? Int(floor(position))))
    let upper = max(lower, min(count - 1, transition?.upperBound ?? (lower + 1)))
    let fraction = lower == upper ? 0 : max(0, min(1, (position - Double(lower)) / Double(upper - lower)))
    return ThemeBlend(lower: lower, upper: upper, fraction: fraction)
  }

  static func dragPosition(current: Double, deltaX: Double) -> Double {
    current + deltaX * dragGain
  }

  static func presentationPosition(raw: Double, lower: Double, upper: Double) -> Double {
    let clamped = max(lower, min(raw, upper))
    let distance = abs(raw - clamped)
    let offset = (1 - 1 / (1 + distance * rubberBandCoefficient / rubberBandDimension)) * rubberBandDimension
    return clamped + (raw < clamped ? -offset : offset)
  }

  static func trackingRange(start: Int, count: Int, width: Double) -> ClosedRange<Double> {
    guard count > 0, width > 0, width.isFinite else { return 0 ... 0 }
    let start = min(max(start, 0), count - 1)
    return (Double(max(start - 1, 0)) * width) ... (Double(min(start + 1, count - 1)) * width)
  }

  static func isSlowRelease(velocity: Double) -> Bool {
    abs(velocity) < slowVelocity
  }

  static func directionalTarget(start: Int, containing: Int, count: Int, velocity: Double, interrupted: Bool) -> Int? {
    guard count > 0, start >= 0, start < count else { return nil }
    let candidate = interrupted
      ? start + (velocity > 0 ? 1 : -1)
      : containing + (velocity > 0 ? 1 : 0)
    return max(0, max(start - 1, min(candidate, min(count - 1, start + 1))))
  }

  static func releaseTarget(
    position: Double,
    velocity: Double,
    origins: [Double],
    start: Int?,
    interrupted: Bool = false,
  ) -> Int? {
    guard !origins.isEmpty, position.isFinite, velocity.isFinite else { return nil }
    guard
      let containing = origins.indices.last(where: { origins[$0] <= position }),
      let start, origins.indices.contains(start)
    else { return 0 }
    if
      isSlowRelease(velocity: velocity),
      let nearest = origins.indices.min(by: { abs(position - origins[$0]) < abs(position - origins[$1]) }) {
      return max(0, max(start - 1, min(nearest, min(origins.count - 1, start + 1))))
    }
    return directionalTarget(
      start: start,
      containing: containing,
      count: origins.count,
      velocity: velocity,
      interrupted: interrupted,
    )
  }

  static func settlingVelocity(current: Double, target: Double, velocity: Double) -> Double {
    ((current > target) != (velocity >= 0)) ? velocity : 0
  }

  static func detentIndex(position: Double, width: Double, count: Int) -> Int? {
    guard count > 0, width > 0, position.isFinite, width.isFinite else { return nil }
    let rounded = (position / width).rounded(.toNearestOrAwayFromZero)
    guard rounded.isFinite else { return nil }
    if rounded <= 0 {
      return 0
    }
    if rounded >= Double(count - 1) {
      return count - 1
    }
    return Int(rounded)
  }

  static func hapticFlagEnabled(_ raw: Int) -> Bool {
    raw == 1
  }
}

nonisolated struct ShellSpaceVelocityTracker {
  nonisolated struct Sample: Equatable { var position: Double; var time: TimeInterval }
  private(set) var samples: [Sample] = []

  mutating func append(position: Double, time: TimeInterval) {
    guard position.isFinite, time.isFinite else { return }
    samples.append(.init(position: position, time: time))
    trim(now: time)
  }

  mutating func velocity(now: TimeInterval) -> Double {
    trim(now: now)
    guard samples.count >= 2, let first = samples.first, let last = samples.last else { return 0 }
    let span = last.time - first.time
    guard span > 0, span < ShellSpaceMotionPolicy.velocityWindow else { return 0 }
    return (last.position - first.position) / span
  }

  mutating func reset() {
    samples.removeAll(keepingCapacity: true)
  }

  private mutating func trim(now: TimeInterval) {
    while let first = samples.first, now - first.time > ShellSpaceMotionPolicy.velocityWindow {
      samples.removeFirst()
    }
  }
}

nonisolated struct ShellSpaceDetentState {
  private(set) var lastDetent: Int?
  mutating func begin(at detent: Int?) {
    lastDetent = detent
  }

  mutating func update(_ detent: Int?, enabled: Bool) -> Bool {
    guard enabled, detent != lastDetent else { return false }
    lastDetent = detent
    return true
  }
}
