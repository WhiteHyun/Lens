import AppKit
import OnboardingFeature
import SwiftUI
import ThemeUI

@MainActor
final class OnboardingWindowPresenter {
  static let contentSize: NSSize = .init(width: 1280, height: 800)
  static let maximumIntroContentSize: NSSize = .init(width: 1280, height: 800)

  static func introContentSize(availableSize: NSSize) -> NSSize {
    NSSize(
      width: max(1, min(maximumIntroContentSize.width, availableSize.width - 72)),
      height: max(1, min(maximumIntroContentSize.height, availableSize.height - 72)),
    )
  }

  private(set) var window: NSWindow?
  private var dimWindows: [NSWindow] = []
  private var retiringDimWindows: [NSWindow] = []
  private var isUndimmingDesktop = false
  private var shouldUnpinAfterUndimming = false
  private var presentationID: UUID = .init()
  private var replayCompletion: (() -> Void)?
  private var route: OnboardingRoute = .init()

  var isPresented: Bool {
    window != nil
  }

  var isIntroPresented: Bool {
    window != nil && route.isIntroActive
  }

  func present(
    appState: AppState,
    themeManager: ThemeManager,
    initialStep: OnboardingStep,
    onIntroCompleted: @escaping () -> Void = {
    },
    onComplete: @escaping () -> Void,
  ) {
    guard window == nil else {
      window?.makeKeyAndOrderFront(nil)
      return
    }
    #if DEBUG
    let startingStep = OnboardingFlow.debugInitialStep ?? initialStep
    #else
    let startingStep = initialStep
    #endif
    route = OnboardingRoute(requiredStep: startingStep)
    let window = makeWindow()
    self.window = window

    let root = OnboardingRootView(
      appState: appState,
      themeManager: themeManager,
      route: route,
      introContentSize: window.presentationContentSize,
      chrome: { [weak self, weak window] revealed in
        guard self?.window === window else { return }
        self?.setSurfaceRevealed(revealed)
      },
      dim: { [weak self, weak window] dimmed in
        guard self?.window === window else { return }
        self?.setDesktopDimmed(dimmed)
      },
      unpin: { [weak self, weak window] in
        guard self?.window === window else { return }
        self?.unpinFromTop()
      },
      onIntroCompleted: { [weak self, weak window] in
        guard self?.window === window else { return }
        onIntroCompleted()
      },
      onComplete: { [weak self, weak window] in
        guard self?.window === window else { return }
        onComplete()
      },
    )
    installContent(root, in: window)
    show(window)
  }

  func presentIntroReplay(themeManager: ThemeManager, onComplete: @escaping () -> Void) {
    guard window == nil else {
      window?.makeKeyAndOrderFront(nil)
      return
    }
    route = OnboardingRoute(requiredStep: .intro)
    replayCompletion = onComplete
    let window = makeWindow(allowsClosing: true)
    self.window = window
    window.title = String(localized: "Lens Welcome Intro — Replay")
    window.identifier = NSUserInterfaceItemIdentifier("lens-welcome-intro-replay")
    let finish: () -> Void = { [weak self, weak window] in
      guard self?.window === window else { return }
      self?.finishReplay()
    }
    window.onRequestClose = finish
    installContent(
      OnboardingFlow(
        appState: nil,
        route: route,
        introContentSize: window.presentationContentSize,
        chrome: { [weak self, weak window] revealed in
          guard self?.window === window else { return }
          self?.setSurfaceRevealed(revealed)
        },
        dim: { [weak self, weak window] dimmed in
          guard self?.window === window else { return }
          self?.setDesktopDimmed(dimmed)
        },
        onIntroCompleted: finish,
        isIntroReplay: true,
        onComplete: finish,
      )
      .environment(themeManager)
      .environment(\.lensThemePalette, themeManager.palette),
      in: window,
    )
    show(window)
  }

  private func finishReplay() {
    guard let completion = replayCompletion else { return }
    replayCompletion = nil
    dismiss()
    completion()
  }

  private func installContent(_ root: some View, in window: OnboardingWindow) {
    let container = NSView(frame: window.contentView?.bounds ?? .zero)
    let hostingView = NSHostingView(rootView: root)
    hostingView.frame = container.bounds
    hostingView.autoresizingMask = [.width, .height]
    container.addSubview(hostingView)

    let handle = window.dragHandle
    handle.allowsZoom = false
    handle.isHidden = true
    handle.setAccessibilityElement(false)
    handle.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(handle, positioned: .above, relativeTo: hostingView)
    NSLayoutConstraint.activate([
      handle.topAnchor.constraint(equalTo: container.topAnchor),
      handle.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      handle.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      handle.heightAnchor.constraint(equalToConstant: 56),
    ])
    window.contentView = container
  }

  private func makeWindow(allowsClosing: Bool = false) -> OnboardingWindow {
    for dim in retiringDimWindows {
      dim.orderOut(nil)
    }
    retiringDimWindows = []
    presentationID = UUID()
    isUndimmingDesktop = false
    shouldUnpinAfterUndimming = false

    dimWindows = NSScreen.screens.map(makeDimWindow(for:))
    for dim in dimWindows {
      dim.orderFrontRegardless()
    }

    let screenFrame = Self.targetScreen()?.frame ?? NSRect(origin: .zero, size: Self.maximumIntroContentSize)
    let size = Self.introContentSize(availableSize: screenFrame.size)
    var styleMask: NSWindow.StyleMask = [.titled, .fullSizeContentView]
    if allowsClosing {
      styleMask.insert(.closable)
    }
    let window = OnboardingWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: styleMask,
      backing: .buffered,
      defer: false,
    )
    window.presentationContentSize = size
    window.titleVisibility = .hidden
    window.title = String(localized: "Welcome to Lens")
    window.identifier = NSUserInterfaceItemIdentifier("lens-onboarding")
    window.titlebarAppearsTransparent = true
    window.isMovable = false
    window.isMovableByWindowBackground = false
    window.backgroundColor = .clear
    window.isOpaque = false
    window.ignoresMouseEvents = false
    window.hasShadow = false
    window.isRestorable = false
    window.standardWindowButton(.closeButton)?.isHidden = true
    window.standardWindowButton(.miniaturizeButton)?.isHidden = true
    window.standardWindowButton(.zoomButton)?.isHidden = true
    window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

    let frameSize = window.frame.size
    window.setFrameOrigin(NSPoint(
      x: screenFrame.midX - frameSize.width / 2,
      y: screenFrame.midY - frameSize.height / 2,
    ))

    return window
  }

  private func show(_ window: NSWindow) {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()

    #if DEBUG
    Self.applyDebugAppearanceOverride()
    scheduleVerificationSnapshotIfRequested(of: window)
    #endif
  }

  #if DEBUG
  private static func applyDebugAppearanceOverride() {
    switch ProcessInfo.processInfo.environment["LENS_APPEARANCE"] {
    case "light": NSApp.appearance = NSAppearance(named: .aqua)
    case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
    default: break
    }
  }

  private func scheduleVerificationSnapshotIfRequested(of window: NSWindow) {
    let env = ProcessInfo.processInfo.environment
    guard let path = env["LENS_SNAPSHOT_PATH"] else { return }
    let delay = Double(env["LENS_SNAPSHOT_DELAY"] ?? "") ?? 3

    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak window] in
      guard let self, let window, self.window === window else { return }
      if
        let view = window.contentView,
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?
          .write(to: URL(fileURLWithPath: path))
      }
      NSApp.terminate(nil)
    }
  }
  #endif

  func dismiss() {
    replayCompletion = nil
    setDesktopDimmed(false)
    guard let window else { return }
    self.window = nil
    window.ignoresMouseEvents = true
    window.orderOut(nil)
    window.contentView = nil
    (window as? OnboardingWindow)?.onRequestClose = nil
  }

  func setSurfaceRevealed(_ revealed: Bool) {
    guard let window else { return }
    (window as? OnboardingWindow)?.dragHandle.isHidden = !revealed
    window.isMovable = revealed
    window.hasShadow = revealed
    window.invalidateShadow()
  }

  private func unpinFromTop() {
    guard !isUndimmingDesktop else {
      shouldUnpinAfterUndimming = true
      return
    }
    window?.level = .normal
  }

  private static func targetScreen() -> NSScreen? {
    let mouse = NSEvent.mouseLocation
    return NSScreen.screens.first { $0.frame.contains(mouse) }
      ?? NSScreen.main
      ?? NSScreen.screens.first
  }

  private func makeDimWindow(for screen: NSScreen) -> NSWindow {
    let dim = NSWindow(
      contentRect: screen.frame,
      styleMask: .borderless,
      backing: .buffered,
      defer: false,
    )
    dim.backgroundColor = .black
    dim.alphaValue = 0
    dim.isOpaque = false
    dim.ignoresMouseEvents = true
    dim.hasShadow = false
    dim.isRestorable = false
    dim.level = .floating
    dim.collectionBehavior = [.transient, .ignoresCycle, .fullScreenNone]
    return dim
  }

  private func setDesktopDimmed(_ dimmed: Bool) {
    guard !dimWindows.isEmpty else { return }
    if dimmed {
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 1.5
        for dim in dimWindows {
          dim.ignoresMouseEvents = false
          dim.animator().alphaValue = 0.85
        }
      }
    } else {
      let dims = dimWindows
      let currentPresentationID = presentationID
      dimWindows = []
      guard !dims.isEmpty else { return }
      for dim in dims {
        dim.ignoresMouseEvents = true
      }
      guard dims.contains(where: { $0.alphaValue > 0 }) else {
        for dim in dims {
          dim.orderOut(nil)
        }
        finishDesktopUndimming(for: currentPresentationID)
        return
      }
      isUndimmingDesktop = true
      retiringDimWindows = dims
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 2.5
        for dim in dims {
          dim.animator().alphaValue = 0
        }
      } completionHandler: {
        MainActor.assumeIsolated {
          for dim in dims {
            dim.orderOut(nil)
          }
          self.finishDesktopUndimming(for: currentPresentationID)
        }
      }
    }
  }

  private func finishDesktopUndimming(for completedPresentationID: UUID) {
    guard completedPresentationID == presentationID else { return }
    retiringDimWindows = []
    isUndimmingDesktop = false
    guard shouldUnpinAfterUndimming else { return }
    shouldUnpinAfterUndimming = false
    window?.level = .normal
  }
}

private final class OnboardingWindow: NSWindow {
  var onRequestClose: (() -> Void)?
  var presentationContentSize: NSSize = .zero
  let dragHandle = WindowDragHandle.DragView()

  override var canBecomeKey: Bool {
    true
  }

  override var canBecomeMain: Bool {
    true
  }

  override func performClose(_: Any?) {
    if let onRequestClose {
      onRequestClose()
    } else {
      NSSound.beep()
    }
  }

  override func cancelOperation(_: Any?) {
    onRequestClose?()
  }
}

private struct OnboardingRootView: View {
  let appState: AppState
  let themeManager: ThemeManager
  let route: OnboardingRoute
  let introContentSize: NSSize
  let chrome: (Bool) -> Void
  let dim: (Bool) -> Void
  let unpin: () -> Void
  let onIntroCompleted: () -> Void
  let onComplete: () -> Void

  var body: some View {
    OnboardingFlow(
      appState: appState,
      route: route,
      introContentSize: introContentSize,
      chrome: chrome,
      dim: dim,
      unpin: unpin,
      onIntroCompleted: onIntroCompleted,
      onComplete: onComplete,
    )
    .environment(appState)
    .environment(themeManager)
    .environment(\.lensThemePalette, themeManager.palette)
    .tint(themeManager.accentColor)
  }
}
