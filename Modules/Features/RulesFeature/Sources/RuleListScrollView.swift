import AppKit
import LensFoundation
import RuleEditorUI
import SwiftUI

struct RuleListArrangement: Equatable {
  var rows: [RuleTree.Item]
  var openRuleID: UUID?
  var reveal: RulesFeature.State.Reveal?

  var awaitsFolder: Bool {
    guard let reveal, case .folder = reveal.row else { return false }
    return true
  }
}

struct RuleListScrollView<Rows: View>: View {
  private let arrangement: RuleListArrangement
  private let onDisappear: (CGFloat) -> Void
  private let rows: (RuleListScroller) -> Rows
  @State private var scroller: RuleListScroller

  init(
    arrangement: RuleListArrangement,
    offset: CGFloat,
    onDisappear: @escaping (CGFloat) -> Void,
    @ViewBuilder rows: @escaping (RuleListScroller) -> Rows,
  ) {
    self.arrangement = arrangement
    self.onDisappear = onDisappear
    self.rows = rows
    _scroller = State(initialValue: RuleListScroller(offset: offset))
  }

  var body: some View {
    ScrollView {
      rows(scroller)
        .modifier(RuleListHeight(arrangement: arrangement, scroller: scroller))
        .background { RuleListProbe(arrangement: arrangement, scroller: scroller) }
    }
    .onDisappear { onDisappear(scroller.offset) }
  }
}

struct RuleListRow: ViewModifier {
  let item: RuleTree.Item
  let reveal: RulesFeature.State.Reveal?
  let scroller: RuleListScroller

  private struct Placement: Equatable {
    let reveal: RulesFeature.State.Reveal
    let frame: CGRect
    let part: CGRect?

    init(_ reveal: RulesFeature.State.Reveal, part: Anchor<CGRect>?, in proxy: GeometryProxy) {
      let frame = proxy.frame(in: .named(RuleListScroller.space))
      self.reveal = reveal
      self.frame = frame
      self.part = part.map { proxy[$0].offsetBy(dx: frame.minX, dy: frame.minY) }
    }
  }

  func body(content: Content) -> some View {
    content.backgroundPreferenceValue(RuleEditorPartBounds.self) { parts in
      if let reveal, reveal.row == item {
        let part = reveal.part.flatMap { parts[$0] }
        Color.clear.onGeometryChange(for: Placement.self) {
          Placement(reveal, part: part, in: $0)
        } action: {
          scroller.rowPlaced(at: $0.frame, part: $0.part)
        }
      }
    }
  }
}

private struct RuleListHeight: ViewModifier {
  let arrangement: RuleListArrangement
  let scroller: RuleListScroller

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var settled: RuleListArrangement?

  private var isSettling: Bool {
    settled != arrangement
  }

  func body(content: Content) -> some View {
    content
      .coordinateSpace(.named(RuleListScroller.space))
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
        scroller.rowsResized(to: $0, isSettling: isSettling)
      }
      .frame(minHeight: isSettling && !reduceMotion ? scroller.tallest : nil, alignment: .top)
      .task(id: arrangement) { await arrangementChanged() }
  }

  private func arrangementChanged() async {
    settled = nil
    try? await Task.sleep(for: RuleListScroller.settlingTime)
    guard !Task.isCancelled else { return }
    scroller.rowsSettled()
    settled = arrangement
  }
}

private struct RuleListProbe: NSViewRepresentable {
  let arrangement: RuleListArrangement
  let scroller: RuleListScroller

  func makeNSView(context _: Context) -> ProbeView {
    ProbeView(scroller: scroller)
  }

  func updateNSView(_: ProbeView, context: Context) {
    scroller.rowsWillMove(
      to: arrangement,
      isAnimated: !context.environment.accessibilityReduceMotion && !context.transaction.disablesAnimations,
    )
  }

  final class ProbeView: NSView {
    private let scroller: RuleListScroller

    init(scroller: RuleListScroller) {
      self.scroller = scroller
      super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil, let enclosingScrollView {
        scroller.attach(to: enclosingScrollView)
      } else {
        scroller.detach()
      }
    }
  }
}
