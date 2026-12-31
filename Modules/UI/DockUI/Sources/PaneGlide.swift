import AppKit
import SwiftUI

@MainActor
final class PaneGlide: NSObject {
  private struct Way {
    var start: CGFloat
    var end: CGFloat
    var moved: (CGFloat) -> Void
    var arrived: () -> Void
  }

  private static let tolerance: CGFloat = 0.5

  weak var view: NSView?

  private var way: Way?
  private var link: CADisplayLink?
  private var firstFrame: TimeInterval?

  var isUnderWay: Bool {
    way != nil
  }

  func go(
    from start: CGFloat,
    to end: CGFloat,
    reduceMotion: Bool,
    moved: @escaping (CGFloat) -> Void,
    arrived: @escaping () -> Void,
  ) {
    begin(from: start, to: end, moved: moved, arrived: arrived)
    guard !reduceMotion, let view, view.window?.screen != nil, abs(end - start) > Self.tolerance else {
      arrive()
      return
    }
    let link = view.displayLink(target: self, selector: #selector(frameDrawn))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  func begin(
    from start: CGFloat,
    to end: CGFloat,
    moved: @escaping (CGFloat) -> Void,
    arrived: @escaping () -> Void,
  ) {
    stop()
    way = Way(start: start, end: end, moved: moved, arrived: arrived)
  }

  func stop() {
    link?.invalidate()
    link = nil
    firstFrame = nil
    way = nil
  }

  @objc
  private func frameDrawn(_ link: CADisplayLink) {
    let began = firstFrame ?? link.timestamp
    firstFrame = began
    advance(to: link.targetTimestamp - began)
  }

  func advance(to time: TimeInterval) {
    guard let way else { return }
    let curve = DockMotion.curve
    let distance = way.end - way.start
    let left = distance - curve.value(target: distance, time: time)
    let speed = curve.velocity(target: distance, time: time)
    if abs(left) > Self.tolerance || abs(speed) > Self.tolerance / curve.response {
      way.moved(way.end - left)
    } else {
      arrive()
    }
  }

  private func arrive() {
    guard let way else { return }
    stop()
    way.moved(way.end)
    way.arrived()
  }
}
