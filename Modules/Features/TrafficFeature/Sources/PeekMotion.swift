import SwiftUI

enum PeekMotion {
  static let open: Animation = .spring(response: 0.245, dampingFraction: 0.865, blendDuration: 0)
  static let close: Animation = .spring(response: 0.225, dampingFraction: 0.895, blendDuration: 0)
  static func labelFade(opening: Bool, speed: Double) -> Animation {
    let response = opening ? 0.245 : 0.225
    let spring = Animation.spring(response: response * (opening ? 0.5 : 0.65), dampingFraction: 0.95)
    return spring.delay(opening ? 0 : 0.35 * response).speed(speed)
  }

  static let restore: Animation = .spring(response: 0.6, dampingFraction: 0.9)
  static let travel: CGFloat = 9.12
  static let radius: CGFloat = 12

  static func frame(in size: CGSize) -> CGRect {
    let width = max(1, size.width * 0.8)
    let height = max(1, size.height - 12)
    return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
  }

  static func fallback(at point: CGPoint) -> CGRect {
    CGRect(x: point.x - 40, y: point.y - 20, width: 80, height: 40)
  }

  static func scale(tug: CGFloat) -> CGFloat {
    1 - tug * 0.001
  }
}

struct BackSwipe {
  enum Axis { case pending, horizontal, passthrough }
  private(set) var axis: Axis = .pending
  private var sum: CGSize = .zero
  static let threshold: CGFloat = 76
  var progress: CGFloat {
    guard axis == .horizontal else { return 0 }
    return max(0, sum.width / Self.threshold)
  }

  var armed: Bool {
    progress >= 1
  }

  var tug: CGFloat {
    PeekMotion.travel * min(progress, 1.5)
  }

  mutating func move(by delta: CGSize) -> Bool {
    let wasArmed = armed
    sum.width += delta.width
    sum.height += delta.height
    if axis == .pending, max(abs(sum.width), abs(sum.height)) >= 6 {
      axis = sum.width > abs(sum.height) * 1.5 ? .horizontal : .passthrough
    }
    return armed && !wasArmed
  }

  mutating func finish(cancelled: Bool) -> Bool {
    defer { self = Self() }
    return armed && !cancelled
  }
}
