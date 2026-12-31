import DesignTokens
import MotionUI
import SwiftUI

struct HeldRequestTab: View {
  let tab: RequestTabItem
  let place: RequestTabLayout.Place
  let isSelected: Bool
  let accent: Color
  let drag: RequestTabDragController

  @State private var isPickedUp = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var isLifted: Bool {
    isPickedUp && !drag.isSettling
  }

  var body: some View {
    RequestTabButton(
      tab: tab,
      titleWidth: place.titleWidth,
      isCut: place.isCut,
      isSelected: isSelected,
      pointed: .title,
      isMarkHeld: false,
      accent: accent,
      select: {
      },
    )
    .overlay(alignment: .bottomLeading) { underline }
    .background { card }
    .geometryGroup()
    .offset(x: drag.x)
    .animation(drag.isSettling ? Animation.requestTabSettle.unlessReduced(reduceMotion) : nil, value: drag.x)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onAppear { isPickedUp = true }
  }

  private var card: some View {
    RequestTabCard(color: .lensBackgroundDefault)
      .shadow(color: .black.opacity(isLifted ? 0.16 : 0), radius: 3, y: 1)
      .animation(.lensHover.unlessReduced(reduceMotion), value: isLifted)
  }

  @ViewBuilder
  private var underline: some View {
    if isSelected {
      Rectangle()
        .fill(accent)
        .frame(width: place.titleWidth, height: 2)
    }
  }
}

struct RequestTabParting: ViewModifier {
  let id: UUID
  let drag: RequestTabDragController
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var offset: CGFloat {
    drag.offsets[id] ?? 0
  }

  func body(content: Content) -> some View {
    content
      .offset(x: offset)
      .animation(drag.held == nil ? nil : Animation.requestTabsPart.unlessReduced(reduceMotion), value: offset)
      .opacity(drag.held == id ? 0 : 1)
  }
}

extension Animation {
  fileprivate static let requestTabsPart: Animation = .timingCurve(0.25, 0.46, 0.45, 0.94, duration: 0.12)
  fileprivate static let requestTabSettle: Animation = .timingCurve(
    0.25,
    0.46,
    0.45,
    0.94,
    duration: RequestTabDragController.settlingTime,
  )
}
