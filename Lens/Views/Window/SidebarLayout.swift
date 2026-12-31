import AppKit
import DesignTokens
import DockUI
import MotionUI
import Observation
import SidebarUI
import SwiftUI

nonisolated enum SidebarWidth {
  static let standard: CGFloat = 256
  static let minimum: CGFloat = 220
  static let maximum: CGFloat = 480

  static func limit(window: CGFloat, page: CGFloat) -> CGFloat {
    max(minimum, min(maximum, window / 2, window - page))
  }

  static func fitted(_ width: CGFloat, limit: CGFloat) -> CGFloat {
    PaneRange(minimum: minimum, limit: limit).fitted(width)
  }

  static func dragged(from start: CGFloat, by distance: CGFloat, limit: CGFloat) -> CGFloat? {
    PaneRange(minimum: minimum, limit: limit).dragged(from: start, by: distance)
  }
}

@MainActor
@Observable
final class SidebarLayout {
  static let defaultsKey = "sidebarWidth"

  private(set) var preferred: CGFloat
  var windowSize: CGSize = .zero {
    didSet { fit() }
  }

  @ObservationIgnored var pageMinimum: CGFloat = 0 {
    didSet { fit() }
  }

  private(set) var limit: CGFloat = SidebarWidth.maximum
  @ObservationIgnored private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    let stored = defaults.double(forKey: Self.defaultsKey)
    preferred = stored > 0 ? stored : SidebarWidth.standard
  }

  var width: CGFloat {
    SidebarWidth.fitted(preferred, limit: limit)
  }

  func resize(to width: CGFloat) {
    guard preferred != width else { return }
    preferred = width
  }

  func keepWidth() {
    defaults.set(Double(preferred), forKey: Self.defaultsKey)
  }

  private func fit() {
    guard windowSize.width > 0 else { return }
    let limit = SidebarWidth.limit(window: windowSize.width, page: pageMinimum)
    guard self.limit != limit else { return }
    self.limit = limit
  }
}

@MainActor
@Observable
final class SidebarReveal {
  private(set) var isShown = false

  @ObservationIgnored var pointer: () -> (point: CGPoint, window: CGSize)? = { nil }
  @ObservationIgnored var sidebarWidth: () -> CGFloat = { SidebarWidth.standard }
  @ObservationIgnored var isHeld: () -> Bool = { false }
  @ObservationIgnored var willHide: () -> Void = {
  }

  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var waitsForExit = false

  static let delay: Duration = .milliseconds(150)
  static let interval: Duration = .milliseconds(100)
  static let slack: CGFloat = 75

  init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
  }

  func pointerEnteredEdge(reduceMotion: Bool = false) {
    guard !isShown, !waitsForExit else { return }
    task?.cancel()
    task = Task { [weak self, clock] in
      try? await clock.sleep(for: Self.delay)
      guard !Task.isCancelled, let self, !waitsForExit, isPointer(within: -12 ... 9) else { return }
      setShown(true, reduceMotion: reduceMotion)
      var wasHeld = false
      while !Task.isCancelled, isShown {
        try? await clock.sleep(for: Self.interval)
        guard !Task.isCancelled else { return }
        let held = isHeld()
        if !held, !wasHeld, !isPointer(within: -12 ... sidebarWidth() + Self.slack) {
          willHide()
          setShown(false, reduceMotion: reduceMotion)
        }
        wasHeld = held
      }
    }
  }

  func pointerLeftEdge() {
    waitsForExit = false
  }

  func sidebarToggled() {
    task?.cancel()
    task = nil
    isShown = false
    waitsForExit = isPointer(within: 0 ... SidebarEdgeSensor.width)
  }

  private func setShown(_ shown: Bool, reduceMotion: Bool) {
    withAnimation(MainWindow.sidebarSlide.unlessReduced(reduceMotion)) { isShown = shown }
  }

  private func isPointer(within strip: ClosedRange<CGFloat>) -> Bool {
    guard let (point, window) = pointer() else { return false }
    return strip.contains(point.x) && (0 ... window.height).contains(point.y)
  }
}

extension SidebarReveal {
  func follow(_ window: NSWindow, layout: SidebarLayout) {
    pointer = { [weak window] in
      window.map { ($0.mouseLocationOutsideOfEventStream, $0.frame.size) }
    }
    sidebarWidth = { [weak layout] in layout?.width ?? SidebarWidth.standard }
    isHeld = { [weak window, weak layout] in
      guard let window else { return false }
      return NSEvent.pressedMouseButtons != 0
        || RunLoop.main.currentMode == .eventTracking
        || window.attachedSheet != nil
        || window.childWindows?.contains(where: \.isVisible) == true
        || window.firstResponder is NSTextView
        && window.hasKeyboard(within: layout?.width ?? SidebarWidth.standard)
    }
    willHide = { [weak window, weak layout] in
      window?.releaseKeyboard(within: layout?.width ?? SidebarWidth.standard)
    }
  }
}

extension NSWindow {
  fileprivate func hasKeyboard(within width: CGFloat) -> Bool {
    guard let view = firstResponder as? NSView, let contentView, let frameView = contentView.superview else {
      return false
    }
    let frame = view.convert(view.visibleRect, to: nil)
    let center = CGPoint(x: frame.midX, y: frame.midY)
    return center.x < width
      && contentView.hitTest(frameView.convert(center, from: nil))?.isDescendant(of: view) == true
  }

  func releaseKeyboard(within width: CGFloat) {
    if hasKeyboard(within: width) {
      makeFirstResponder(nil)
    }
  }
}

struct SidebarEdgeSensor: NSViewRepresentable {
  let reveal: SidebarReveal

  nonisolated static let width: CGFloat = 4

  func makeNSView(context: Context) -> SensorView {
    let view = SensorView()
    update(view, context: context)
    return view
  }

  func updateNSView(_ view: SensorView, context: Context) {
    update(view, context: context)
  }

  private func update(_ view: SensorView, context: Context) {
    let reduceMotion = context.environment.accessibilityReduceMotion
    view.entered = { [reveal] in reveal.pointerEnteredEdge(reduceMotion: reduceMotion) }
    view.exited = { [reveal] in reveal.pointerLeftEdge() }
  }

  final class SensorView: NSView {
    var entered: () -> Void = {
    }

    var exited: () -> Void = {
    }

    override init(frame: NSRect) {
      super.init(frame: frame)
      addTrackingArea(NSTrackingArea(
        rect: .zero,
        options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
        owner: self,
      ))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    override func mouseEntered(with _: NSEvent) {
      entered()
    }

    override func mouseExited(with _: NSEvent) {
      exited()
    }
  }
}

struct SidebarPanel<Canvas: View>: ViewModifier {
  let layout: SidebarLayout
  let reveal: SidebarReveal
  let isCollapsed: Bool
  let frameChanged: (CGRect) -> Void
  @ViewBuilder let canvas: Canvas

  func body(content: Content) -> some View {
    let floats = isCollapsed && reveal.isShown
    let inset = floats ? SidebarMetrics.edgeInset : 0
    let shape = RoundedRectangle(cornerRadius: AppLayout.CornerRadius.xl, style: .continuous)
    content
      .frame(width: layout.width)
      .frame(maxHeight: .infinity)
      .background {
        if isCollapsed {
          shape
            .fill(Color.lensCanvas)
            .shadow(color: .black.opacity(floats ? 0.25 : 0), radius: 18, y: 6)
          Color.clear
            .overlay(alignment: .topLeading) {
              canvas
                .frame(width: layout.windowSize.width, height: layout.windowSize.height)
                .offset(x: -inset, y: -inset)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(SidebarFill.hairline, lineWidth: 1) }
            .contentShape(shape)
            .onTapGesture {
            }
        }
      }
      .onGeometryChange(for: CGRect.self) { proxy in
        proxy.frame(in: .global)
      } action: { frame in
        frameChanged(frame)
      }
      .padding(.vertical, inset)
      .offset(x: isCollapsed && !reveal.isShown ? -layout.width - AppLayout.Padding.xl : inset)
      .allowsHitTesting(!isCollapsed || reveal.isShown)
      .accessibilityHidden(isCollapsed && !reveal.isShown)
  }
}

struct SidebarContentInset: ViewModifier {
  let layout: SidebarLayout
  let isCollapsed: Bool
  let gap: CGFloat

  func body(content: Content) -> some View {
    content.padding(.leading, isCollapsed ? gap : layout.width)
  }
}

struct SidebarWidthFrame: ViewModifier {
  let layout: SidebarLayout

  func body(content: Content) -> some View {
    content.frame(width: layout.width)
  }
}

struct SidebarResizeHandle: View {
  let layout: SidebarLayout
  let reveal: SidebarReveal
  let window: NSWindow?
  let isCollapsed: Bool
  let setCollapsed: (Bool) -> Void

  @State private var start: (width: CGFloat, pointer: CGFloat)?
  @State private var pull: SidebarEdgePull = .init()
  @GestureState private var isDragging = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let width: CGFloat = 8

  var body: some View {
    Color.clear
      .frame(width: Self.width)
      .frame(maxHeight: .infinity)
      .contentShape(Rectangle())
      .pointerStyle(.columnResize)
      .gesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
          .updating($isDragging) { _, isDragging, _ in isDragging = true }
          .onChanged { dragged(by: $0.translation.width) }
      )
      .onChange(of: isDragging) { _, isDragging in
        if !isDragging {
          dragEnded()
        }
      }
      .onTapGesture(count: 2) { doubleClicked() }
      .offset(x: layout.width - SidebarMetrics.edgeInset)
      .allowsHitTesting(!isCollapsed || start != nil)
      .accessibilityElement()
      .accessibilityLabel("Resize Sidebar")
      .accessibilityValue(Text(verbatim: "\(Int(layout.width))"))
      .accessibilityAdjustableAction { direction in
        resize(by: direction == .increment ? SidebarMetrics.indent : -SidebarMetrics.indent)
      }
      .accessibilityHidden(isCollapsed)
      .accessibilityIdentifier("sidebar-resize")
  }

  private func dragged(by translation: CGFloat) {
    let pointer = NSEvent.mouseLocation.x
    if start == nil {
      pull.dragBegan(in: window)
    }
    let start = start ?? (layout.width, pointer - translation)
    self.start = start
    let distance = pointer - start.pointer
    pull.dragged(past: start.width + distance - SidebarWidth.fitted(.infinity, limit: layout.limit))
    guard let width = SidebarWidth.dragged(from: start.width, by: distance, limit: layout.limit) else {
      if !isCollapsed {
        layout.resize(to: start.width)
        setCollapsed(true)
      }
      return
    }
    if isCollapsed {
      setCollapsed(false)
    }
    layout.resize(to: width)
  }

  private func dragEnded() {
    start = nil
    pull.dragEnded(reduceMotion: reduceMotion)
    layout.keepWidth()
    if isCollapsed {
      reveal.sidebarToggled()
    }
  }

  private func doubleClicked() {
    withAnimation(MainWindow.sidebarSlide.unlessReduced(reduceMotion)) {
      layout.resize(to: SidebarWidth.standard)
    }
    layout.keepWidth()
  }

  private func resize(by step: CGFloat) {
    layout.resize(to: SidebarWidth.fitted(layout.width + step, limit: layout.limit))
    layout.keepWidth()
  }
}
