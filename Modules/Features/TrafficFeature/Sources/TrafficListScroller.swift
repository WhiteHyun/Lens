import AppKit
import SwiftUI

struct TrafficListMotion {
  private(set) var remaining: CGFloat
  private let spring: Spring
  private var velocity: CGFloat = 0
  private var owed: CGFloat = 0

  init(distance: CGFloat, spring: Spring) {
    remaining = distance
    self.spring = spring
  }

  var isOver: Bool {
    remaining == 0
  }

  mutating func extend(by distance: CGFloat) {
    remaining += distance
  }

  mutating func correct(to distance: CGFloat) {
    remaining = distance - owed
  }

  mutating func advance(by time: TimeInterval) -> CGFloat {
    let before = remaining
    spring.update(value: &remaining, velocity: &velocity, target: 0, deltaTime: time)
    if abs(remaining) < 0.5 || (remaining < 0) != (before < 0) {
      remaining = 0
    }
    let distance = owed + before - remaining
    let step = distance.rounded()
    owed = distance - step
    return step
  }
}

struct TrafficReadersHand {
  private static let slip: CGFloat = 3

  private var way: CGFloat = 0

  mutating func turnsWheel(by delta: CGFloat, isPrecise: Bool) -> Bool {
    way += abs(delta)
    return way > (isPrecise ? Self.slip : 0)
  }
}

@MainActor
final class TrafficListScroller: NSObject {
  enum Goal {
    case distance(CGFloat)
    // SwiftUI: guesses the height of rows out of sight, so the way is measured again in every frame.
    case top
    case last
    case end
  }

  private struct Hold {
    var offset: CGFloat
    var frames = 0
  }

  weak var scrollView: NSScrollView?

  private(set) var isMovingByItself = false
  var isPaused = false

  private var goal: Goal = .distance(0)
  private var motion: TrafficListMotion?
  private var held: Hold?
  private var displayLink: CADisplayLink?
  private var lastFrame: TimeInterval = 0
  private var wheelMonitor: Any?
  private var hand: TrafficReadersHand = .init()

  var isGliding: Bool {
    motion != nil
  }

  var isUnderWay: Bool {
    isGliding || held != nil
  }

  var remaining: CGFloat {
    motion?.remaining ?? 0
  }

  var offset: CGFloat {
    guard let scrollView else { return 0 }
    return scrollView.contentView.bounds.minY + scrollView.contentInsets.top
  }

  private var end: CGFloat {
    guard let scrollView, let rows = scrollView.documentView else { return 0 }
    return max(0, rows.frame.height - scrollView.contentView.bounds.height)
  }

  private var farthest: CGFloat {
    guard let scrollView, let rows = scrollView.documentView else { return 0 }
    let insets = scrollView.contentInsets
    return max(0, rows.frame.height + insets.top + insets.bottom - scrollView.contentView.bounds.height)
  }

  func go(to goal: Goal, along spring: Spring?) {
    let distance = Self.wholePoints(distance(to: goal))
    guard distance != 0, let scrollView else { return }
    guard let spring, scrollView.window?.isVisible == true else {
      step(by: distance)
      return
    }
    startMove()
    held = nil
    self.goal = goal
    motion = TrafficListMotion(distance: distance, spring: spring)
    startFrames(of: scrollView)
  }

  func extendGlide(by distance: CGFloat) {
    motion?.extend(by: Self.wholePoints(distance))
  }

  @discardableResult
  func step(by distance: CGFloat) -> CGFloat {
    let distance = Self.wholePoints(distance)
    let offset = offset
    let way = min(max(offset + distance, 0), farthest) - offset
    guard way != 0 else { return 0 }
    startMove()
    turnWheel(by: distance)
    held?.offset += way
    return way
  }

  func turnPage(by distance: CGFloat, along spring: Spring?) -> Bool {
    guard let scrollView else { return false }
    let isTurning = isGliding && !isMovingByItself
    let start = offset + (isTurning ? remaining : 0)
    let way = Self.wholePoints(min(max(start + distance, 0), farthest) - start)
    guard way != 0 else { return false }
    if isTurning {
      extendGlide(by: way)
      return true
    }
    stop()
    startMove(byReader: true)
    guard let spring, scrollView.window?.isVisible == true else {
      turnWheel(by: way)
      return true
    }
    goal = .distance(way)
    motion = TrafficListMotion(distance: way, spring: spring)
    startFrames(of: scrollView)
    return true
  }

  func indexAtTop(ofRows count: Int, named: Int? = nil) -> Int? {
    guard count > 0, let rows = scrollView?.documentView, rows.frame.height > 0 else { return named }
    let height = TrafficListPlacement.plainRowHeight
    let surplus = rows.frame.height - CGFloat(count) * height
    let highest = offset - 1
    if let named {
      let top = CGFloat(named) * height
      if top >= highest - max(0, surplus), top < highest + height - min(0, surplus) {
        return named
      }
    }
    let index = (highest / (rows.frame.height / CGFloat(count))).rounded(.up)
    return min(max(0, Int(index)), count - 1)
  }

  func rowsWillChange(from old: Int, to new: Int) {
    guard new < old, let scrollView, let rows = scrollView.documentView else { return }
    let rowHeight = (rows.frame.height / CGFloat(old)).rounded(.down)
    let end = max(0, farthest - CGFloat(old - new) * rowHeight)
    guard offset > end else { return }
    let clip = scrollView.contentView
    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: end - scrollView.contentInsets.top))
    scrollView.reflectScrolledClipView(clip)
  }

  func hold() {
    stop()
    let offset = offset
    guard let scrollView, step(by: offset >= 1 ? -1 : 1) != 0 else { return }
    held = Hold(offset: offset)
    startFrames(of: scrollView)
  }

  func layOut() {
    scrollView?.window?.contentView?.layoutSubtreeIfNeeded()
  }

  func stop() {
    motion = nil
    held = nil
    displayLink?.invalidate()
    displayLink = nil
  }

  @discardableResult
  func rest() -> Bool {
    stop()
    if let wheelMonitor {
      NSEvent.removeMonitor(wheelMonitor)
      self.wheelMonitor = nil
    }
    defer { isMovingByItself = false }
    return isMovingByItself
  }

  func distance(to goal: Goal) -> CGFloat {
    switch goal {
    case let .distance(distance): distance
    case .top: -offset
    case .last: farthest - offset
    case .end: min(0, end - offset)
    }
  }

  private static let framesToComeBack = 6

  private static func wholePoints(_ distance: CGFloat) -> CGFloat {
    distance.rounded(.awayFromZero)
  }

  private func startMove(byReader: Bool = false) {
    isMovingByItself = !byReader
    guard wheelMonitor == nil else { return }
    hand = TrafficReadersHand()
    wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
      self?.readerTurnedWheel(event)
      return event
    }
  }

  private func readerTurnedWheel(_ event: NSEvent) {
    guard
      event.window != nil, event.window === scrollView?.window, isUnder(event.locationInWindow),
      hand.turnsWheel(by: event.scrollingDeltaY, isPrecise: event.hasPreciseScrollingDeltas)
    else { return }
    stop()
    isMovingByItself = false
  }

  func isUnder(_ place: NSPoint) -> Bool {
    guard let scrollView, let hit = scrollView.window?.contentView?.hitTest(place) else { return false }
    return hit.isDescendant(of: scrollView)
  }

  private func startFrames(of scrollView: NSScrollView) {
    guard displayLink == nil else { return }
    let link = scrollView.displayLink(target: self, selector: #selector(frameDrawn))
    link.add(to: .main, forMode: .common)
    displayLink = link
    lastFrame = CACurrentMediaTime()
  }

  @objc
  private func frameDrawn(_ link: CADisplayLink) {
    guard scrollView?.window?.isVisible == true else {
      stop()
      return
    }
    let time = min(max(link.targetTimestamp - lastFrame, 0), 1 / 30)
    lastFrame = link.targetTimestamp
    if let motion {
      if !isPaused {
        glide(motion, on: time)
      }
    } else if let held {
      comeBack(from: held)
    }
  }

  private func comeBack(from hold: Hold) {
    let frames = hold.frames + 1
    held?.frames = frames
    if frames > 1 {
      turnWheel(by: (hold.offset - offset).rounded(.toNearestOrEven))
    }
    if frames == Self.framesToComeBack {
      stop()
    }
  }

  private func glide(_ motion: TrafficListMotion, on time: TimeInterval) {
    var motion = motion
    switch goal {
    case .distance: break
    case .top, .last, .end: motion.correct(to: distance(to: goal))
    }
    let step = motion.advance(by: time)
    self.motion = motion
    turnWheel(by: step)
    if motion.isOver {
      stop()
    }
  }

  private func turnWheel(by points: CGFloat) {
    guard
      points != 0, let scrollView, let wheel = CGEvent(
        scrollWheelEvent2Source: nil,
        units: .pixel,
        wheelCount: 1,
        wheel1: Int32(clamping: Int(-points)),
        wheel2: 0,
        wheel3: 0,
      )
    else { return }
    wheel.flags = []
    if let step = NSEvent(cgEvent: wheel) {
      scrollView.scrollWheel(with: step)
    }
  }
}

extension NSScrollView {
  fileprivate func keepsScrollBarRoom() {
    autohidesScrollers = false
  }
}

public struct ScrollBarRoom: NSViewRepresentable {
  public init() {
  }

  public func makeNSView(context _: Context) -> NSView {
    RowView()
  }

  public func updateNSView(_: NSView, context _: Context) {
  }

  private final class RowView: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil {
        enclosingScrollView?.keepsScrollBarRoom()
      }
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }
  }
}

struct TrafficListScrollerAnchor: NSViewRepresentable {
  let scroller: TrafficListScroller

  func makeNSView(context _: Context) -> AnchorView {
    AnchorView(scroller: scroller)
  }

  func updateNSView(_ view: AnchorView, context _: Context) {
    view.scroller = scroller
  }

  final class AnchorView: NSView {
    var scroller: TrafficListScroller {
      didSet { findScrollView() }
    }

    init(scroller: TrafficListScroller) {
      self.scroller = scroller
      super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      findScrollView()
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    private func findScrollView() {
      if window != nil, scroller.scrollView !== enclosingScrollView {
        scroller.scrollView = enclosingScrollView
        enclosingScrollView?.keepsScrollBarRoom()
      }
    }
  }
}
