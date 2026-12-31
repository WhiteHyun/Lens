import AppKit
import SwiftUI

struct PaneEdgeGrip: NSViewRepresentable {
  enum Event: Equatable {
    case dragged(CGFloat)
    case letGo
    case takenBack
    case doubleClicked
  }

  let isLevel: Bool
  let glide: PaneGlide
  let happened: (Event) -> Void

  func makeNSView(context _: Context) -> PointerGripView {
    PointerGripView()
  }

  func updateNSView(_ view: PointerGripView, context _: Context) {
    view.axis = isLevel ? .vertical : .horizontal
    view.happened = gripMoved
    glide.view = view
  }

  static func dismantleNSView(_ view: PointerGripView, coordinator _: ()) {
    view.forget()
  }

  private func gripMoved(_ event: PointerGripView.Event) {
    switch event {
    case let .dragged(start, place): happened(.dragged(isLevel ? place.y - start.y : place.x - start.x))
    case let .clicked(count) where count.isMultiple(of: 2): happened(.doubleClicked)
    case .clicked: break
    case .letGo: happened(.letGo)
    case .takenBack: happened(.takenBack)
    }
  }
}
