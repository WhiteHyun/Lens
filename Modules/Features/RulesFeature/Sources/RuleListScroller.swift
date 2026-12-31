import AppKit
import DesignTokens
import SwiftUI

// SwiftUI: animated scrolling keeps the target it started with.
@MainActor
final class RuleListScroller: NSObject {
  nonisolated static let space = "RuleList"
  nonisolated static let settlingTime: Duration = .milliseconds(500)
  private static let motion: Spring = .init(duration: 0.28, bounce: 0)

  private(set) var offset: CGFloat
  private(set) var tallest: CGFloat = 0
  private var rowsHeight: CGFloat = 0

  private var arrangement: RuleListArrangement?
  private var isFollowing = true
  private var isAppearing = true
  private var isAnimated = true
  private var start: CGFloat
  private var isRevealing = false
  private var row: CGRect?
  private var part: CGRect?

  private weak var scrollView: NSScrollView?
  private var observers: [any NSObjectProtocol] = []
  private var animation: Run?

  private struct Run {
    let link: CADisplayLink
    var from: CGFloat
    var velocity: CGFloat = 0
    var began: CFTimeInterval
  }

  init(offset: CGFloat) {
    self.offset = offset
    start = offset
  }

  static func offset(
    showing row: CGRect?,
    from offset: CGFloat,
    viewHeight: CGFloat,
    rowsHeight: CGFloat,
  ) -> CGFloat {
    let end = max(rowsHeight - viewHeight, 0)
    guard let row, row.minY < offset || row.maxY > offset + viewHeight else { return min(max(offset, 0), end) }
    let margin = AppLayout.Padding.sm
    let isTooTall = row.height + 2 * margin > viewHeight
    let goal = isTooTall || row.minY < offset ? row.minY - margin : row.maxY + margin - viewHeight
    return min(max(goal, 0), end)
  }

  static func region(of row: CGRect, part: CGRect?, viewHeight: CGFloat) -> CGRect {
    guard let part else { return row }
    let untilPart = CGRect(x: row.minX, y: row.minY, width: row.width, height: part.maxY - row.minY)
    return untilPart.height + 2 * AppLayout.Padding.sm <= viewHeight ? untilPart : part
  }

  func attach(to scrollView: NSScrollView) {
    guard scrollView !== self.scrollView else { return }
    detach()
    self.scrollView = scrollView
    let clip = scrollView.contentView
    clip.postsBoundsChangedNotifications = true
    clip.postsFrameChangedNotifications = true
    observers = [
      observe(NSView.boundsDidChangeNotification, of: clip) { $0.listMoved() },
      observe(NSView.frameDidChangeNotification, of: clip) { $0.update() },
      observe(NSScrollView.willStartLiveScrollNotification, of: scrollView) { $0.personScrolled() },
      observe(NSScrollView.didLiveScrollNotification, of: scrollView) { $0.personScrolled() },
    ]
    if let list = scrollView.documentView {
      list.postsFrameChangedNotifications = true
      observers.append(observe(NSView.frameDidChangeNotification, of: list) { $0.listResized() })
    }
    update()
  }

  func detach() {
    stop()
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    scrollView = nil
  }

  func rowsWillMove(to arrangement: RuleListArrangement, isAnimated: Bool) {
    guard arrangement != self.arrangement else { return }
    if arrangement.reveal != self.arrangement?.reveal {
      isRevealing = arrangement.reveal != nil
      isAppearing = self.arrangement == nil
      row = nil
      part = nil
      start = offset
    }
    self.arrangement = arrangement
    self.isAnimated = isAnimated
    isFollowing = true
  }

  func rowPlaced(at frame: CGRect, part: CGRect?) {
    guard isRevealing else { return }
    row = frame
    self.part = part
    update()
  }

  func rowsResized(to height: CGFloat, isSettling: Bool) {
    tallest = isSettling ? max(tallest, height) : height
    rowsHeight = height
    update()
  }

  func rowsSettled() {
    tallest = rowsHeight
    let isWaiting = isRevealing && row == nil && arrangement?.awaitsFolder == true
    stopFollowing()
    isRevealing = isWaiting
  }

  private func update() {
    guard isFollowing, let scrollView, rowsHeight > 0, scrollView.contentView.bounds.height > 0 else { return }
    let viewHeight = scrollView.contentView.bounds.height
    let goal = Self.offset(
      showing: row.map { Self.region(of: $0, part: part, viewHeight: viewHeight) },
      from: start,
      viewHeight: viewHeight,
      rowsHeight: rowsHeight,
    )
    if isAppearing || !isAnimated || scrollView.window?.isVisible != true {
      move(to: goal)
    } else if goal != offset {
      animate(to: goal)
    }
  }

  private func stopFollowing() {
    isFollowing = false
    isAppearing = false
    isRevealing = false
    row = nil
    part = nil
    start = offset
  }

  private func move(to goal: CGFloat) {
    stop()
    offset = goal
    place(at: goal)
  }

  private func animate(to goal: CGFloat) {
    guard let scrollView else { return }
    let now = CACurrentMediaTime()
    let current = scrollView.contentView.bounds.minY
    if var animation {
      animation.velocity = Self.motion.velocity(
        target: offset - animation.from,
        initialVelocity: animation.velocity,
        time: now - animation.began,
      )
      animation.from = current
      animation.began = now
      self.animation = animation
    } else {
      let link = scrollView.displayLink(target: self, selector: #selector(frameDue))
      link.add(to: .main, forMode: .common)
      animation = Run(link: link, from: current, began: now)
    }
    offset = goal
  }

  @objc
  private func frameDue(_ link: CADisplayLink) {
    guard let animation else { return link.invalidate() }
    let time = link.targetTimestamp - animation.began
    let travel = Self.motion.value(
      target: offset - animation.from,
      initialVelocity: animation.velocity,
      time: time,
    )
    let next = animation.from + travel
    if time > Self.motion.duration, abs(offset - next) < 0.5 {
      move(to: offset)
    } else {
      place(at: next)
    }
  }

  private func place(at offset: CGFloat) {
    guard let scrollView else { return }
    let clip = scrollView.contentView
    let scale = scrollView.window?.backingScaleFactor ?? 2
    clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: (offset * scale).rounded() / scale))
    scrollView.reflectScrolledClipView(clip)
  }

  private func stop() {
    animation?.link.invalidate()
    animation = nil
  }

  private func listResized() {
    if isFollowing, animation == nil {
      place(at: offset)
    }
  }

  private func listMoved() {
    if !isFollowing, animation == nil {
      personScrolled()
    }
  }

  private func personScrolled() {
    guard let scrollView else { return }
    stop()
    offset = scrollView.contentView.bounds.minY
    stopFollowing()
  }

  private func observe(
    _ name: Notification.Name,
    of object: NSView,
    _ handler: @escaping @MainActor (RuleListScroller) -> Void,
  ) -> any NSObjectProtocol {
    NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
      MainActor.assumeIsolated {
        if let self {
          handler(self)
        }
      }
    }
  }
}
