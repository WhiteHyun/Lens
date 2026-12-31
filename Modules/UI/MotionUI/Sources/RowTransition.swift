import SwiftUI

extension AnyTransition {
  public static var lensRow: AnyTransition {
    .modifier(active: RowOpening(fraction: 0), identity: RowOpening(fraction: 1))
  }
}

private struct RowOpening: ViewModifier, Animatable {
  var fraction: CGFloat

  nonisolated var animatableData: CGFloat {
    get { fraction }
    set { fraction = newValue }
  }

  func body(content: Content) -> some View {
    RowOpeningLayout(fraction: fraction) {
      content.clipShape(RowOpeningClip(fraction: fraction))
    }
    .opacity(fraction)
  }
}

private nonisolated struct RowOpeningLayout: Layout {
  var fraction: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    let size = subviews.first?.sizeThatFits(proposal) ?? .zero
    return CGSize(width: size.width, height: size.height * fraction)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    subviews.first?.place(at: bounds.origin, proposal: proposal)
  }
}

private nonisolated struct RowOpeningClip: Shape {
  private static let ring: CGFloat = 8

  let fraction: CGFloat

  func path(in rect: CGRect) -> Path {
    let outset = Self.ring
    let height = fraction < 1 ? rect.height * fraction : rect.height + outset
    return Path(CGRect(x: rect.minX - outset, y: rect.minY - outset, width: rect.width + outset * 2, height: height + outset))
  }
}
