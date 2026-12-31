import SwiftUI

public struct SidebarTitle: View {
  let text: String

  public init(_ text: String) {
    self.text = text
  }

  public var body: some View {
    FadingLine {
      Text(verbatim: text)
        .lineLimit(1)
      LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
        .blendMode(.destinationOut)
    }
    .clipped()
    .compositingGroup()
  }
}

private nonisolated struct FadingLine: Layout {
  private static let fade: CGFloat = 24

  func makeCache(subviews: Subviews) -> CGSize {
    subviews[0].sizeThatFits(.unspecified)
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache line: inout CGSize) -> CGSize {
    CGSize(width: min(line.width, max(proposal.width ?? line.width, 0)), height: line.height)
  }

  func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache line: inout CGSize) {
    subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(line))
    let isCut = line.width - bounds.width > 0.5
    subviews[1].place(
      at: CGPoint(x: bounds.maxX, y: bounds.minY),
      anchor: .topTrailing,
      proposal: ProposedViewSize(width: isCut ? Self.fade : 0, height: bounds.height),
    )
  }
}
