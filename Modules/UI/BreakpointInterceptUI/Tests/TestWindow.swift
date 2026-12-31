import AppKit
import SwiftUI
import Testing

@MainActor
final class TestWindow {
  let window: NSWindow
  private var heldKeys: NSEvent.ModifierFlags = []

  init(_ size: NSSize, @ViewBuilder _ content: () -> some View) async throws {
    _ = NSApplication.shared
    window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: content())
    window.orderFrontRegardless()
    try await settle()
  }

  isolated deinit {
    window.orderOut(nil)
  }

  func settle() async throws {
    for _ in 0 ..< 5 {
      try await Task.sleep(for: .milliseconds(20))
      window.contentView?.layoutSubtreeIfNeeded()
    }
  }

  func view<V: NSView>(_: V.Type, where isWanted: (V) -> Bool) -> V? {
    var views = [window.contentView].compactMap(\.self)
    while let view = views.popLast() {
      if let view = view as? V, isWanted(view) {
        return view
      }
      views += view.subviews
    }
    return nil
  }

  func element(_ identifier: String) async throws -> AnyObject? {
    try await element { $0.accessibilityIdentifier?() == identifier }
  }

  func element(labeled label: String) async throws -> AnyObject? {
    try await element { ($0.accessibilityLabel?() ?? nil) == label }
  }

  private func element(where isWanted: (AnyObject) -> Bool) async throws -> AnyObject? {
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    try await settle()
    var elements: [AnyObject] = window.contentView.map { [$0] } ?? []
    while let element = elements.popLast() {
      if isWanted(element) {
        return element
      }
      let children = (element.accessibilityChildren?() ?? nil) ?? []
      elements += children.reversed().map { $0 as AnyObject }
    }
    return nil
  }

  func press(_ identifier: String) async throws {
    try await press(element(identifier), named: identifier)
  }

  func press(labeled label: String) async throws {
    try await press(element(labeled: label), named: label)
  }

  private func press(_ element: AnyObject?, named name: String) async throws {
    let button = try #require(element, "No \(name)")
    #expect(button.accessibilityPerformPress?() == true)
    try await settle()
  }

  func pressReturn(_ modifiers: NSEvent.ModifierFlags = []) async throws {
    try deliver(key(.keyDown, modifiers, characters: "\r", keyCode: 36))
    try await settle()
  }

  func hold(_ modifiers: NSEvent.ModifierFlags) async throws {
    heldKeys = modifiers
    try deliver(key(.flagsChanged, modifiers, characters: "", keyCode: 58))
    try await settle()
  }

  func undo() async throws -> Bool {
    try await choose("undo:")
  }

  func redo() async throws -> Bool {
    try await choose("redo:")
  }

  private func choose(_ command: String) async throws -> Bool {
    let item = NSMenuItem(title: command, action: Selector(command), keyEquivalent: "")
    let responder = try #require(window.firstResponder)
    let target = sequence(first: responder, next: \.nextResponder).first { $0.responds(to: item.action) }
    guard (target as? any NSMenuItemValidation)?.validateMenuItem(item) == true else { return false }
    let isDone = responder.tryToPerform(item.action!, with: item)
    try await settle()
    return isDone
  }

  func click(_ point: NSPoint) throws {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      try window.sendEvent(#require(NSEvent.mouseEvent(
        with: type,
        location: point,
        modifierFlags: heldKeys,
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1,
      )))
    }
  }

  private func key(
    _ type: NSEvent.EventType,
    _ modifiers: NSEvent.ModifierFlags,
    characters: String,
    keyCode: UInt16,
  ) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
      with: type,
      location: .zero,
      modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: false,
      keyCode: keyCode,
    ))
  }

  private func deliver(_ event: NSEvent) throws {
    let menu = NSApp.mainMenu
    let windowKeys = WindowKeys()
    windowKeys.window = window
    NSApp.mainMenu = windowKeys
    defer { NSApp.mainMenu = menu }
    NSApp.postEvent(event, atStart: true)
    let next = NSApp.nextEvent(
      matching: NSEvent.EventTypeMask(type: event.type),
      until: .now,
      inMode: .default,
      dequeue: true,
    )
    try NSApp.sendEvent(#require(next))
  }
}

private final nonisolated class WindowKeys: NSMenu {
  weak var window: NSWindow?

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard let window else { return false }
    self.window = nil
    nonisolated(unsafe) let event = event
    MainActor.assumeIsolated {
      if !event.modifierFlags.contains(.command) || !window.performKeyEquivalent(with: event) {
        window.sendEvent(event)
      }
    }
    return true
  }
}

private final class QuietWindow: NSWindow {
  override func noResponder(for _: Selector) {
  }
}
