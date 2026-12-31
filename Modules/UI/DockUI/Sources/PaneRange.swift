import Foundation

public nonisolated struct PaneRange: Equatable, Sendable {
  public var minimum: CGFloat
  public var limit: CGFloat

  public init(minimum: CGFloat, limit: CGFloat) {
    self.minimum = minimum
    self.limit = limit
  }

  public func fitted(_ length: CGFloat) -> CGFloat {
    min(max(length, minimum), max(limit, minimum))
  }

  public func dragged(from start: CGFloat, by distance: CGFloat) -> CGFloat? {
    let length = start + distance
    return length < minimum / 2 ? nil : fitted(length)
  }
}
