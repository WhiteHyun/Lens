import Foundation

nonisolated struct ShellSpaceMotion {
  private(set) var position = 0.0
  private(set) var rawPosition = 0.0
  private(set) var selectedIndex = 0
  private(set) var targetIndex = 0
  private(set) var count = 0
  private(set) var width = 1.0
  private(set) var isActive = false
  private var range = 0.0 ... 0.0
  private var tracker: ShellSpaceVelocityTracker = .init()
  private var spring: ShellSpaceSpring?
  private var interrupted = false

  mutating func begin(selectedIndex: Int, count: Int, width: Double) {
    guard count > 0, width > 0 else { return }
    interrupted = spring != nil
    if !isActive {
      rawPosition = Double(selectedIndex) * width
    } else if self.width != width {
      rawPosition *= width / self.width
    }
    self.selectedIndex = min(max(0, selectedIndex), count - 1)
    self.count = count
    self.width = width
    targetIndex = self.selectedIndex
    range = ShellSpaceMotionPolicy.trackingRange(start: self.selectedIndex, count: count, width: width)
    tracker.reset()
    spring = nil
    isActive = true
    present(in: range)
  }

  mutating func change(deltaX: Double, time: TimeInterval) {
    guard isActive, deltaX.isFinite else { return }
    rawPosition = ShellSpaceMotionPolicy.dragPosition(current: rawPosition, deltaX: deltaX)
    tracker.append(position: rawPosition, time: time)
    present(in: range)
  }

  mutating func proposedTarget(at time: TimeInterval, cancelled: Bool) -> Int {
    guard !cancelled else { return selectedIndex }
    return ShellSpaceMotionPolicy.releaseTarget(
      position: position * width,
      velocity: tracker.velocity(now: time),
      origins: (0 ..< count).map { Double($0) * width },
      start: selectedIndex,
      interrupted: interrupted,
    ) ?? selectedIndex
  }

  mutating func settle(
    to target: Int,
    at time: TimeInterval,
    response: Double = ShellSpaceMotionTiming.nativeReleaseResponse,
  ) {
    targetIndex = min(max(0, target), max(0, count - 1))
    let targetPosition = Double(targetIndex) * width
    let fullRange = 0.0 ... (Double(max(0, count - 1)) * width)
    let presentation = position * width
    if fullRange.contains(presentation) {
      rawPosition = presentation
    }
    spring = ShellSpaceSpring(
      origin: rawPosition,
      target: targetPosition,
      velocity: ShellSpaceMotionPolicy.settlingVelocity(
        current: presentation,
        target: targetPosition,
        velocity: tracker.velocity(now: time),
      ),
      response: response,
    )
    range = fullRange
  }

  mutating func advance(elapsed: TimeInterval) -> Bool {
    guard let spring else { return true }
    let sample = spring.sample(at: elapsed)
    rawPosition = sample.position
    present(in: range)
    if sample.isSettled {
      reset(to: targetIndex)
    }
    return sample.isSettled
  }

  mutating func reset(to index: Int) {
    selectedIndex = index
    targetIndex = index
    position = Double(index)
    rawPosition = position * width
    spring = nil
    tracker.reset()
    isActive = false
  }

  private mutating func present(in range: ClosedRange<Double>) {
    position = ShellSpaceMotionPolicy.presentationPosition(
      raw: rawPosition,
      lower: range.lowerBound,
      upper: range.upperBound,
    ) / width
  }
}

nonisolated struct ShellSpaceSpring {
  let origin: Double
  let target: Double
  let velocity: Double
  var response: Double = ShellSpaceMotionTiming.nativeReleaseResponse

  nonisolated struct Sample {
    let position: Double
    let velocity: Double
    let isSettled: Bool
  }

  func sample(at elapsed: TimeInterval) -> Sample {
    let omega = 2 * Double.pi / response
    let time = max(0, elapsed)
    let displacement = origin - target
    let coefficient = velocity + omega * displacement
    let decay = exp(-omega * time)
    let offset = (displacement + coefficient * time) * decay
    let speed = (coefficient - omega * (displacement + coefficient * time)) * decay
    return Sample(
      position: target + offset,
      velocity: speed,
      isSettled: (abs(offset) < 0.02 && abs(speed) < 0.2) || time >= 2,
    )
  }
}

nonisolated enum ShellSpaceMotionTiming {
  static let nativeReleaseResponse = 0.4
  static let programmaticResponse = 0.22
}

nonisolated struct ShellSpaceCreationReturn {
  private let spring: ShellSpaceSpring

  init(width: Double, entryElapsed: TimeInterval? = nil, reduceMotion: Bool = false) {
    let entryProgress: Double
    if reduceMotion {
      entryProgress = 0
    } else if let entryElapsed {
      let remaining = ShellSpaceSpring(
        origin: 1,
        target: 0,
        velocity: 0,
        response: ShellSpaceMotionTiming.programmaticResponse,
      ).sample(at: entryElapsed).position
      entryProgress = max(0, min(1, 1 - remaining))
    } else {
      entryProgress = 1
    }
    spring = ShellSpaceSpring(
      origin: (-242.0 / 452) * width * entryProgress,
      target: 0,
      velocity: (4597.04951173609 / 452) * width * entryProgress,
      response: ShellSpaceMotionTiming.programmaticResponse,
    )
  }

  func sample(at elapsed: TimeInterval) -> ShellSpaceSpring.Sample {
    spring.sample(at: elapsed)
  }
}
