import AppKit
import SwiftUI
import Testing
@testable import ButtonsUI

@MainActor
struct PressTests {
  @Test
  func `a button that chooses acts on the press, and the end of the click adds nothing`() async throws {
    let log = Log()
    let page = try await Page(Choice(log: log))

    try page.send(.leftMouseDown)
    #expect(log.entries == ["chosen"])

    try page.send(.leftMouseUp)
    try await page.settle()
    #expect(log.entries == ["chosen"])

    try page.send(.leftMouseDown, clickCount: 2)
    try page.send(.leftMouseUp, clickCount: 2)
    try await page.settle()
    #expect(log.entries == ["chosen", "chosen"])
  }

  @Test
  func `letting go elsewhere doesn't take the choice back`() async throws {
    let log = Log()
    let page = try await Page(Choice(log: log))

    try page.send(.leftMouseDown)
    try page.send(.leftMouseDragged, at: Page.outside)
    try page.send(.leftMouseUp, at: Page.outside)
    try await page.settle()

    #expect(log.entries == ["chosen"])
  }

  @Test
  func `VoiceOver runs the action once, also right after a click let go elsewhere`() async throws {
    let log = Log()
    let page = try await Page(Choice(log: log))

    try page.pressWithVoiceOver()
    #expect(log.entries == ["chosen"])

    try page.send(.leftMouseDown)
    try page.send(.leftMouseUp, at: Page.outside)
    try await page.settle()
    try page.pressWithVoiceOver()
    #expect(log.entries == ["chosen", "chosen", "chosen"])
  }

  @Test
  func `a button among them that does something else acts when it is let go`() async throws {
    let log = Log()
    let page = try await Page(Choice(actsOnPress: false, log: log))

    try page.send(.leftMouseDown)
    #expect(log.entries.isEmpty)
    try page.send(.leftMouseUp)
    try await page.settle()
    #expect(log.entries == ["chosen"])
  }

  @Test
  func `a disabled button hears no press`() async throws {
    let log = Log()
    let page = try await Page(Choice(log: log).disabled(true))

    try page.send(.leftMouseDown)
    try page.send(.leftMouseUp)
    try await page.settle()
    #expect(log.entries.isEmpty)
  }

  @Test
  func `a press leaves the tap beneath its click, and ends after both`() async throws {
    let log = Log()
    let page = try await Page(Row(log: log).onTapGesture { log.entries.append("tapped") })

    try page.send(.leftMouseDown)
    #expect(log.entries == ["pressed"])
    try page.send(.leftMouseUp)
    try await page.settle()
    #expect(log.entries.filter { $0 != "tapped" } == ["pressed", "clicked", "ended"])
    #expect(log.entries.contains("tapped"))
    #expect(log.entries.last == "ended")
  }

  @Test
  func `a click may take its time`() async throws {
    let log = Log()
    let page = try await Page(Row(log: log))

    try page.send(.leftMouseDown)
    try await Task.sleep(for: .milliseconds(900))
    #expect(log.entries == ["pressed"])
    try page.send(.leftMouseUp)
    try await page.settle()
    #expect(log.entries == ["pressed", "clicked", "ended"])
  }

  @Test
  func `the pointer may slip in a click but not wander off and back`() async throws {
    let log = Log()
    let page = try await Page(Row(log: log))
    let slipped = CGPoint(x: Page.middle.x + 3, y: Page.middle.y - 2)
    let away = CGPoint(x: Page.middle.x + 30, y: Page.middle.y)

    try page.send(.leftMouseDown)
    try page.send(.leftMouseDragged, at: slipped)
    try page.send(.leftMouseUp, at: slipped)
    try await page.settle()
    #expect(log.entries == ["pressed", "clicked", "ended"])

    log.entries = []
    try page.send(.leftMouseDown)
    try page.send(.leftMouseDragged, at: away)
    try page.send(.leftMouseDragged)
    try page.send(.leftMouseUp)
    try await page.settle()
    #expect(log.entries == ["pressed", "ended"])
  }

  @Test
  func `a click says where it was let go`() async throws {
    let places = Places()
    let content = Surface()
      .onPress { places.all.append($0.location(in: .local)) } clicked: { places.all.append($0.location(in: .named("page"))) }
      .padding(EdgeInsets(top: 0, leading: 40, bottom: 0, trailing: 0))
    let page = try await Page(content.frame(width: 300, height: 200).coordinateSpace(name: "page"))
    try page.send(.leftMouseDown, at: CGPoint(x: Page.middle.x + 10, y: Page.middle.y + 4))
    try page.send(.leftMouseUp, at: CGPoint(x: Page.middle.x + 11, y: Page.middle.y + 4))
    #expect(places.all == [CGPoint(x: 50, y: 16), CGPoint(x: 161, y: 96)])
  }

  @Test
  func `a press says which keys are held and which click of several it is`() async throws {
    let presses = Presses()
    let page = try await Page(Surface().onPress { presses.all.append($0) })

    for (keys, count) in [(NSEvent.ModifierFlags(), 1), ([.command], 1), ([.command, .shift], 1), ([.shift, .capsLock], 2)] {
      try page.send(.leftMouseDown, keys: keys, clickCount: count)
      try page.send(.leftMouseUp, keys: keys, clickCount: count)
      try await page.settle()
    }

    #expect(presses.all.map(\.modifiers) == [[], [.command], [.command, .shift], [.shift]])
    #expect(presses.all.map(\.clickCount) == [1, 1, 1, 2])
  }

  @Test
  func `a Control-click is the menu's, not a press`() async throws {
    let log = Log()
    let page = try await Page(Row(log: log))

    try page.send(.leftMouseDown, keys: .control)
    #expect(!log.entries.contains("pressed"))
  }

  @Test
  func `what only chooses takes the click that brings Lens to the front`() async throws {
    #expect(try await Page(Choice(log: Log())).takesActivatingClick)
    #expect(try await Page(Row(log: Log())).takesActivatingClick)
    #expect(try await Page(button(.lensQuiet)).takesActivatingClick)
    #expect(try await Page(button(.lensPrimary)).takesActivatingClick)
  }

  @Test
  func `what deletes or switches something waits for the next click`() async throws {
    #expect(try await !Page(button(.lensDanger)).takesActivatingClick)
    #expect(try await !Page(button(.lensQuiet, role: .destructive)).takesActivatingClick)
    let toggle = Toggle("Enabled", isOn: .constant(true)).labelsHidden()
    #expect(try await !Page(toggle.toggleStyle(.lensSwitch)).takesActivatingClick)
    #expect(try await Page(toggle.toggleStyle(.lensCheckbox)).takesActivatingClick)
  }

  @Test
  func `in a sheet the buttons wait for the next click and the fields don't`() async throws {
    #expect(try await !Page(button(.lensPrimary).buttonsIgnoreActivatingClick()).takesActivatingClick)
    #expect(try await !Page(button(.lensQuiet).buttonsIgnoreActivatingClick()).takesActivatingClick)
    let field = TextField("Name", text: .constant("Checkout"))
    #expect(try await Page(field.buttonsIgnoreActivatingClick()).takesActivatingClick)
  }

  private func button(_ style: LensButtonStyle, role: ButtonRole? = nil) -> some View {
    Button("Clear", role: role) {
    }
    .buttonStyle(style)
  }
}

@MainActor
private final class Log {
  var entries: [String] = []
}

@MainActor
private final class Presses {
  var all: [Press] = []
}

@MainActor
private final class Places {
  var all: [CGPoint] = []
}

private struct Choice: View {
  private struct Look: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      Surface().opacity(configuration.isPressed ? 0.5 : 1)
    }
  }

  var actsOnPress = true
  let log: Log

  var body: some View {
    Button("Traffic") { log.entries.append("chosen") }
      .buttonStyle(PressButtonStyle(Look(), actsOnPress: actsOnPress))
  }
}

private struct Row: View {
  let log: Log

  var body: some View {
    Surface().onPress { _ in
      log.entries.append("pressed")
    } clicked: { _ in
      log.entries.append("clicked")
    } ended: {
      log.entries.append("ended")
    }
  }
}

private struct Surface: View {
  var body: some View {
    Color.gray.frame(width: 120, height: 40)
  }
}

@MainActor
private final class Page {
  static let middle: CGPoint = .init(x: 150, y: 100)
  static let outside: CGPoint = .init(x: 20, y: 20)

  private let window: NSWindow

  init(_ content: some View) async throws {
    _ = NSApplication.shared
    window = NSWindow(
      contentRect: CGRect(x: -20000, y: -22000, width: 300, height: 200),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: content.frame(width: 300, height: 200))
    window.orderFrontRegardless()
    try await settle()
  }

  isolated deinit {
    window.close()
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(60))
  }

  func send(
    _ type: NSEvent.EventType,
    at place: CGPoint = middle,
    keys: NSEvent.ModifierFlags = [],
    clickCount: Int = 1,
  ) throws {
    try NSApp.postEvent(event(type, at: place, keys: keys, clickCount: clickCount), atStart: true)
    try NSApp.sendEvent(#require(NSApp.nextEvent(matching: .any, until: .now + 1, inMode: .default, dequeue: true)))
  }

  var takesActivatingClick: Bool {
    get throws {
      let content = try #require(window.contentView)
      let hit = content.superview?.hitTest(Self.middle)
      return try hit?.acceptsFirstMouse(for: event(.leftMouseDown, at: Self.middle)) == true
    }
  }

  func pressWithVoiceOver() throws {
    let content = try #require(window.contentView)
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    content.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    var buttons = [AnyObject]()
    func visit(_ element: AnyObject) {
      if element.accessibilityRole?() == .button {
        buttons.append(element)
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        visit(child as AnyObject)
      }
    }
    visit(content)
    try #require(buttons.count == 1)
    #expect(buttons[0].accessibilityPerformPress?() == true)
  }

  private func event(
    _ type: NSEvent.EventType,
    at place: CGPoint,
    keys: NSEvent.ModifierFlags = [],
    clickCount: Int = 1,
  ) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
      with: type,
      location: place,
      modifierFlags: keys,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: clickCount,
      pressure: type == .leftMouseUp ? 0 : 1,
    ))
  }
}
