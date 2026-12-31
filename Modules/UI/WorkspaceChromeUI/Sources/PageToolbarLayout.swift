import SwiftUI

public struct PageToolbarLayout: Layout {
  private let spacing: CGFloat
  private let rowSpacing: CGFloat

  public init(spacing: CGFloat, rowSpacing: CGFloat) {
    self.spacing = spacing
    self.rowSpacing = rowSpacing
  }

  public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    guard let parts = Parts(subviews) else { return .zero }
    let width = proposal.width ?? parts.oneRow(spacing)
    let firstRow = max(parts.search.height, parts.tools.height)
    guard parts.wraps(in: width, spacing: spacing) else {
      return CGSize(width: width, height: max(firstRow, parts.filters.height))
    }
    return CGSize(width: width, height: firstRow + rowSpacing + parts.filters.height)
  }

  public func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    guard let parts = Parts(subviews) else { return }
    let wraps = parts.wraps(in: bounds.width, spacing: spacing)
    let firstRow = max(parts.search.height, parts.tools.height, wraps ? 0 : parts.filters.height)
    let middle = bounds.minY + firstRow / 2
    let others = parts.tools.width + spacing + (wraps || parts.filters.width == 0 ? 0 : parts.filters.width + spacing)

    let search = CGSize(width: max(0, bounds.width - others), height: parts.search.height)
    subviews[0].place(at: CGPoint(x: bounds.minX, y: middle), anchor: .leading, proposal: ProposedViewSize(search))
    subviews[2].place(at: CGPoint(x: bounds.maxX, y: middle), anchor: .trailing, proposal: ProposedViewSize(parts.tools))
    if wraps {
      subviews[1].place(
        at: CGPoint(x: bounds.minX, y: bounds.minY + firstRow + rowSpacing),
        proposal: ProposedViewSize(width: bounds.width, height: parts.filters.height),
      )
    } else {
      subviews[1].place(
        at: CGPoint(x: bounds.maxX - parts.tools.width - spacing, y: middle),
        anchor: .trailing,
        proposal: ProposedViewSize(parts.filters),
      )
    }
  }

  private struct Parts {
    let search: CGSize
    let filters: CGSize
    let tools: CGSize

    init?(_ subviews: Subviews) {
      guard subviews.count == 3 else { return nil }
      search = subviews[0].sizeThatFits(.unspecified)
      filters = subviews[1].sizeThatFits(.unspecified)
      tools = subviews[2].sizeThatFits(.unspecified)
    }

    func oneRow(_ spacing: CGFloat) -> CGFloat {
      search.width + spacing + tools.width + (filters.width == 0 ? 0 : filters.width + spacing)
    }

    func wraps(in width: CGFloat, spacing: CGFloat) -> Bool {
      filters.width > 0 && oneRow(spacing) > width
    }
  }
}
