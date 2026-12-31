import AppKit
import SwiftUI
import Testing
@testable import ButtonsUI

@MainActor
struct WidthCapTests {
  private var short: some View {
    Text(verbatim: "Staging").lineLimit(1)
  }

  private var long: some View {
    Text(verbatim: String(repeating: "Staging ", count: 12)).lineLimit(1)
  }

  @Test
  func `a short name keeps its own width in a wide row`() {
    let own = width(of: short.fixedSize(), offered: 400)

    #expect(own < 160)
    #expect(width(of: short.cappedWidth(160), offered: 400) == own)
  }

  @Test
  func `a long name stops at the cap`() {
    let capped = width(of: long.cappedWidth(160), offered: 400)

    #expect(capped <= 160)
    #expect(capped > 120)
  }

  @Test
  func `a name gives way where the row has less than the cap`() {
    #expect(width(of: long.cappedWidth(160), offered: 90) <= 90)
  }

  @Test
  func `two views under one cap take the wider one's width`() {
    let both = Group {
      short
      long
    }

    #expect(width(of: both.cappedWidth(160), offered: 400) == width(of: long.cappedWidth(160), offered: 400))
  }

  private func width(of view: some View, offered: CGFloat) -> CGFloat {
    NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: offered, height: 40)).width
  }
}
