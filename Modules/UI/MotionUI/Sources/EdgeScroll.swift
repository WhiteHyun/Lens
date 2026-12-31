import CoreGraphics
import Foundation

public nonisolated struct EdgeScroll: Equatable, Sendable {
  private static let delay: TimeInterval = 0.25
  private static let slack: CGFloat = 20

  private enum Edge {
    case start
    case end
  }

  private let zone: CGFloat
  private var edge: Edge?
  private var entered: TimeInterval = 0
  private var start: CGFloat?
  private var isStopped = false

  public init(zone: CGFloat = 60) {
    self.zone = zone
  }

  public mutating func step(pointer: CGFloat, length: CGFloat, at time: TimeInterval) -> CGFloat {
    guard let next = edge(near: pointer, length: length) else {
      self = Self(zone: zone)
      return 0
    }
    if next.edge != edge {
      self = Self(zone: zone)
      edge = next.edge
      entered = time
    }
    guard time - entered >= Self.delay else { return 0 }
    let start = start ?? next.distance
    self.start = start
    let toward = start - next.distance
    if toward < -Self.slack {
      isStopped = true
    } else if toward > 0 {
      isStopped = false
    }
    guard !isStopped else { return 0 }
    let speed = 1 + 7 * min(max(0.25 * toward, 0), 1)
    return next.edge == .start ? -speed : speed
  }

  private func edge(near pointer: CGFloat, length: CGFloat) -> (edge: Edge, distance: CGFloat)? {
    guard length > 4 * zone else { return nil }
    if pointer < zone {
      return (.start, pointer)
    }
    return pointer > length - zone ? (.end, length - pointer) : nil
  }
}
