import AppKit
import SwiftUI

enum SeedThemePointerFeedback {
  enum Cursor: Equatable {
    case arrow
    case openHand
    case closedHand
    case pointingHand

    @MainActor
    var native: NSCursor {
      switch self {
      case .arrow: .arrow
      case .openHand: .openHand
      case .closedHand: .closedHand
      case .pointingHand: .pointingHand
      }
    }
  }

  static func cursor(isEnabled: Bool, isTracking: Bool, hovered: Cursor?) -> Cursor {
    guard isEnabled else { return .arrow }
    return isTracking ? .closedHand : (hovered ?? .arrow)
  }

  static func sineThumbContains(_ point: CGPoint, value: Double) -> Bool {
    let size = SeedThemeSinePresentation.thumbSize(value: value)
    let center = SeedThemeSinePresentation.thumbCenter(value: value)
    return CGRect(
      x: center.x - size.width / 2,
      y: center.y - size.height / 2,
      width: size.width,
      height: size.height,
    ).contains(point)
  }

  static func sineEndContains(pointerX: Double, value: Double) -> Bool {
    let width = SeedThemeSinePresentation.size.width
    let halfWidth = SeedThemeSinePresentation.initialThumbWidth
    let lower = max(value * width - halfWidth, -halfWidth)
    let upper = min(value * width + halfWidth, width + halfWidth)
    return lower <= pointerX && pointerX <= upper
  }

  static let sineTrackingHeight = SeedThemeSinePresentation.size.height + SeedThemeSinePresentation.maxAmplitude
  static let sineCoordinateOffset: CGPoint = .init(x: 0, y: -SeedThemeSinePresentation.maxAmplitude / 2)

  static func noiseIndicatorContains(_ point: CGPoint, noise: Double) -> Bool {
    let angle = noise * 2 * .pi
    let dx = point.x - 40
    let dy = point.y - 40
    let unrotated = CGPoint(
      x: dx * cos(angle) + dy * sin(angle),
      y: -dx * sin(angle) + dy * cos(angle),
    )
    return CGRect(x: -4, y: -40, width: 8, height: 16).contains(unrotated)
  }

  static func noiseCenterContains(_ point: CGPoint) -> Bool {
    hypot(point.x - 40, point.y - 40) <= 20
  }

  static func noiseCursor(at point: CGPoint, noise: Double) -> Cursor {
    if noiseIndicatorContains(point, noise: noise) {
      return .openHand
    }
    if noiseCenterContains(point) {
      return .pointingHand
    }
    return .arrow
  }

  static func padControlContains(_ point: CGPoint) -> Bool {
    CGRect(x: 114, y: 24, width: 112, height: 32).contains(point)
      || CGRect(x: 134, y: 292, width: 72, height: 32).contains(point)
  }

  static func padKnob(at point: CGPoint, in knobs: [SeedThemeCore.Knob]) -> SeedThemeCore.Knob? {
    guard !padControlContains(point) else { return nil }
    return knobs.sorted { $0.isSelected && !$1.isSelected }.first { knob in
      hypot(point.x - (170 + knob.x * 170), point.y - (170 + knob.y * 170))
        <= (knob.isSelected ? 22.5 : 13.5)
    }
  }
}

struct SeedThemePointerSurface: View {
  @Environment(\.seedThemeIsStaticRender) private var seedThemeIsStaticRender
  var onBegin: () -> Void
  var onChange: (CGPoint) -> Void
  var onEnd: () -> Void
  var onBeginAt: ((CGPoint) -> Void)?
  var updatesOnMouseUp = true
  var isEnabled = true
  var coordinateOffset: CGPoint = .zero
  var acceptsInputAt: ((CGPoint) -> Bool)?
  var onHover: ((CGPoint?) -> Void)?
  var hoverCursor: ((CGPoint) -> SeedThemePointerFeedback.Cursor)?
  var onEndAt: ((CGPoint) -> Void)?
  var cursorAfterEnd: ((CGPoint) -> SeedThemePointerFeedback.Cursor)?
  var minimumDragDistance: CGFloat = 0
  var onTap: ((CGPoint) -> Void)?

  var body: some View {
    if seedThemeIsStaticRender {
      Color.clear
    } else {
      SeedThemeNativePointerSurface(configuration: self)
    }
  }
}

private struct SeedThemeNativePointerSurface: NSViewRepresentable {
  let configuration: SeedThemePointerSurface

  func makeNSView(context _: Context) -> SeedThemePointerView {
    let view = SeedThemePointerView(
      onBegin: configuration.onBegin,
      onChange: configuration.onChange,
      onEnd: configuration.onEnd,
    )
    configure(view)
    return view
  }

  func updateNSView(_ view: SeedThemePointerView, context _: Context) {
    configure(view)
    view.scheduleHoverRefresh()
  }

  private func configure(_ view: SeedThemePointerView) {
    view.onBegin = configuration.onBegin
    view.onChange = configuration.onChange
    view.onEnd = configuration.onEnd
    view.onBeginAt = configuration.onBeginAt
    view.updatesOnMouseUp = configuration.updatesOnMouseUp
    view.isEnabled = configuration.isEnabled
    view.coordinateOffset = configuration.coordinateOffset
    view.acceptsInputAt = configuration.acceptsInputAt
    view.onHover = configuration.onHover
    view.hoverCursor = configuration.hoverCursor
    view.onEndAt = configuration.onEndAt
    view.cursorAfterEnd = configuration.cursorAfterEnd
    view.minimumDragDistance = configuration.minimumDragDistance
    view.onTap = configuration.onTap
  }

  static func dismantleNSView(_ view: SeedThemePointerView, coordinator _: ()) {
    view.stopTracking()
  }
}

final class SeedThemePointerView: NSView {
  var onBegin: () -> Void
  var onChange: (CGPoint) -> Void
  var onEnd: () -> Void
  var onBeginAt: ((CGPoint) -> Void)?
  var updatesOnMouseUp = true
  var isEnabled = true
  var coordinateOffset: CGPoint = .zero
  var acceptsInputAt: ((CGPoint) -> Bool)?
  var onHover: ((CGPoint?) -> Void)?
  var hoverCursor: ((CGPoint) -> SeedThemePointerFeedback.Cursor)?
  var onEndAt: ((CGPoint) -> Void)?
  var cursorAfterEnd: ((CGPoint) -> SeedThemePointerFeedback.Cursor)?
  var minimumDragDistance: CGFloat = 0
  var onTap: ((CGPoint) -> Void)?
  private(set) var isTracking = false
  private(set) var hoveredPoint: CGPoint?
  private(set) var currentCursor = SeedThemePointerFeedback.Cursor.arrow
  private var pointerArea: NSTrackingArea?
  private var refreshPending = false
  private var preservesReleaseFeedback = false
  private var pointerDownLocation: CGPoint?
  private var windowObservers: [any NSObjectProtocol] = []
  private weak var previousResponder: NSResponder?

  init(onBegin: @escaping () -> Void, onChange: @escaping (CGPoint) -> Void, onEnd: @escaping () -> Void) {
    self.onBegin = onBegin; self.onChange = onChange; self.onEnd = onEnd
    super.init(frame: .zero)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is unavailable")
  }

  override var isFlipped: Bool {
    true
  }

  override var acceptsFirstResponder: Bool {
    true
  }

  override var mouseDownCanMoveWindow: Bool {
    false
  }

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
    true
  }

  private func localPoint(_ event: NSEvent) -> CGPoint {
    let point = convert(event.locationInWindow, from: nil)
    return CGPoint(x: point.x + coordinateOffset.x, y: point.y + coordinateOffset.y)
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard isEnabled, let hit = super.hitTest(point) else { return nil }
    let local = convert(point, from: superview)
    let adapted = CGPoint(x: local.x + coordinateOffset.x, y: local.y + coordinateOffset.y)
    return acceptsInputAt?(adapted) == false ? nil : hit
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let pointerArea {
      removeTrackingArea(pointerArea)
    }
    let area = NSTrackingArea(
      rect: .zero,
      options: [
        .inVisibleRect,
        .mouseEnteredAndExited,
        .mouseMoved,
        .cursorUpdate,
        .activeInActiveApp,
        .enabledDuringMouseDrag,
      ],
      owner: self,
      userInfo: nil,
    )
    addTrackingArea(area)
    pointerArea = area
    scheduleHoverRefresh()
  }

  override func mouseEntered(with event: NSEvent) {
    preservesReleaseFeedback = false
    updateHover(at: localPoint(event))
  }

  override func mouseMoved(with event: NSEvent) {
    preservesReleaseFeedback = false
    updateHover(at: localPoint(event))
  }

  override func cursorUpdate(with event: NSEvent) {
    if !preservesReleaseFeedback {
      updateHover(at: localPoint(event))
    }
  }

  override func mouseExited(with _: NSEvent) {
    preservesReleaseFeedback = false
    updateHover(at: nil)
  }

  override func mouseDown(with event: NSEvent) {
    let point = localPoint(event)
    guard isEnabled, acceptsInputAt?(point) != false else { return }
    finishTracking()
    pointerDownLocation = point
    previousResponder = window?.firstResponder
    window?.makeFirstResponder(self)
    if minimumDragDistance <= 0 {
      beginDrag(at: point)
      onChange(point)
    }
    updateHover(at: point)
  }

  override func mouseDragged(with event: NSEvent) {
    guard let origin = pointerDownLocation else { return }
    guard isEnabled else { finishTracking(); return }
    let point = localPoint(event)
    if !isTracking {
      guard hypot(point.x - origin.x, point.y - origin.y) > minimumDragDistance else {
        updateHover(at: point)
        return
      }
      beginDrag(at: origin)
    }
    onChange(point)
    updateHover(at: point)
  }

  override func mouseUp(with event: NSEvent) {
    guard pointerDownLocation != nil else { return }
    let point = localPoint(event)
    let completedDrag = isTracking
    if isEnabled {
      if completedDrag, updatesOnMouseUp {
        onChange(point)
      } else if !completedDrag, acceptsInputAt?(point) != false {
        onTap?(point)
      }
    }
    finishTracking()
    updateHover(at: point)
    if isEnabled, completedDrag {
      onEndAt?(point)
      if let cursor = cursorAfterEnd?(point) {
        currentCursor = cursor
        cursor.native.set()
        preservesReleaseFeedback = true
      }
    }
  }

  private func beginDrag(at origin: CGPoint) {
    isTracking = true
    onBeginAt?(origin)
    onBegin()
  }

  override func cancelOperation(_: Any?) {
    finishTracking()
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      cancelOperation(nil)
    } else {
      super.keyDown(with: event)
    }
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil || newWindow !== window {
      stopTracking()
    }
    super.viewWillMove(toWindow: newWindow)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard let window else { return }
    for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
      windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
        [weak self] _ in MainActor.assumeIsolated { self?.finishTracking() }
      })
    }
    scheduleHoverRefresh()
  }

  func updateHover(at point: CGPoint?) {
    let localBounds = bounds.offsetBy(dx: coordinateOffset.x, dy: coordinateOffset.y)
    let next = isEnabled ? point.flatMap { localBounds.contains($0) ? $0 : nil } : nil
    hoveredPoint = next
    onHover?(next)
    let nextCursor = SeedThemePointerFeedback.cursor(
      isEnabled: isEnabled,
      isTracking: isTracking,
      hovered: next.flatMap { hoverCursor?($0) },
    )
    currentCursor = nextCursor
    if next != nil || isTracking {
      nextCursor.native.set()
    }
  }

  func scheduleHoverRefresh() {
    guard !refreshPending else { return }
    refreshPending = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      refreshPending = false
      guard isEnabled else { finishTracking(); return }
      if preservesReleaseFeedback {
        preservesReleaseFeedback = false
        return
      }
      guard let window, window.isVisible, !self.isHiddenOrHasHiddenAncestor else { return }
      let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
      let local = CGPoint(x: point.x + coordinateOffset.x, y: point.y + coordinateOffset.y)
      let localBounds = bounds.offsetBy(dx: coordinateOffset.x, dy: coordinateOffset.y)
      if localBounds.contains(local) || hoveredPoint != nil || isTracking {
        updateHover(at: local)
      }
    }
  }

  func finishTracking() {
    let wasTracking = isTracking
    let wasPressed = pointerDownLocation != nil
    let hadHover = hoveredPoint != nil
    let hadCursor = currentCursor != .arrow
    isTracking = false
    pointerDownLocation = nil
    preservesReleaseFeedback = false
    hoveredPoint = nil
    currentCursor = .arrow
    if hadHover {
      onHover?(nil)
    }
    if wasTracking {
      onEnd()
    }
    if wasPressed || wasTracking {
      if let window, window.firstResponder === self {
        window.makeFirstResponder(previousResponder)
      }
    }
    previousResponder = nil
    if wasTracking || hadHover || hadCursor {
      NSCursor.arrow.set()
    }
  }

  func stopTracking() {
    finishTracking()
    if let pointerArea {
      removeTrackingArea(pointerArea); self.pointerArea = nil
    }
    for observer in windowObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    windowObservers.removeAll()
  }
}
