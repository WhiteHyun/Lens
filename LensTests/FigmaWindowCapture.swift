#if os(macOS)
import AppKit
import Darwin
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

@MainActor
enum FigmaWindowCapture {
  static func capture(window: NSWindow, to destination: URL) async throws -> NSSize {
    guard window.isVisible, window.windowNumber > 0 else {
      throw CaptureError.windowUnavailable
    }
    if ProcessInfo.processInfo.environment["LENS_CAPTURE_BITMAP"] == "1" {
      return try captureBitmap(window: window, to: destination)
    }
    try await settleFocus(of: window)

    let content = try await SCShareableContent.currentProcess
    guard
      let ownWindow = content.windows.first(where: {
        $0.windowID == CGWindowID(window.windowNumber)
      })
    else {
      throw CaptureError.windowUnavailable
    }
    guard ownWindow.owningApplication?.processID == getpid() else {
      throw CaptureError.wrongProcess
    }

    let filter = SCContentFilter(desktopIndependentWindow: ownWindow)
    let configuration = SCScreenshotConfiguration()
    configuration.showsCursor = false
    configuration.ignoreShadows = true
    configuration.includeChildWindows = true
    configuration.displayIntent = .local
    configuration.dynamicRange = .sdr
    configuration.contentType = UTType.png as UTTypeReference
    let scale = window.backingScaleFactor
    configuration.width = Int((window.frame.width * scale).rounded())
    configuration.height = Int((window.frame.height * scale).rounded())

    try FileManager.default.createDirectory(
      at: destination.deletingLastPathComponent(),
      withIntermediateDirectories: true,
    )
    if FileManager.default.fileExists(atPath: destination.path) {
      try FileManager.default.removeItem(at: destination)
    }
    let output = try await SCScreenshotManager.captureScreenshot(
      contentFilter: filter,
      configuration: configuration,
    )
    guard hasFocus(window) else {
      throw CaptureError.inactiveWindow
    }
    guard let image = output.sdrImage else {
      throw CaptureError.outputMissing
    }
    guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
      throw CaptureError.outputMissing
    }
    try data.write(to: destination)
    return NSSize(width: image.width, height: image.height)
  }

  private static func settleFocus(of window: NSWindow) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(30))
    NSApp.setActivationPolicy(.regular)
    while ContinuousClock.now < deadline {
      NSApp.activate()
      NSRunningApplication.current.activate(options: .activateAllWindows)
      (window.attachedSheet ?? window).makeKeyAndOrderFront(nil)
      try await Task.sleep(for: .milliseconds(150))
      if hasFocus(window) {
        try await Task.sleep(for: .milliseconds(200))
        if hasFocus(window) {
          window.displayIfNeeded()
          return
        }
      }
    }
    throw CaptureError.inactiveWindow
  }

  private static func captureBitmap(window: NSWindow, to destination: URL) throws -> NSSize {
    guard let view = window.contentView?.superview ?? window.contentView else {
      throw CaptureError.windowUnavailable
    }
    view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
      throw CaptureError.outputMissing
    }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let data = rep.representation(using: .png, properties: [:]) else {
      throw CaptureError.outputMissing
    }
    try FileManager.default.createDirectory(
      at: destination.deletingLastPathComponent(),
      withIntermediateDirectories: true,
    )
    try data.write(to: destination)
    return NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
  }

  private static func hasFocus(_ window: NSWindow) -> Bool {
    NSApp.isActive && (window.attachedSheet ?? window).isKeyWindow
  }

  private enum CaptureError: LocalizedError {
    case windowUnavailable
    case wrongProcess
    case outputMissing
    case inactiveWindow

    var errorDescription: String? {
      switch self {
      case .windowUnavailable:
        "The visible capture window was not returned by SCShareableContent.currentProcess."
      case .wrongProcess:
        "ScreenCaptureKit returned a window that is not owned by this test process."
      case .outputMissing:
        "ScreenCaptureKit did not return and save the requested SDR PNG. No fallback image was generated."
      case .inactiveWindow:
        "The capture app/window did not retain foreground and key focus. No inactive-controls image was saved."
      }
    }
  }
}
#endif
