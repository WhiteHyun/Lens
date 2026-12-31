import SwiftUI

nonisolated struct ToastStackLayout: Layout {
  var isOpen: Bool

  func sizeThatFits(proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    ToastStackMetrics.size(of: sizes(of: subviews), isOpen: isOpen)
  }

  func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    let sizes = sizes(of: subviews)
    let tops = ToastStackMetrics.tops(of: sizes.map(\.height), isOpen: isOpen)
    for (index, subview) in subviews.enumerated() {
      subview.place(
        at: CGPoint(x: bounds.midX, y: bounds.minY + tops[index]),
        anchor: .top,
        proposal: ProposedViewSize(sizes[index]),
      )
    }
  }

  private func sizes(of subviews: Subviews) -> [CGSize] {
    guard !isOpen
    else { return subviews.map { $0.sizeThatFits(.unspecified) } }
    guard let front = subviews.first?.sizeThatFits(.unspecified)
    else { return [] }
    return Array(repeating: front, count: subviews.count)
  }
}

nonisolated struct ToastCardLayout: Layout {
  var isCovered: Bool
  var contentWidth: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    ToastStackMetrics.cardSize(ofContent: contentSize(of: subviews), offered: proposal, isCovered: isCovered)
  }

  func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    let size = ProposedViewSize(contentSize(of: subviews))
    for subview in subviews {
      subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: size)
    }
  }

  private func contentSize(of subviews: Subviews) -> CGSize {
    subviews.first?.sizeThatFits(ProposedViewSize(width: contentWidth, height: nil)) ?? .zero
  }
}

nonisolated enum ToastStackMetrics {
  static let maxWidth: CGFloat = 420
  static let spacing: CGFloat = 10
  static let layerPeek: CGFloat = 8
  static let layerScaleStep: CGFloat = 0.05

  static func contentWidth(in available: CGFloat) -> CGFloat {
    min(available, maxWidth)
  }

  static func cardSize(ofContent content: CGSize, offered: ProposedViewSize, isCovered: Bool) -> CGSize {
    guard isCovered
    else { return content }
    return CGSize(width: offered.width ?? content.width, height: offered.height ?? content.height)
  }

  static func scale(atDepth depth: Int, isOpen: Bool) -> CGFloat {
    isOpen ? 1 : 1 - layerScaleStep * CGFloat(depth)
  }

  static func tops(of heights: [CGFloat], isOpen: Bool) -> [CGFloat] {
    guard isOpen
    else { return heights.indices.map { layerPeek * CGFloat($0) } }
    var top: CGFloat = 0
    return heights.map { height in
      defer { top += height + spacing }
      return top
    }
  }

  static func size(of sizes: [CGSize], isOpen: Bool) -> CGSize {
    guard let front = sizes.first
    else { return .zero }
    let gaps = CGFloat(sizes.count - 1)
    guard isOpen
    else { return CGSize(width: front.width, height: front.height + layerPeek * gaps) }
    return CGSize(
      width: sizes.map(\.width).max() ?? 0,
      height: sizes.map(\.height).reduce(0, +) + spacing * gaps,
    )
  }
}
