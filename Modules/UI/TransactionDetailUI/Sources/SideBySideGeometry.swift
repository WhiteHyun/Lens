import DockUI
import Foundation

nonisolated enum SideBySideGeometry {
  static let standardShare = 0.5
  static let lineWidth: CGFloat = 1
  private static let minimumHalf: CGFloat = 240
  private static let minimumShare: CGFloat = 0.25

  static func range(in width: CGFloat) -> PaneRange {
    let room = room(in: width)
    let minimum = min(max(minimumHalf, room * minimumShare), room / 2)
    return PaneRange(minimum: minimum, limit: room - minimum)
  }

  static func requestWidth(share: Double, in width: CGFloat) -> CGFloat {
    range(in: width).fitted(room(in: width) * share)
  }

  static func share(ofRequest requestWidth: CGFloat, in width: CGFloat) -> Double {
    let room = room(in: width)
    return room > 0 ? requestWidth / room : standardShare
  }

  static func keyWidth(in half: CGFloat) -> CGFloat {
    half * 0.4
  }

  private static func room(in width: CGFloat) -> CGFloat {
    max(width - lineWidth, 0)
  }
}
