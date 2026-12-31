import CoreGraphics

public nonisolated struct LineDrag: Equatable, Sendable {
  public let start: Int
  public private(set) var target: Int
  public private(set) var offset: CGFloat = 0

  private let widths: [CGFloat]
  private let places: ClosedRange<Int>

  public init?(_ start: Int, of widths: [CGFloat], among places: ClosedRange<Int>) {
    guard
      places.lowerBound < places.upperBound, places.contains(start),
      widths.indices.contains(places.lowerBound), widths.indices.contains(places.upperBound)
    else { return nil }
    self.start = start
    self.widths = widths
    self.places = places
    target = start
  }

  public mutating func move(to distance: CGFloat) -> Bool {
    offset = min(max(distance, rest(at: places.lowerBound)), rest(at: places.upperBound))
    var nearest = places.lowerBound
    while nearest < places.upperBound, offset >= (rest(at: nearest) + rest(at: nearest + 1)) / 2 {
      nearest += 1
    }
    defer { target = nearest }
    return nearest != target
  }

  public mutating func settle() {
    offset = rest(at: target)
  }

  public mutating func returnHome() {
    target = start
    offset = 0
  }

  public func offset(at index: Int) -> CGFloat {
    if index == start {
      return offset
    }
    if (start ... max(start, target)).contains(index) {
      return -widths[start]
    }
    return (min(start, target) ... start).contains(index) ? widths[start] : 0
  }

  public func order<Item>(of items: [Item]) -> [Item] {
    var items = items
    items.insert(items.remove(at: start), at: target)
    return items
  }

  private func rest(at place: Int) -> CGFloat {
    place < start
      ? -widths[place ..< start].reduce(0, +)
      : widths[start ... place].dropFirst().reduce(0, +)
  }
}
