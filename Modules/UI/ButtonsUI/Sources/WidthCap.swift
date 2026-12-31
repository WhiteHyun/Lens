import SwiftUI

nonisolated struct WidthCap: Layout {
  let maxWidth: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    let capped = capped(proposal)
    return subviews.reduce(into: CGSize.zero) { size, subview in
      let fit = subview.sizeThatFits(capped)
      size.width = max(size.width, fit.width)
      size.height = max(size.height, fit.height)
    }
  }

  func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    for subview in subviews {
      subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
  }

  private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
    ProposedViewSize(width: min(proposal.width ?? maxWidth, maxWidth), height: proposal.height)
  }
}

extension View {
  public func cappedWidth(_ maxWidth: CGFloat) -> some View {
    WidthCap(maxWidth: maxWidth) { self }
  }
}
