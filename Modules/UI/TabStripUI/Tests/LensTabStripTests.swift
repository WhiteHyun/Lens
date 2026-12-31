import AppKit
import CustomDump
import SwiftUI
import Testing
@testable import TabStripUI

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LensTabStripTests {
  @Test
  func `a tab is chosen on the press, and the rest of the click adds nothing`() async throws {
    let page = try await Page()
    try page.send(.leftMouseDown, on: .headers)
    expectNoDifference(page.model.chosen, [.headers])
    try page.send(.leftMouseUp, on: .headers)
    try await page.settle()
    expectNoDifference(page.model.chosen, [.headers])
  }

  @Test
  func `the tab that is chosen already isn't chosen again`() async throws {
    let page = try await Page()
    try page.click(.body)
    try await page.settle()
    expectNoDifference(page.model.chosen, [])
  }

  @Test
  func `the second press of a double click doesn't choose what came under the pointer`() async throws {
    let page = try await Page()
    try page.click(.headers)
    try page.click(.cookies, clickCount: 2)
    try await page.settle()
    expectNoDifference(page.model.chosen, [.headers])
  }

  @Test
  func `a disabled strip chooses nothing`() async throws {
    let page = try await Page()
    page.model.isEnabled = false
    try await page.settle()
    try page.click(.headers)
    try await page.settle()
    expectNoDifference(page.model.chosen, [])
  }

  @Test
  func `no title moves, whichever tab is chosen and however much each holds`() async throws {
    let page = try await Page(keepsCountRoom: true)
    page.model.badges = [.headers: .count(14), .cookies: .count(2), .body: .empty]
    try await page.settle()
    let places = try page.places()

    for section in Section.allCases {
      page.model.selection = section
      try await page.settle()
      try expectNoDifference(page.places(), places)
    }
    for badges: [Section: LensTabBadge] in [[.headers: .count(3), .cookies: .empty], [:]] {
      page.model.badges = badges
      try await page.settle()
      try expectNoDifference(page.places(), places)
    }
  }

  @Test
  func `titles stand equally far apart, also after one that has no count`() async throws {
    let titles = try await Page().steps()
    let page = try await Page(keepsCountRoom: true)
    page.model.badges = [.body: .empty, .headers: .count(5)]
    try await page.settle()
    let rooms = try zip(page.steps(), titles).map { $0 - $1 }
    let first = try #require(rooms.first)
    #expect(first > 1)
    #expect(rooms.allSatisfy { abs($0 - first) <= 1 }, "\(rooms)")
  }

  @Test
  func `the room a strip is said to need is what its titles take`() async throws {
    let page = try await Page()
    let taken = page.maxX(of: .raw) - page.minX(of: .body)
    let needed = LensTabStripWidth.fitting(Section.allCases.map(\.rawValue))
    #expect(needed >= taken - 0.5)
    #expect(needed - taken <= CGFloat(Section.allCases.count))
    #expect(LensTabStripWidth.fitting([]) == 0)
  }

  @Test
  func `the underline is as wide as the title with its count`() async throws {
    let page = try await Page()
    page.model.badges = [.headers: .count(3)]
    page.model.selection = .headers
    try await page.settle()
    let one = try #require(page.underline)
    page.model.badges = [.headers: .count(33)]
    try await page.settle()
    let two = try #require(page.underline)
    page.model.badges = [.headers: .empty]
    try await page.settle()
    let none = try #require(page.underline)

    #expect(none.length < one.length)
    #expect(one.length < two.length)
    #expect(none.lowerBound == one.lowerBound)
    #expect(one.lowerBound == two.lowerBound)
  }

  @Test
  func `the underline slides to the tab that is pressed`() async throws {
    let page = try await Page()
    let start = try #require(page.underline)
    try page.click(.raw)
    let seen = try await page.underlines()
    let end = try #require(seen.last)
    #expect(end.lowerBound > start.upperBound)
    #expect(seen.contains { $0.lowerBound > start.lowerBound + 2 && $0.lowerBound < end.lowerBound - 2 })
  }

  @Test
  func `with Reduce Motion it is there at once`() async throws {
    let page = try await Page(reducesMotion: true)
    let start = try #require(page.underline)
    try page.click(.raw)
    let seen = try await page.underlines()
    let end = try #require(seen.last)
    #expect(end.lowerBound > start.upperBound)
    #expect(seen.allSatisfy { $0 == start || $0 == end })
  }

  @Test
  func `it is there at once when another request changes the tab`() async throws {
    let page = try await Page()
    try page.click(.cookies)
    _ = try await page.underlines()
    let start = try #require(page.underline)
    page.model.selection = .body
    let seen = try await page.underlines()
    let end = try #require(seen.last)
    #expect(end.upperBound < start.lowerBound)
    #expect(seen.allSatisfy { $0 == start || $0 == end })
  }

  @Test
  func `the chosen tab is in sight whole, with the start of the next one`() async throws {
    let page = try await Page(width: 160)
    try await page.wait { page.isInSight(.body) }
    #expect(!page.isInSight(.raw))
    for (section, next) in [(Section.headers, Section.cookies), (.cookies, .raw)] {
      page.model.selection = section
      try await page.wait { page.isInSight(section) && page.minX(of: next) <= 136.5 }
      #expect(page.isInSight(section))
      #expect(page.minX(of: next) <= 136.5)
    }
    page.model.selection = .raw
    try await page.wait { page.isInSight(.raw) }
    #expect(page.isInSight(.raw))
    for (section, previous) in [(Section.cookies, Section.headers), (.headers, .body)] {
      page.model.selection = section
      try await page.wait { page.isInSight(section) && page.maxX(of: previous) >= 23.5 }
      #expect(page.isInSight(section))
      #expect(page.maxX(of: previous) >= 23.5)
    }
  }

  @Test
  func `it stays in sight in a pane that gets narrower, and is when the strip comes up`() async throws {
    let page = try await Page(width: 400, selection: .raw)
    #expect(page.isInSight(.raw))
    page.model.width = 160
    try await page.wait { page.isInSight(.raw) }
    #expect(page.isInSight(.raw))

    let narrow = try await Page(width: 160, selection: .raw)
    try await narrow.wait { narrow.isInSight(.raw) }
    #expect(narrow.isInSight(.raw))
  }

  @Test
  func `the strip is one stop for the Tab key, and the arrows go from tab to tab`() async throws {
    let page = try await Page()
    try #require(await page.tabToStrip())
    let strip = page.window.firstResponder

    try await page.press(.right)
    try await page.press(.right)
    expectNoDifference(page.model.chosen, [.headers, .cookies])
    try await page.press(.left)
    #expect(page.model.selection == .headers)
    for _ in 0 ..< 5 {
      try await page.press(.left)
    }
    #expect(page.model.selection == .body)
    expectNoDifference(page.model.chosen, [.headers, .cookies, .headers, .body])
    #expect(page.window.unansweredKeys == 0)
    #expect(page.window.firstResponder === strip)

    try await page.press(.right, .command)
    #expect(page.model.selection == .body)

    for _ in 0 ..< 3 {
      page.window.selectNextKeyView(nil)
      try await page.settle()
      #expect(page.window.firstResponder === strip || page.window.firstResponder === page.window)
    }
  }

  @Test
  func `a click leaves the keyboard where it is`() async throws {
    let page = try await Page()
    let holder = page.window.firstResponder
    try page.click(.headers)
    try await page.settle()
    #expect(page.model.selection == .headers)
    #expect(page.window.firstResponder === holder)
  }

  @Test
  func `VoiceOver reads what a tab holds with its title, and chooses it`() async throws {
    let page = try await Page()
    page.model.badges = [.headers: .count(14), .cookies: .empty, .raw: .empty]
    try await page.settle()
    try expectNoDifference(
      Section.allCases.map { try page.spoken($0) },
      [
        Spoken(label: "Body", value: "", isSelected: true),
        Spoken(label: "Headers", value: "14", isSelected: false),
        Spoken(label: "Cookies", value: "Empty", isSelected: false),
        Spoken(label: "Raw", value: "Empty", isSelected: false),
      ],
    )
    let raw = try #require(page.element(.raw))
    #expect(raw.accessibilityPerformPress?() == true)
    expectNoDifference(page.model.chosen, [.raw])
  }
}

private enum Section: String, CaseIterable {
  case body = "Body"
  case headers = "Headers"
  case cookies = "Cookies"
  case raw = "Raw"
}

private struct Spoken: Equatable {
  let label: String
  let value: String
  let isSelected: Bool
}

extension ClosedRange<CGFloat> {
  fileprivate var length: CGFloat {
    upperBound - lowerBound
  }
}

@MainActor
private final class Page {
  @MainActor
  @Observable
  final class Model {
    var selection: Section
    var badges: [Section: LensTabBadge] = [:]
    var isEnabled = true
    var width: CGFloat
    var chosen: [Section] = []

    init(selection: Section, width: CGFloat) {
      self.selection = selection
      self.width = width
    }

    var choice: Section {
      get { selection }
      set {
        chosen.append(newValue)
        selection = newValue
      }
    }
  }

  private struct Strip: View {
    @Bindable var model: Model
    let reducesMotion: Bool
    let keepsCountRoom: Bool

    var body: some View {
      LensTabStrip(
        items: Section.allCases,
        selection: $model.choice,
        identifier: { "tab-\($0.rawValue)" },
        title: \.rawValue,
        keepsCountRoom: keepsCountRoom,
      ) { model.badges[$0] }
        .disabled(!model.isEnabled)
        .environment(\._accessibilityReduceMotion, reducesMotion)
        .frame(width: model.width)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  private static let size: CGSize = .init(width: 400, height: 60)

  let model: Model
  let window: FrontWindow
  private let content: NSView

  init(
    width: CGFloat = 400,
    selection: Section = .body,
    reducesMotion: Bool = false,
    keepsCountRoom: Bool = false,
  ) async throws {
    _ = NSApplication.shared
    model = Model(selection: selection, width: width)
    window = FrontWindow(
      contentRect: CGRect(origin: CGPoint(x: -20000, y: -26000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.animationBehavior = .none
    content = NSHostingView(rootView: Strip(
      model: model,
      reducesMotion: reducesMotion,
      keepsCountRoom: keepsCountRoom,
    ))
    window.contentView = content
    window.orderFrontRegardless()
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    try await wait { frame(of: .body) != nil && underline != nil }
    try await settle()
  }

  isolated deinit {
    window.close()
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(60))
    content.layoutSubtreeIfNeeded()
  }

  func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 200 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
      content.layoutSubtreeIfNeeded()
    }
  }

  func click(_ section: Section, clickCount: Int = 1) throws {
    try send(.leftMouseDown, on: section, clickCount: clickCount)
    try send(.leftMouseUp, on: section, clickCount: clickCount)
  }

  func send(_ type: NSEvent.EventType, on section: Section, clickCount: Int = 1) throws {
    let tab = try #require(frame(of: section))
    let event = try #require(NSEvent.mouseEvent(
      with: type,
      location: CGPoint(x: tab.minX + 6, y: Self.size.height - tab.midY),
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: clickCount,
      pressure: type == .leftMouseUp ? 0 : 1,
    ))
    NSApp.postEvent(event, atStart: true)
    try NSApp.sendEvent(#require(NSApp.nextEvent(matching: .any, until: .now + 1, inMode: .default, dequeue: true)))
  }

  enum Key: UInt16 {
    case left = 123
    case right = 124
  }

  func tabToStrip() async throws -> Bool {
    window.selectNextKeyView(nil)
    try await settle()
    return window.firstResponder !== window
  }

  func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) async throws {
    let characters = String(UnicodeScalar(key == .left ? NSLeftArrowFunctionKey : NSRightArrowFunctionKey)!)
    let event = NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers.union([.numericPad, .function]),
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: false,
      keyCode: key.rawValue,
    )
    event.map(window.sendEvent)
    try await settle()
  }

  func frame(of section: Section) -> CGRect? {
    guard let frame = element(section)?.accessibilityFrame?() else { return nil }
    let inWindow = window.convertFromScreen(frame)
    return CGRect(
      x: inWindow.minX,
      y: Self.size.height - inWindow.maxY,
      width: inWindow.width,
      height: inWindow.height,
    )
  }

  func places() throws -> [CGFloat] {
    try Section.allCases.map { try #require(frame(of: $0)).minX }
  }

  func steps() throws -> [CGFloat] {
    let places = try places()
    return zip(places.dropFirst(), places).map { $0 - $1 }
  }

  func minX(of section: Section) -> CGFloat {
    frame(of: section)?.minX ?? .infinity
  }

  func maxX(of section: Section) -> CGFloat {
    frame(of: section)?.maxX ?? -.infinity
  }

  func isInSight(_ section: Section) -> Bool {
    guard let tab = frame(of: section) else { return false }
    return tab.minX >= -0.5 && tab.maxX <= model.width + 0.5
  }

  var underline: ClosedRange<CGFloat>? {
    guard
      let frame = frame(of: .body),
      let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)
    else { return nil }
    content.cacheDisplay(in: content.bounds, to: bitmap)
    let scale = CGFloat(bitmap.pixelsWide) / content.bounds.width
    let row = Int((frame.maxY - 1) * scale)
    let drawn = (0 ..< bitmap.pixelsWide).filter { bitmap.colorAt(x: $0, y: row)?.alphaComponent ?? 0 > 0.5 }
    guard let first = drawn.first, let last = drawn.last else { return nil }
    return CGFloat(first) / scale ... CGFloat(last) / scale
  }

  func underlines() async throws -> [ClosedRange<CGFloat>] {
    var seen = [ClosedRange<CGFloat>]()
    var still = 0
    for _ in 0 ..< 400 where still < 40 {
      content.layoutSubtreeIfNeeded()
      if let underline, underline != seen.last {
        seen.append(underline)
        still = 0
      } else {
        still += 1
      }
      try await Task.sleep(for: .milliseconds(8))
    }
    return seen
  }

  func spoken(_ section: Section) throws -> Spoken {
    let tab = try #require(element(section))
    return Spoken(
      label: (tab.accessibilityLabel?() ?? nil) ?? "",
      value: (tab as? NSObject)?.value(forKey: "accessibilityValue") as? String ?? "",
      isSelected: tab.isAccessibilitySelected?() ?? false,
    )
  }

  func element(_ section: Section) -> AnyObject? {
    func find(in element: AnyObject) -> AnyObject? {
      if element.accessibilityIdentifier?() == "tab-\(section.rawValue)" {
        return element
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        if let found = find(in: child as AnyObject) {
          return found
        }
      }
      return nil
    }
    return find(in: content)
  }
}

private final class FrontWindow: NSWindow {
  private(set) var unansweredKeys = 0

  override var isKeyWindow: Bool {
    true
  }

  override var canBecomeKey: Bool {
    true
  }

  @objc(_allowsAnyValidResponder)
  func allowsAnyValidResponder() -> Bool {
    true
  }

  override func keyDown(with _: NSEvent) {
    unansweredKeys += 1
  }
}
