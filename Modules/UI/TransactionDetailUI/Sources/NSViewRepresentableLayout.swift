import CoreGraphics
import SwiftUI

enum NSViewRepresentableLayout {
  // AppKit: warns "Invalid view geometry" about a larger view.
  static let maxDimension: CGFloat = 1_000_000

  static func size(
    from proposal: ProposedViewSize,
    defaultWidth: CGFloat,
    fallbackHeight: CGFloat,
  ) -> CGSize {
    let width = clamp(proposal.width, fallback: defaultWidth)
    let height = clamp(proposal.height, fallback: fallbackHeight)
    return CGSize(width: width, height: height)
  }

  static func clamp(_ value: CGFloat?, fallback: CGFloat) -> CGFloat {
    guard let value, value.isFinite, !value.isNaN, value > 0, value <= maxDimension else {
      return fallback
    }
    return value
  }
}
