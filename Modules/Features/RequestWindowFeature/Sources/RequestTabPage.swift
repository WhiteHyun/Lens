import DesignTokens
import SwiftUI

struct RequestTabPage<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    GeometryReader { place in
      ScrollView {
        RequestTabPageLayout(room: max(0, place.size.height - AppLayout.Padding.lg * 2)) { content }
          .padding(AppLayout.Padding.lg)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
  }
}

extension View {
  func fillsRequestTab(_ isFilling: Bool) -> some View {
    layoutValue(key: FillsRequestTab.self, value: isFilling)
  }
}

private nonisolated struct FillsRequestTab: LayoutValueKey {
  static let defaultValue = false
}

private nonisolated struct RequestTabPageLayout: Layout {
  let room: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    subviews.reduce(.zero) { size, subview in
      let own = subview.sizeThatFits(offer(proposal, to: subview))
      return CGSize(width: max(size.width, own.width), height: max(size.height, own.height))
    }
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    for subview in subviews {
      subview.place(at: bounds.origin, proposal: offer(proposal, to: subview))
    }
  }

  private func offer(_ proposal: ProposedViewSize, to subview: LayoutSubview) -> ProposedViewSize {
    ProposedViewSize(width: proposal.width, height: subview[FillsRequestTab.self] ? room : proposal.height)
  }
}
