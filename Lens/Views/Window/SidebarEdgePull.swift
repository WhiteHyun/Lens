import AppKit

@MainActor
final class SidebarEdgePull {
  private nonisolated static let reach: CGFloat = 95
  private nonisolated static let stiffness: CGFloat = 0.55
  private static let returnDuration: TimeInterval = 0.3

  private weak var window: NSWindow?
  private var origin: CGPoint?
  private var returning: Task<Void, Never>?

  nonisolated static func offset(past distance: CGFloat) -> CGFloat {
    guard distance > 0 else { return 0 }
    return (reach * (1 - 1 / (distance * stiffness / reach + 1))).rounded()
  }

  func dragBegan(in window: NSWindow?) {
    if returning != nil {
      goBack(within: 0)
      returning?.cancel()
      returning = nil
    } else {
      origin = window?.frame.origin
    }
    self.window = window
  }

  func dragged(past distance: CGFloat) {
    guard let window, let origin, let screen = window.screen, origin.x + window.frame.width < screen.visibleFrame.maxX else {
      return
    }
    let point = CGPoint(x: origin.x + Self.offset(past: distance), y: origin.y)
    if window.frame.origin != point {
      window.setFrameOrigin(point)
    }
  }

  func dragEnded(reduceMotion: Bool) {
    guard let window, let origin, window.frame.origin != origin else { return }
    guard !reduceMotion else { return goBack(within: 0) }
    goBack(within: Self.returnDuration)
    returning = Task { [weak self] in
      try? await Task.sleep(for: .seconds(Self.returnDuration))
      if !Task.isCancelled {
        self?.returning = nil
      }
    }
  }

  private func goBack(within duration: TimeInterval) {
    guard let window, let origin else { return }
    let frame = CGRect(origin: origin, size: window.frame.size)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
      window.animator().setFrame(frame, display: true)
    }
  }
}
