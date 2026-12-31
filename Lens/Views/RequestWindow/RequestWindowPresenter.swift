import AppKit
import DesignTokens
import QuartzCore
import SwiftUI

@MainActor
final class RequestWindowPresenter {
  static let defaultContentSize: NSSize = .init(width: 960, height: 620)
  static let minimumContentSize: NSSize = .init(width: 480, height: 480)
  static let identifier = "lens-request"

  private(set) var window: RequestWindow?
  var animates = true
  private var origin: NSPoint?
  private var closingSnapshot: (image: CGImage, time: TimeInterval)?
  private var transition: RequestWindowTransition?

  private static let closingSnapshotLife: TimeInterval = 30

  init() {
    InputRecorder.shared.start()
  }

  var isPresented: Bool {
    window != nil
  }

  func present(
    @ViewBuilder content: () -> some View,
    beside mainWindow: NSWindow? = nil,
    from origin: NSPoint? = nil,
    onRequestClose: @escaping () -> Void,
  ) {
    let asksToClose = { [weak self] in
      self?.takeClosingSnapshot()
      onRequestClose()
    }
    if let window {
      window.onRequestClose = asksToClose
      show(window)
      return
    }
    self.origin = origin
    closingSnapshot = nil
    let window = RequestWindow(
      contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false,
    )
    window.onRequestClose = asksToClose
    window.delegate = window
    window.title = String(localized: "Request")
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.backgroundColor = NSColor(Color.lensBackgroundDefault)
    window.identifier = NSUserInterfaceItemIdentifier(Self.identifier)
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.tabbingMode = .disallowed
    window.contentMinSize = Self.minimumContentSize
    window.contentView = NSHostingView(rootView: content())
    window.setContentSize(Self.defaultContentSize)
    if !window.setFrameUsingName(Self.frameName) {
      if let frame = mainWindow?.frame {
        window.setFrameOrigin(NSPoint(
          x: frame.midX - window.frame.width / 2,
          y: frame.midY - window.frame.height / 2,
        ))
      } else {
        window.center()
      }
    }
    window.setFrameAutosaveName(Self.frameName)
    self.window = window
    transition?.cancel()
    transition = nil
    guard shouldAnimate else {
      show(window)
      clearFocus(in: window)
      return
    }
    window.alphaValue = 0
    show(window)
    clearFocus(in: window)
    guard let image = RequestWindowTransition.snapshot(of: window) else {
      window.alphaValue = 1
      show(window)
      return
    }
    transition = RequestWindowTransition(image: image, frame: window.frame, origin: origin, screen: window.screen)
    transition?.run(.opening) { [weak self, weak window] in
      self?.transition = nil
      guard let window, self?.window === window else { return }
      window.alphaValue = 1
      self?.show(window)
    }
  }

  func dismiss() {
    guard let window else { return }
    transition?.cancel()
    transition = nil
    let wasSeen = window.isVisible && !window.isMiniaturized && window.alphaValue > 0
    let image = shouldAnimate && wasSeen ? freshClosingSnapshot ?? RequestWindowTransition.snapshot(of: window) : nil
    let frame = window.frame
    let screen = window.screen
    window.orderOut(nil)
    window.contentView = nil
    window.alphaValue = 1
    self.window = nil
    closingSnapshot = nil
    guard let image else { return }
    transition = RequestWindowTransition(image: image, frame: frame, origin: origin, screen: screen)
    transition?.run(.closing) { [weak self] in
      self?.transition = nil
    }
  }

  private var shouldAnimate: Bool {
    animates && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }

  private func takeClosingSnapshot() {
    guard let window, let image = RequestWindowTransition.snapshot(of: window) else { return }
    let time = ProcessInfo.processInfo.systemUptime
    closingSnapshot = (image, time)
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.closingSnapshotLife) { [weak self] in
      if self?.closingSnapshot?.time == time {
        self?.closingSnapshot = nil
      }
    }
  }

  private var freshClosingSnapshot: CGImage? {
    guard
      let closingSnapshot,
      ProcessInfo.processInfo.systemUptime - closingSnapshot.time < Self.closingSnapshotLife
    else { return nil }
    return closingSnapshot.image
  }

  private func clearFocus(in window: NSWindow) {
    window.makeFirstResponder(nil)
  }

  private static let frameName = "LensRequestWindow"

  func clickLocation() -> NSPoint? {
    InputRecorder.shared.recentClick()
  }

  private func show(_ window: NSWindow) {
    if window.isMiniaturized {
      window.deminiaturize(nil)
    }
    window.makeKeyAndOrderFront(nil)
  }
}

final class RequestWindow: NSWindow, NSWindowDelegate {
  var onRequestClose: (() -> Void)?

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if super.performKeyEquivalent(with: event) {
      return true
    }
    return event.type == .keyDown
      && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
      && event.charactersIgnoringModifiers == "s"
  }

  func windowShouldClose(_: NSWindow) -> Bool {
    guard let onRequestClose else { return true }
    onRequestClose()
    return false
  }
}

@MainActor
final class RequestWindowTransition {
  enum Direction {
    case opening
    case closing
  }

  static let identifier = "lens-request-transition"
  private static let cornerRadius: CGFloat = 16
  private static let scaleAtOrigin: CGFloat = 0.3
  private static let scaleInPlace: CGFloat = 0.94

  private let overlay: NSWindow
  private let picture: CALayer
  private let start: CATransform3D
  private var isFinished = false

  init(image: CGImage, frame: NSRect, origin: NSPoint?, screen: NSScreen?) {
    let screenFrame = (screen ?? NSScreen.main)?.frame ?? frame
    let origin = origin.map {
      NSPoint(
        x: min(max($0.x, screenFrame.minX), screenFrame.maxX),
        y: min(max($0.y, screenFrame.minY), screenFrame.maxY),
      )
    }
    overlay = NSWindow(contentRect: screenFrame, styleMask: .borderless, backing: .buffered, defer: false)
    overlay.identifier = NSUserInterfaceItemIdentifier(Self.identifier)
    overlay.isOpaque = false
    overlay.backgroundColor = .clear
    overlay.hasShadow = false
    overlay.ignoresMouseEvents = true
    overlay.isReleasedWhenClosed = false
    overlay.level = .floating
    overlay.collectionBehavior = [.transient, .ignoresCycle]

    let host = NSView(frame: NSRect(origin: .zero, size: screenFrame.size))
    host.wantsLayer = true
    overlay.contentView = host

    let rect = frame.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    picture = CALayer()
    picture.frame = rect
    picture.shadowColor = NSColor.black.cgColor
    picture.shadowOpacity = 0.28
    picture.shadowRadius = 22
    picture.shadowOffset = CGSize(width: 0, height: -10)
    picture.shadowPath = CGPath(
      roundedRect: CGRect(origin: .zero, size: rect.size),
      cornerWidth: Self.cornerRadius,
      cornerHeight: Self.cornerRadius,
      transform: nil,
    )
    let content = CALayer()
    content.frame = CGRect(origin: .zero, size: rect.size)
    content.contents = image
    content.contentsGravity = .resize
    content.cornerRadius = Self.cornerRadius
    content.cornerCurve = .continuous
    content.masksToBounds = true
    picture.addSublayer(content)
    host.layer?.addSublayer(picture)

    if let origin {
      let scale = CATransform3DMakeScale(Self.scaleAtOrigin, Self.scaleAtOrigin, 1)
      start = CATransform3DConcat(scale, CATransform3DMakeTranslation(origin.x - frame.midX, origin.y - frame.midY, 0))
    } else {
      start = CATransform3DMakeScale(Self.scaleInPlace, Self.scaleInPlace, 1)
    }
  }

  func run(_ direction: Direction, completion: @escaping () -> Void) {
    overlay.orderFrontRegardless()
    let transform: CAAnimation
    let opacity = CABasicAnimation(keyPath: "opacity")
    switch direction {
    case .opening:
      let spring = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.1)
      spring.keyPath = "transform"
      spring.fromValue = start
      spring.toValue = CATransform3DIdentity
      transform = spring
      opacity.fromValue = 0
      opacity.toValue = 1
      opacity.duration = 0.14
      opacity.timingFunction = CAMediaTimingFunction(name: .easeOut)

    case .closing:
      let shrink = CABasicAnimation(keyPath: "transform")
      shrink.fromValue = CATransform3DIdentity
      shrink.toValue = start
      shrink.duration = 0.18
      shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
      transform = shrink
      opacity.fromValue = 1
      opacity.toValue = 0
      opacity.duration = 0.16
      opacity.timingFunction = CAMediaTimingFunction(name: .easeIn)
      picture.transform = start
      picture.opacity = 0
    }
    let complete = { [weak self] in
      guard let self, !self.isFinished else { return }
      finish()
      completion()
    }
    CATransaction.begin()
    CATransaction.setCompletionBlock {
      MainActor.assumeIsolated(complete)
    }
    picture.add(transform, forKey: "transform")
    picture.add(opacity, forKey: "opacity")
    CATransaction.commit()
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.deadline, execute: complete)
  }

  private static let deadline: TimeInterval = 1

  func cancel() {
    guard !isFinished else { return }
    finish()
  }

  private func finish() {
    isFinished = true
    picture.removeAllAnimations()
    overlay.orderOut(nil)
  }

  static func snapshot(of window: NSWindow) -> CGImage? {
    guard let frameView = window.contentView?.superview else { return nil }
    frameView.layoutSubtreeIfNeeded()
    guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return nil }
    frameView.cacheDisplay(in: frameView.bounds, to: rep)
    return rep.cgImage
  }
}

@MainActor
final class InputRecorder {
  static let shared: InputRecorder = .init()

  private static let recency: TimeInterval = 1

  private var monitor: Any?
  private var lastClick: (location: NSPoint, time: TimeInterval)?
  private var lastKey: TimeInterval = 0

  func start() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
      MainActor.assumeIsolated {
        self?.record(event)
      }
      return event
    }
  }

  private func record(_ event: NSEvent) {
    if event.type == .keyDown {
      recordKey(at: event.timestamp)
    } else {
      recordClick(at: NSEvent.mouseLocation, time: event.timestamp)
    }
  }

  func recordClick(at location: NSPoint, time: TimeInterval) {
    lastClick = (location, time)
  }

  func recordKey(at time: TimeInterval) {
    lastKey = time
  }

  func recentClick(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> NSPoint? {
    if let lastClick, lastClick.time > lastKey, now - lastClick.time < Self.recency {
      return lastClick.location
    }
    guard
      let event = NSApp.currentEvent,
      [.leftMouseUp, .leftMouseDown, .rightMouseUp, .rightMouseDown].contains(event.type),
      event.timestamp > lastKey,
      now - event.timestamp < Self.recency
    else { return nil }
    return NSEvent.mouseLocation
  }
}
