import AppKit
import SwiftUI

public nonisolated struct AmbientMotion: Equatable, Sendable {
  private var stoppedAt: Date?
  private var timeStopped: TimeInterval = 0

  public init() {
  }

  public var isRunning: Bool {
    stoppedAt == nil
  }

  public func time(at date: Date) -> TimeInterval {
    (stoppedAt ?? date).timeIntervalSinceReferenceDate - timeStopped
  }

  public mutating func setRunning(_ runs: Bool, at date: Date) {
    if let stoppedAt, runs {
      timeStopped += date.timeIntervalSince(stoppedAt)
      self.stoppedAt = nil
    } else if stoppedAt == nil, !runs {
      stoppedAt = date
    }
  }
}

extension EnvironmentValues {
  @Entry public var ambientMotion: AmbientMotion = .init()
}

extension View {
  public func ambientMotionFollowsWindow() -> some View {
    modifier(AmbientMotionWindow())
  }
}

private struct AmbientMotionWindow: ViewModifier {
  @State private var motion: AmbientMotion = .init()

  func body(content: Content) -> some View {
    content
      .environment(\.ambientMotion, motion)
      .background {
        WindowWatch { isWatched in motion.setRunning(isWatched, at: .now) }
          .accessibilityHidden(true)
      }
  }
}

private struct WindowWatch: NSViewRepresentable {
  let onChange: @MainActor (Bool) -> Void

  func makeNSView(context _: Context) -> WatchView {
    WatchView(onChange: onChange)
  }

  func updateNSView(_: WatchView, context _: Context) {
  }

  final class WatchView: NSView {
    private let onChange: @MainActor (Bool) -> Void

    init(onChange: @escaping @MainActor (Bool) -> Void) {
      self.onChange = onChange
      super.init(frame: .zero)
      for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: name, object: nil)
      }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      super.viewWillMove(toWindow: newWindow)
      let name = NSWindow.didChangeOcclusionStateNotification
      if let window {
        NotificationCenter.default.removeObserver(self, name: name, object: window)
      }
      if let newWindow {
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: name, object: newWindow)
      }
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      // SwiftUI: may still be putting the view in place.
      Task { [weak self] in self?.changed() }
    }

    @objc
    private func changed() {
      guard let window else { return }
      onChange(NSApp.isActive && window.occlusionState.contains(.visible))
    }
  }
}
