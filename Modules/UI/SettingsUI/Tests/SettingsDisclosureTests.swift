import AppKit
import SettingsUI
import SwiftUI
import Testing

@MainActor
@Suite(.serialized)
struct SettingsDisclosureTests {
  @Test
  func `a click on the title opens it, and one more closes it`() async throws {
    let page = try await Page()
    defer { page.close() }

    page.clickTitle()
    try await page.wait { page.model.isExpanded }
    try await page.settle()
    page.clickTitle()
    try await page.wait { !page.model.isExpanded }
  }

  @Test(arguments: [false, true])
  func `what opens below the window's edge takes the page along just far enough`(reducesMotion: Bool) async throws {
    let page = try await Page(reducesMotion: reducesMotion)
    defer { page.close() }

    page.clickTitle()
    try await page.settle()
    let roomBelow = page.offset + Page.size.height - page.end
    #expect(roomBelow >= 0 && roomBelow < 20)
  }

  @Test
  func `the title of a part taller than the window stays in sight`() async throws {
    let page = try await Page()
    defer { page.close() }
    page.model.height = 2000

    page.clickTitle()
    try await page.settle()
    #expect(page.offset > page.model.above - 20 && page.offset <= page.model.above)
  }

  @Test
  func `one that opens in sight leaves the page where it is`() async throws {
    let page = try await Page()
    defer { page.close() }
    page.model.above = 100
    try await page.wait { page.end < 200 }

    page.clickTitle()
    try await page.settle()
    #expect(page.offset == 0)
  }

  @Test
  func `scrolled while it opens, the page stays where the hand put it`() async throws {
    let page = try await Page()
    defer { page.close() }
    page.model.height = 2000
    page.clickTitle()
    try await page.wait { page.offset > 0 }

    page.turnWheel(to: 0)
    try await page.settle()
    #expect(page.offset == 0)
  }

  @Test
  func `opened by something else, it leaves the page alone`() async throws {
    let page = try await Page()
    defer { page.close() }

    page.model.isExpanded = true
    try await page.settle()
    #expect(page.offset == 0)
  }
}

@Observable
private final class PartModel {
  static let below: CGFloat = 1000

  var isExpanded = false
  var above: CGFloat = 500
  var height: CGFloat = 200
}

private struct PartOfPage: View {
  @Bindable var model: PartModel

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        Color.clear.frame(height: model.above)
        SettingsDisclosure("Advanced", isExpanded: $model.isExpanded) {
          Color.clear.frame(height: model.height)
        }
        Color.clear.frame(height: PartModel.below)
      }
    }
  }
}

@MainActor
private final class Page {
  static let size: CGSize = .init(width: 400, height: 600)

  let model: PartModel = .init()
  private let window: NSWindow
  private let scrollView: NSScrollView

  init(reducesMotion: Bool = false) async throws {
    window = NSWindow(
      contentRect: NSRect(origin: CGPoint(x: -4000, y: -4000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let root = NSHostingView(
      rootView: PartOfPage(model: model).environment(\._accessibilityReduceMotion, reducesMotion)
    )
    window.contentView = root
    window.orderFrontRegardless()
    root.layoutSubtreeIfNeeded()
    scrollView = try #require(Self.views(in: root).lazy.compactMap { $0 as? NSScrollView }.first)
    try await wait { self.end > 500 }
  }

  func close() {
    window.close()
  }

  var offset: CGFloat {
    scrollView.contentView.bounds.minY
  }

  var end: CGFloat {
    (scrollView.documentView?.frame.height ?? 0) - PartModel.below
  }

  func clickTitle() {
    let place = NSPoint(x: 90, y: Self.size.height - (model.above + 8 - offset))
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = NSEvent.mouseEvent(
        with: type,
        location: place,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1,
      )
      event.map(window.sendEvent)
    }
  }

  func turnWheel(to offset: CGFloat) {
    scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
    scrollView.reflectScrolledClipView(scrollView.contentView)
    NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scrollView)
  }

  func settle(sourceLocation: SourceLocation = #_sourceLocation) async throws {
    try await wait(sourceLocation: sourceLocation) { self.end >= self.model.above + self.model.height }
    var last = CGPoint.zero
    var still = 0
    try await wait(sourceLocation: sourceLocation) {
      let now = CGPoint(x: self.end, y: self.offset)
      still = now == last ? still + 1 : 0
      last = now
      return still == 15
    }
  }

  func wait(sourceLocation: SourceLocation = #_sourceLocation, until isDone: () -> Bool) async throws {
    for _ in 0 ..< 500 {
      if isDone() {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("not there after ten seconds", sourceLocation: sourceLocation)
  }

  private static func views(in view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { views(in: $0) }
  }
}
