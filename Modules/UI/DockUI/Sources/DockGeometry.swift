import Foundation
import SwiftUI

public nonisolated enum DockMotion {
  public static let spring: Animation = .spring(curve)

  public static let curve: Spring = .init(response: 0.28, dampingRatio: 0.85)
}

public nonisolated enum DockGeometry {
  public static let peekFraction: CGFloat = 0.4
  public static let expandFraction: CGFloat = 0.7
  public static let maxFraction: CGFloat = 0.8

  public static func range(in height: CGFloat, minDock: CGFloat, minPage: CGFloat) -> PaneRange {
    let height = max(height, 0)
    let minimum = min(minDock, height)
    return PaneRange(minimum: minimum, limit: max(minimum, min(height * maxFraction, height - minPage)))
  }

  public static func standardHeight(
    from shown: CGFloat,
    in height: CGFloat,
    range: PaneRange,
    standard: CGFloat = peekFraction,
  ) -> CGFloat {
    let next = standardFraction(at: shown, in: height, range: range, standard: standard) == standard
      ? expandFraction
      : standard
    return range.fitted(height * next)
  }

  public static func standardFraction(
    at shown: CGFloat,
    in height: CGFloat,
    range: PaneRange,
    standard: CGFloat = peekFraction,
  ) -> CGFloat {
    abs(shown - range.fitted(height * standard)) < 1 ? standard : expandFraction
  }
}
