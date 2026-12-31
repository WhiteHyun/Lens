import LensFoundation
import MotionUI
import SidebarUI
import SwiftUI

struct OutlineDragScene<Content: View>: View {
  let controller: OutlineDragController
  let selection: CollectionsSelection?
  @ViewBuilder let content: (CollectionsOutline.Row) -> Content

  var body: some View {
    if let drag = controller.drag {
      ZStack(alignment: .topLeading) {
        OtherRows(controller: controller, drag: drag, selection: selection, content: content)
        HeldRows(controller: controller, drag: drag, selection: selection, content: content)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(.horizontal, SidebarMetrics.edgeInset)
      .clipped()
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }
}

private struct OtherRows<Content: View>: View {
  let controller: OutlineDragController
  let drag: OutlineDrag
  let selection: CollectionsSelection?
  @ViewBuilder let content: (CollectionsOutline.Row) -> Content

  var body: some View {
    let held = Set(drag.held.map(\.item))
    let margin = CGFloat(held.count + 1) * SidebarMetrics.rowPitch
    let shown = -controller.origin - margin ..< -controller.origin + controller.height + margin
    ZStack(alignment: .topLeading) {
      ZStack(alignment: .topLeading) {
        ForEach(drag.layout.cards.filter { !held.contains($0.id) }) { card in
          SidebarCard()
            .frame(height: card.height)
            .offset(y: card.top)
        }
      }
      .modifier(UnderHeldRows(controller: controller, drag: drag, isCut: !drag.joinsCard))
      ZStack(alignment: .topLeading) {
        ForEach(drag.layout.places.filter { !held.contains($0.id) && $0.span.overlaps(shown) }) { place in
          OutlineRowPicture(
            row: place.row,
            selection: selection,
            receiving: place.id == drag.receiver,
            content: content,
          )
          .offset(y: place.top)
        }
      }
      .modifier(UnderHeldRows(controller: controller, drag: drag, isCut: true))
    }
  }
}

private struct UnderHeldRows: ViewModifier {
  let controller: OutlineDragController
  let drag: OutlineDrag
  let isCut: Bool

  func body(content: Content) -> some View {
    content
      .offset(y: controller.origin)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .mask {
        Rectangle()
          .overlay(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: drag.holdsCard ? SidebarMetrics.cardRadius : SidebarMetrics.rowRadius)
              .modifier(HeldCardFrame(drag: drag))
              .padding(.horizontal, drag.joinsCard ? SidebarMetrics.cardInset : 0)
              .opacity(isCut ? 1 : 0)
              .modifier(HeldPlace(controller: controller, drag: drag))
              .blendMode(.destinationOut)
          }
          .compositingGroup()
      }
  }
}

private struct HeldRows<Content: View>: View {
  let controller: OutlineDragController
  let drag: OutlineDrag
  let selection: CollectionsSelection?
  @ViewBuilder let content: (CollectionsOutline.Row) -> Content

  var body: some View {
    let pitch = SidebarMetrics.rowPitch
    ZStack(alignment: .topLeading) {
      if drag.holdsCard {
        SidebarCard()
          .modifier(HeldCardFrame(drag: drag))
      }
      ForEach(drag.held.prefix(Int(controller.height / pitch) + 2).enumerated(), id: \.element.id) { index, row in
        OutlineRowPicture(row: row, selection: selection, content: content)
          .offset(y: CGFloat(index) * pitch)
      }
    }
    .modifier(HeldPlace(controller: controller, drag: drag))
  }
}

private struct HeldCardFrame: ViewModifier {
  let drag: OutlineDrag

  func body(content: Content) -> some View {
    let inset = drag.holdsCard ? SidebarMetrics.cardInset : 0
    let rows = CGFloat(drag.held.count) * SidebarMetrics.rowPitch - SidebarMetrics.rowSpacing
    content
      .frame(height: rows + 2 * inset)
      .padding(.leading, CGFloat(drag.held[0].depth) * SidebarMetrics.indent)
      .offset(y: -inset)
  }
}

private struct HeldPlace: ViewModifier {
  let controller: OutlineDragController
  let drag: OutlineDrag
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    let part = Animation.sidebarPart.unlessReduced(reduceMotion)
    content
      .animation(part, value: drag.target)
      .offset(y: controller.heldTop)
      .opacity(controller.isSettling && drag.target.gap == nil ? 0 : 1)
      .animation(controller.isSettling ? part : nil, value: controller.heldTop)
      .animation(part, value: controller.isSettling)
  }
}

private struct OutlineRowPicture<Content: View>: View {
  let row: CollectionsOutline.Row
  let selection: CollectionsSelection?
  var receiving = false
  @ViewBuilder let content: (CollectionsOutline.Row) -> Content

  var body: some View {
    content(row)
      .sidebarRow(depth: row.depth, selected: selection == row.selection, alone: !row.isOnCard, receiving: receiving)
      .padding(.horizontal, SidebarMetrics.cardInset)
  }
}
