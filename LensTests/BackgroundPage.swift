import AppKit
import SwiftUI
import Testing

@MainActor
final class BackgroundPage {
  private let window: NSWindow
  private let host: NSView

  init(_ view: some View, size: CGSize) async throws {
    host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    window = NSWindow(
      contentRect: CGRect(origin: CGPoint(x: -20000, y: -32000), size: size),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.ignoresMouseEvents = true
    window.orderFrontRegardless()
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    try await settle()
  }

  isolated deinit {
    window.close()
  }

  func settle() async throws {
    for _ in 0 ..< 10 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func takesActivatingClick(_ label: String) throws -> Bool {
    let element = try #require(button(label, in: host), "No \(label)")
    let frame = try window.convertFromScreen(#require(element.accessibilityFrame?()))
    let place = CGPoint(x: frame.midX, y: frame.midY)
    let click = try #require(NSEvent.mouseEvent(
      with: .leftMouseDown,
      location: place,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
    let hit = try #require(host.superview?.hitTest(place))
    return hit.acceptsFirstMouse(for: click)
  }

  func hasButton(_ label: String) -> Bool {
    button(label, in: host) != nil
  }

  func place(of identifier: String) throws -> CGRect {
    let found = try #require(find(identifier, in: host), "No \(identifier)")
    return try window.convertFromScreen(#require(found.accessibilityFrame?()))
  }

  var restBelow: CGFloat? {
    func scrollViews(in view: NSView) -> [NSScrollView] {
      [view as? NSScrollView].compactMap(\.self) + view.subviews.flatMap(scrollViews)
    }
    let tallest = scrollViews(in: host).max { $0.frame.height < $1.frame.height }
    return tallest.map { ($0.documentView?.frame.height ?? 0) - $0.documentVisibleRect.maxY }
  }

  func press(_ identifier: String) throws {
    let found = try #require(find(identifier, in: host), "No \(identifier)")
    #expect(found.accessibilityPerformPress?() == true)
  }

  var texts: [String] {
    texts(in: host)
  }

  private func texts(in element: AnyObject) -> [String] {
    let key = "accessibilityValue"
    let object = (element as? NSObject).flatMap { $0.responds(to: NSSelectorFromString(key)) ? $0 : nil }
    let value = object?.value(forKey: key) as? String
    return [value ?? element.accessibilityLabel?() ?? nil].compactMap(\.self)
      + ((element.accessibilityChildren?() ?? nil) ?? []).flatMap { texts(in: $0 as AnyObject) }
  }

  private func find(_ identifier: String, in element: AnyObject) -> AnyObject? {
    if element.accessibilityIdentifier?() == identifier {
      return element
    }
    for child in (element.accessibilityChildren?() ?? nil) ?? [] {
      if let found = find(identifier, in: child as AnyObject) {
        return found
      }
    }
    return nil
  }

  private func button(_ label: String, in element: AnyObject) -> AnyObject? {
    if element.accessibilityRole?() == .button, (element.accessibilityLabel?() ?? nil) == label {
      return element
    }
    for child in (element.accessibilityChildren?() ?? nil) ?? [] {
      if let found = button(label, in: child as AnyObject) {
        return found
      }
    }
    return nil
  }
}
