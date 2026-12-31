import DockUI
import MotionUI
import SwiftUI

struct TrafficChatSplit<Workspace: View, Chat: View>: View {
  let isPresented: Bool
  let swapped: Bool
  let reorder: (Bool) -> Void
  let minimize: () -> Void
  @ViewBuilder var workspace: () -> Workspace
  @ViewBuilder var chat: () -> Chat
  @AppStorage("trafficChat.width") private var width = 0.0
  @AppStorage("trafficChat.height") private var height = 0.0
  @State private var edgeDrag: ChatEdgeDrag?
  @State private var motion: ChatPaneMotion
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(
    isPresented: Bool,
    swapped: Bool,
    reorder: @escaping (Bool) -> Void,
    minimize: @escaping () -> Void,
    @ViewBuilder workspace: @escaping () -> Workspace,
    @ViewBuilder chat: @escaping () -> Chat,
  ) {
    self.isPresented = isPresented
    self.swapped = swapped
    self.reorder = reorder
    self.minimize = minimize
    self.workspace = workspace
    self.chat = chat
    _motion = State(initialValue: ChatPaneMotion(swapped: swapped))
  }

  private var isDraggedShut: Bool {
    edgeDrag?.isShut == true
  }

  var body: some View {
    GeometryReader { geometry in
      let size = geometry.size
      let beside = size.width >= ChatPaneSizing.splitWidth
      let extent = edgeDrag?.extent
        ?? ChatPaneSizing.extent(in: size, preferred: beside ? width : height, beside: beside)
      let slots = ChatPaneSlots(size: size, beside: beside, extent: extent)
      let swapped = motion.swapped
      ChatColumns(slots: slots, swapped: swapped, isAway: isDraggedShut) {
        workspace()
          .environment(\.isPaneResizing, edgeDrag != nil && beside)
          .environment(\.chatPaneHold, ChatPaneHold(pane: .workspace, motion: motion))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .modifier(ChatPanePosed(pane: .workspace, motion: motion))
          .zIndex(motion.front == .workspace ? 1 : 0)
        if isPresented {
          PaneEdge(
            edgeSide(slots.edge(swapped: swapped)),
            mark: .grabber,
            length: extent,
            range: ChatPaneSizing.range(in: size, beside: beside),
            standard: ChatPaneSizing.extent(in: size, preferred: 0, beside: beside),
            canClose: true,
            isClosed: isDraggedShut,
            label: "Resize chat",
            identifier: "trafficChatEdge",
          ) { edgeChanged($0, extent: extent, beside: beside) }
            .animation(.lensToggle.unlessReduced(reduceMotion)) {
              $0.opacity(isDraggedShut || motion.isUnderWay ? 0 : 1)
            }
          chat()
            .environment(\.chatPaneHold, ChatPaneHold(pane: .chat, motion: motion))
            .frame(width: beside ? extent : nil, height: beside ? nil : extent)
            .modifier(ChatPanePosed(pane: .chat, motion: motion))
            .opacity(isDraggedShut ? 0 : 1)
            .transition(.move(edge: beside ? (swapped ? .leading : .trailing) : (swapped ? .top : .bottom))
              .combined(with: .opacity))
        }
      }
      .animation(reduceMotion ? nil : .lensToggle, value: isPresented && !isDraggedShut)
      .background { ChatPaneClockView(clock: motion.clock) }
      .onChange(of: slots, initial: true) { motion.slots = slots }
    }
    .onChange(of: reduceMotion, initial: true) { motion.reduceMotion = reduceMotion }
    .onChange(of: swapped) { motion.orderChanged(to: swapped, isPresented: isPresented) }
    .onChange(of: isPresented) { motion.finish() }
    .onAppear { motion.ordered = reorder }
    .onDisappear { motion.finish() }
  }

  private func edgeSide(_ edge: CGRectEdge) -> Edge {
    switch edge {
    case .minXEdge: .trailing
    case .maxXEdge: .leading
    case .minYEdge: .bottom
    case .maxYEdge: .top
    }
  }

  private func edgeChanged(_ change: PaneEdge.Change, extent: CGFloat, beside: Bool) {
    switch change {
    case let .resized(extent):
      edgeDrag = ChatEdgeDrag(extent: extent)

    case .closed:
      edgeDrag = ChatEdgeDrag(extent: edgeDrag?.extent ?? extent, isShut: true)

    case .ended:
      if isDraggedShut {
        minimize()
      } else if let edgeDrag {
        keep(edgeDrag.extent, beside: beside)
      }
      edgeDrag = nil

    case .cancelled:
      edgeDrag = nil

    case .standard:
      keep(0, beside: beside)
      edgeDrag = nil
    }
  }

  private func keep(_ extent: CGFloat, beside: Bool) {
    if beside {
      width = extent
    } else {
      height = extent
    }
  }
}

private struct ChatEdgeDrag {
  var extent: CGFloat
  var isShut = false
}

enum ChatPaneSizing {
  static let splitWidth: CGFloat = 584 + MainWindow.panelGap + 320

  static func range(in size: CGSize, beside: Bool) -> PaneRange {
    let limit = beside ? size.width - 584 - MainWindow.panelGap : size.height - 236 - MainWindow.panelGap
    let minimum: CGFloat = beside ? 320 : 228
    return PaneRange(minimum: max(min(minimum, limit), 0), limit: max(limit, 0))
  }

  static func extent(in size: CGSize, preferred: CGFloat, beside: Bool) -> CGFloat {
    let standard = beside ? size.width * 0.38 : size.height * 0.48
    return range(in: size, beside: beside).fitted(preferred > 0 ? preferred : standard)
  }
}

private struct ChatColumns: Layout {
  let slots: ChatPaneSlots
  let swapped: Bool
  let isAway: Bool

  func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
    proposal.replacingUnspecifiedDimensions()
  }

  func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    guard let workspace = subviews.first else { return }
    guard subviews.count == 3 else {
      workspace.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
      return
    }
    let bounds = isAway ? grown(bounds, by: slots.extent + MainWindow.panelGap, at: slots.edge(swapped: swapped)) : bounds
    let rects = slots.rects(in: bounds, swapped: swapped)
    for (view, rect) in zip(subviews, [rects.workspace, rects.grip, rects.chat]) {
      view.place(at: rect.origin, anchor: .topLeading, proposal: ProposedViewSize(rect.size))
    }
  }

  private func grown(_ bounds: CGRect, by length: CGFloat, at edge: CGRectEdge) -> CGRect {
    var bounds = bounds
    switch edge {
    case .minXEdge:
      bounds.origin.x -= length
      bounds.size.width += length

    case .maxXEdge:
      bounds.size.width += length

    case .minYEdge:
      bounds.origin.y -= length
      bounds.size.height += length

    case .maxYEdge:
      bounds.size.height += length
    }
    return bounds
  }
}
