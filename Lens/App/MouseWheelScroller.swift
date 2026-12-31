import AppKit
import ThemeUI

@MainActor
final class MouseWheelScroller {
  private var monitor: Any?
  private var displayLink: CADisplayLink?
  private weak var target: NSScrollView?
  private var motion: WheelMotion = .init()

  func install() {
    guard monitor == nil else { return }
    UserDefaults.standard.register(defaults: [MouseWheelSettings.smoothScrollingKey: MouseWheelSettings.defaultEnabled])
    monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.scrollWheel, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] event in
      guard let self else { return event }
      guard event.type == .scrollWheel, let root = event.window?.contentView, handle(event, in: root) else {
        cancel()
        return event
      }
      return nil
    }
  }

  func remove() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
    cancel()
  }

  func cancel() {
    displayLink?.invalidate()
    displayLink = nil
    target = nil
    motion = WheelMotion()
  }

  private func handle(_ event: NSEvent, in root: NSView) -> Bool {
    guard
      Self.isDiscreteVerticalWheel(event),
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
      UserDefaults.standard.bool(forKey: MouseWheelSettings.smoothScrollingKey),
      let hit = root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
      let scroll = hit.enclosingScrollView
    else { return false }

    let clip = scroll.contentView
    let delta = (event.scrollingDeltaY * scroll.verticalLineScroll).rounded()
    guard delta != 0 else { return false }
    let bounds = clip.bounds
    let proposed = clip.constrainBoundsRect(bounds.offsetBy(dx: 0, dy: clip.isFlipped ? -delta : delta))
    guard proposed.minY != bounds.minY else { return false }

    if target !== scroll {
      cancel()
      target = scroll
    }
    motion.add(delta, at: CACurrentMediaTime())
    if displayLink == nil {
      let link = scroll.displayLink(target: self, selector: #selector(tick))
      link.add(to: .main, forMode: .common)
      displayLink = link
    }
    return true
  }

  static func isDiscreteVerticalWheel(_ event: NSEvent) -> Bool {
    !event.hasPreciseScrollingDeltas && event.phase.isEmpty && event.momentumPhase.isEmpty
      && event.scrollingDeltaX == 0 && event.scrollingDeltaY != 0
      && event.modifierFlags.isDisjoint(with: [.shift, .command, .option, .control])
  }

  @objc
  private func tick(_ link: CADisplayLink) {
    guard let target, target.window?.isVisible == true else {
      cancel()
      return
    }
    let delta = Int32(clamping: Int(motion.advance(at: link.targetTimestamp)))
    defer {
      if motion.isFinished {
        cancel()
      }
    }
    guard
      delta != 0, let wheel = CGEvent(
        scrollWheelEvent2Source: nil,
        units: .pixel,
        wheelCount: 1,
        wheel1: delta,
        wheel2: 0,
        wheel3: 0,
      )
    else { return }
    wheel.flags = []
    if let step = NSEvent(cgEvent: wheel) {
      target.scrollWheel(with: step)
    }
  }
}

struct WheelMotion {
  private struct Notch {
    let distance: CGFloat
    let start: TimeInterval

    func isOver(at time: TimeInterval) -> Bool {
      time - start >= WheelMotion.duration
    }

    func travel(at time: TimeInterval) -> CGFloat {
      let t = min(1, max(0, (time - start) / WheelMotion.duration))
      return distance * (t + t * t * (1 - t))
    }
  }

  private static let duration: TimeInterval = 0.24

  private var pending: [Notch] = []
  private var delivered: CGFloat = 0

  var isFinished: Bool {
    pending.isEmpty
  }

  mutating func add(_ delta: CGFloat, at time: TimeInterval) {
    guard delta != 0 else { return }
    if let last = pending.last, last.distance.sign != delta.sign {
      self = WheelMotion()
    }
    pending.append(Notch(distance: delta, start: time))
  }

  mutating func advance(at time: TimeInterval) -> CGFloat {
    let travel = pending.reduce(0) { $0 + $1.travel(at: time) }.rounded()
    let step = travel - delivered
    delivered = travel
    delivered -= pending.filter { $0.isOver(at: time) }.reduce(0) { $0 + $1.distance }
    pending.removeAll { $0.isOver(at: time) }
    return step
  }
}
