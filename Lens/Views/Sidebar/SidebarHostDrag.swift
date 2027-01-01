import AppKit
import MotionUI
import Observation
import SidebarUI
import SwiftUI

@MainActor
@Observable
final class SidebarHostDrag {
  static let viewport = "sidebarCaptureList"

  private(set) var held: String?
  private(set) var isSettling = false
  private(set) var heldOffset: CGFloat = 0
  private var line: LineDrag?
  private var frozen: [SidebarCapture.Host]?

  @ObservationIgnored weak var scrollView: NSScrollView?
  @ObservationIgnored var reduceMotion = false
  @ObservationIgnored var feedback = {
    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
  }

  @ObservationIgnored private var start: (pointer: CGFloat, scrolled: CGFloat) = (0, 0)
  @ObservationIgnored private var pointer: CGFloat = 0
  @ObservationIgnored private var isSpent = false
  @ObservationIgnored private var settling: Task<Void, Never>?
  @ObservationIgnored private lazy var follower: DragFollower = .init(
    axis: .vertical,
    pointer: { [weak self] in self.flatMap { $0.isFollowing ? $0.pointer : nil } },
    scrolled: { [weak self] in self?.follow() },
    cancelled: { [weak self] in self?.dragCancelled() },
    ended: { [weak self] in self?.follower.stop() },
  )

  var isFollowing: Bool {
    held != nil && !isSettling
  }

  func shown(_ hosts: [SidebarCapture.Host]) -> [SidebarCapture.Host] {
    guard let frozen else { return hosts }
    let current = Dictionary(hosts.map { ($0.host, $0) }) { first, _ in first }
    return frozen.map { current[$0.host] ?? $0 }
  }

  func offset(of host: String, at index: Int) -> CGFloat {
    host == held ? heldOffset : line?.offset(at: index) ?? 0
  }

  func pointerMoved(_ host: String, in hosts: [SidebarCapture.Host], among places: Range<Int>, from: CGFloat, to: CGFloat) {
    guard !isSpent else { return }
    pointer = to
    if !isFollowing {
      pickUp(host, in: hosts, among: places, from: from)
    }
    follow()
  }

  func pointerReleased() -> [String]? {
    isSpent = false
    guard isFollowing, let line, let frozen else { return nil }
    settle()
    return line.target == line.start ? nil : line.order(of: frozen.map(\.host))
  }

  func dragCancelled() {
    guard isFollowing else { return }
    isSpent = true
    line?.returnHome()
    settle()
  }

  func finish() {
    settling?.cancel()
    settling = nil
    follower.stop()
    guard held != nil else { return }
    held = nil
    line = nil
    frozen = nil
    heldOffset = 0
    isSettling = false
  }

  func scroll(at time: TimeInterval, frames: Double) {
    follower.scroll(at: time, frames: frames)
  }

  private var scrolled: CGFloat {
    scrollView?.contentView.bounds.minY ?? 0
  }

  private func pickUp(_ host: String, in hosts: [SidebarCapture.Host], among places: Range<Int>, from: CGFloat) {
    finish()
    guard
      let index = hosts.firstIndex(where: { $0.host == host }), let last = places.last,
      let line = LineDrag(index, of: hosts.map { _ in SidebarMetrics.rowPitch }, among: places.lowerBound ... last)
    else { return }
    start = (from, scrolled)
    self.line = line
    frozen = hosts
    held = host
    if let scrollView {
      follower.start(in: scrollView, scrolling: scrollView)
    }
  }

  private func follow() {
    guard isFollowing, var next = line else { return }
    let isAtAnotherPlace = next.move(to: pointer - start.pointer + scrolled - start.scrolled)
    heldOffset = next.offset
    if isAtAnotherPlace {
      line = next
      feedback()
    }
  }

  private func settle() {
    follower.stop()
    line?.settle()
    isSettling = true
    heldOffset = line?.offset ?? 0
    settling = Task {
      try? await Task.sleep(for: .milliseconds(reduceMotion ? 32 : 162))
      if !Task.isCancelled {
        finish()
      }
    }
  }
}

struct SidebarHostRows<Row: View>: View {
  let hosts: [SidebarCapture.Host]
  let mutedCount: Int
  let moved: ([String]) -> Void
  @ViewBuilder let row: (Int, SidebarCapture.Host) -> Row

  @State private var drag: SidebarHostDrag = .init()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let shown = drag.shown(hosts)
    VStack(spacing: SidebarMetrics.rowSpacing) {
      ForEach(shown.enumerated(), id: \.element.host) { index, host in
        row(index, host)
          .modifier(SidebarHostDragging(
            host: host.host,
            index: index,
            drag: drag,
            pointerMoved: { from, to in
              let active = hosts.count - mutedCount
              drag.pointerMoved(
                host.host,
                in: hosts,
                among: index < active ? 0 ..< active : active ..< hosts.count,
                from: from,
                to: to,
              )
            },
            pointerReleased: pointerReleased,
          ))
      }
    }
    .compositingGroup()
    .background { SidebarScrollProbe(drag: drag) }
    .onChange(of: reduceMotion, initial: true) { drag.reduceMotion = reduceMotion }
    .onDisappear { drag.finish() }
  }

  private func pointerReleased() {
    if let order = drag.pointerReleased() {
      moved(order)
    }
  }
}

private struct SidebarHostDragging: ViewModifier {
  let host: String
  let index: Int
  let drag: SidebarHostDrag
  let pointerMoved: (_ from: CGFloat, _ to: CGFloat) -> Void
  let pointerReleased: () -> Void

  @GestureState private var isDragging = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    let isHeld = drag.held == host
    let offset = drag.offset(of: host, at: index)
    let moves = drag.held != nil && (!isHeld || drag.isSettling)
    content
      .background {
        if isHeld {
          RoundedRectangle(cornerRadius: SidebarMetrics.rowRadius, style: .continuous)
            .padding(.leading, SidebarMetrics.indent)
            .blendMode(.destinationOut)
        }
      }
      .offset(y: offset)
      .animation(moves ? Animation.sidebarPart.unlessReduced(reduceMotion) : nil, value: offset)
      .zIndex(isHeld ? 1 : 0)
      .highPriorityGesture(gesture)
      .onChange(of: isDragging) { _, isDragging in
        if !isDragging {
          pointerReleased()
        }
      }
  }

  private var gesture: some Gesture {
    DragGesture(minimumDistance: SidebarMetrics.dragDistance, coordinateSpace: .named(SidebarHostDrag.viewport))
      .updating($isDragging) { _, isDragging, _ in isDragging = true }
      .onChanged { pointerMoved($0.startLocation.y, $0.location.y) }
  }
}

private struct SidebarScrollProbe: NSViewRepresentable {
  let drag: SidebarHostDrag

  func makeNSView(context _: Context) -> ProbeView {
    ProbeView(drag: drag)
  }

  func updateNSView(_: ProbeView, context _: Context) {
  }

  final class ProbeView: NSView {
    private let drag: SidebarHostDrag

    init(drag: SidebarHostDrag) {
      self.drag = drag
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
      drag.scrollView = enclosingScrollView
    }
  }
}
