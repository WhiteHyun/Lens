import CoreGraphics

public nonisolated enum SelectionDirection: Equatable, Sendable {
  case up
  case down

  public func next<ID: Equatable>(after current: ID?, in ids: [ID]) -> ID? {
    guard let index = ids.firstIndex(where: { $0 == current }) else {
      return self == .down ? ids.first : ids.last
    }
    return switch self {
    case .down: ids[min(index + 1, ids.count - 1)]
    case .up: ids[max(index - 1, 0)]
    }
  }
}

public nonisolated struct RestingPointer: Equatable, Sendable {
  static let slack: CGFloat = 2

  private var location: CGPoint?
  private var origin: CGPoint?
  private var isResting = true

  public init() {
  }

  public mutating func rest() {
    origin = location
    isResting = true
  }

  public mutating func move(to location: CGPoint) -> Bool {
    self.location = location
    guard isResting else { return true }
    guard let origin else {
      origin = location
      return false
    }
    isResting = hypot(location.x - origin.x, location.y - origin.y) < Self.slack
    return !isResting
  }
}
