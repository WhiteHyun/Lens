import Foundation

nonisolated struct SpaceSwipeGestureModel {
  nonisolated enum SwipeAction: Equatable { case previous, next }
  nonisolated enum Phase { case began, changed, ended, cancelled }
  nonisolated struct Event {
    var phase: Phase
    var deltaX: CGFloat
    var deltaY: CGFloat
    var isMomentum = false
    var timestamp: TimeInterval = 0
  }

  nonisolated enum Output: Equatable {
    case tracking(deltaX: CGFloat, time: TimeInterval, isBeginning: Bool)
    case finished(cancelled: Bool, time: TimeInterval)
  }

  static let engagementTravel: CGFloat = 10
  static let horizontalDominanceRatio: CGFloat = 1.5
  static let fallbackTrackingWidth: CGFloat = 256
  private var totalX: CGFloat = 0
  private var totalY: CGFloat = 0
  private var isTracking = false
  private var isEngaged = false

  mutating func handle(_ event: Event, trackingWidth _: CGFloat = fallbackTrackingWidth) -> Output? {
    guard !event.isMomentum else { return nil }
    switch event.phase {
    case .began:
      reset()
      isTracking = true
      return nil

    case .changed:
      if !isTracking {
        reset(); isTracking = true
      }
      totalX += event.deltaX
      totalY += abs(event.deltaY)
      let beginning = !isEngaged
      if beginning {
        guard
          abs(totalX) >= Self.engagementTravel,
          abs(totalX) > Self.horizontalDominanceRatio * totalY
        else { return nil }
        isEngaged = true
      }
      return .tracking(deltaX: beginning ? totalX : event.deltaX, time: event.timestamp, isBeginning: beginning)

    case .ended, .cancelled:
      let output: Output? = isEngaged
        ? .finished(cancelled: event.phase == .cancelled, time: event.timestamp)
        : nil
      reset()
      return output
    }
  }

  mutating func interrupt(at time: TimeInterval = 0) -> Output? {
    let engaged = isEngaged
    reset()
    return engaged ? .finished(cancelled: true, time: time) : nil
  }

  mutating func reset() {
    totalX = 0
    totalY = 0
    isTracking = false
    isEngaged = false
  }

  nonisolated enum Resolution: Equatable {
    case switchToIndex(Int)
    case openManager
    case none
  }

  static func resolve(_ action: SwipeAction, activeIndex: Int?, spaceCount: Int) -> Resolution {
    guard let activeIndex, (0 ..< spaceCount).contains(activeIndex) else { return .none }
    switch action {
    case .previous: return activeIndex == 0 ? .openManager : .switchToIndex(activeIndex - 1)
    case .next: return activeIndex == spaceCount - 1 ? .none : .switchToIndex(activeIndex + 1)
    }
  }
}
