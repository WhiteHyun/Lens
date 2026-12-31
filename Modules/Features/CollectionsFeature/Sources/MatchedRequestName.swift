import SidebarUI
import SwiftUI

struct MatchedRequestName: View {
  let name: String
  let address: String

  var body: some View {
    MatchedNameLine {
      SidebarTitle(name)
      Text(verbatim: address)
        .font(.system(size: 12))
        .foregroundStyle(SidebarInk.quiet)
        .lineLimit(1)
        .truncationMode(.middle)
    }
  }
}

nonisolated struct MatchedNameLine: Layout {
  private static let spacing: CGFloat = 8

  struct Ideal {
    var name: CGSize
    var address: CGSize
  }

  func makeCache(subviews: Subviews) -> Ideal {
    Ideal(name: subviews[0].sizeThatFits(.unspecified), address: subviews[1].sizeThatFits(.unspecified))
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache ideal: inout Ideal) -> CGSize {
    let width = ideal.name.width + Self.spacing + ideal.address.width
    return CGSize(
      width: min(width, max(proposal.width ?? width, 0)),
      height: max(ideal.name.height, ideal.address.height),
    )
  }

  func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache ideal: inout Ideal) {
    let widths = Self.widths(name: ideal.name.width, address: ideal.address.width, in: bounds.width)
    subviews[0].place(
      at: CGPoint(x: bounds.minX, y: bounds.midY),
      anchor: .leading,
      proposal: ProposedViewSize(width: widths.name, height: ideal.name.height),
    )
    subviews[1].place(
      at: CGPoint(x: bounds.minX + widths.name + Self.spacing, y: bounds.midY),
      anchor: .leading,
      proposal: ProposedViewSize(width: widths.address, height: ideal.address.height),
    )
  }

  static func widths(name: CGFloat, address: CGFloat, in width: CGFloat) -> (name: CGFloat, address: CGFloat) {
    let room = max(width - spacing, 0)
    let nameWidth = min(name, room - min(address, room / 2))
    let addressRoom = room - nameWidth
    return (nameWidth, address - addressRoom > 0.5 ? addressRoom : address)
  }
}
