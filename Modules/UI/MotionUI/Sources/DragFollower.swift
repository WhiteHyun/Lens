import AppKit
import SwiftUI

public final class DragFollower: NSObject {
  private static let escapeKeyCode: UInt16 = 53

  private let axis: Axis
  private let zone: CGFloat
  private let pointer: () -> CGFloat?
  private let scrolled: () -> Void
  private let cancelled: () -> Void
  private let ended: () -> Void

  private weak var view: NSView?
  private weak var scrollView: NSScrollView?
  private var edgeScroll: EdgeScroll
  private var link: CADisplayLink?
  private var monitor: Any?

  public init(
    axis: Axis,
    zone: CGFloat = 60,
    pointer: @escaping () -> CGFloat?,
    scrolled: @escaping () -> Void = {
    },
    cancelled: @escaping () -> Void,
    ended: @escaping () -> Void,
  ) {
    self.axis = axis
    self.zone = zone
    self.pointer = pointer
    self.scrolled = scrolled
    self.cancelled = cancelled
    self.ended = ended
    edgeScroll = EdgeScroll(zone: zone)
  }

  isolated deinit {
    stop()
  }

  public var isRunning: Bool {
    link != nil
  }

  public func start(in view: NSView, scrolling scrollView: NSScrollView?) {
    guard link == nil else { return }
    self.view = view
    self.scrollView = scrollView
    edgeScroll = EdgeScroll(zone: zone)
    let link = view.displayLink(target: FrameTarget(self), selector: #selector(FrameTarget.frameWillShow))
    link.add(to: .main, forMode: .common)
    self.link = link
    if let clip = scrollView?.contentView {
      clip.postsBoundsChangedNotifications = true
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(boundsChanged),
        name: NSView.boundsDidChangeNotification,
        object: clip,
      )
    }
    monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] event in
      guard let self, pointer() != nil else { return event }
      if event.type == .keyDown, event.keyCode == Self.escapeKeyCode {
        cancelled()
      }
      return nil
    }
  }

  public func stop() {
    link?.invalidate()
    link = nil
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
  }

  public func scroll(at time: TimeInterval, frames: Double) {
    guard let pointer = pointer(), let view, let scrollView else { return }
    let length = axis == .vertical ? view.bounds.height : view.bounds.width
    let step = edgeScroll.step(pointer: pointer, length: length, at: time) * frames
    guard step != 0 else { return }
    let clip = scrollView.contentView
    let bounds = clip.constrainBoundsRect(
      clip.bounds.offsetBy(dx: axis == .horizontal ? step : 0, dy: axis == .vertical ? step : 0)
    )
    clip.scroll(to: bounds.origin)
    scrollView.reflectScrolledClipView(clip)
  }

  fileprivate func frameWillShow(_ link: CADisplayLink) {
    guard pointer() != nil else { return ended() }
    scroll(at: link.timestamp, frames: (link.targetTimestamp - link.timestamp) * 60)
  }

  @objc
  private func boundsChanged() {
    scrolled()
  }
}

// AppKit: a display link keeps its target, which would keep a view that is gone.
private final class FrameTarget: NSObject {
  private weak var follower: DragFollower?

  init(_ follower: DragFollower) {
    self.follower = follower
  }

  @objc
  func frameWillShow(_ link: CADisplayLink) {
    follower?.frameWillShow(link)
  }
}
