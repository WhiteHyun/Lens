import AppKit
import ComposableArchitecture
import SidebarUI
import SwiftUI
import Testing
@testable import Lens

struct SidebarWidthTests {
  @Test
  func `the sidebar takes half the window at most, and leaves the page its room`() {
    #expect(SidebarWidth.limit(window: 1400, page: 604) == 480)
    #expect(SidebarWidth.limit(window: 940, page: 400) == 470)
    #expect(SidebarWidth.limit(window: 900, page: 604) == 296)
  }

  @Test
  func `a window with no room to spare still gets the narrowest sidebar`() {
    #expect(SidebarWidth.limit(window: 700, page: 604) == SidebarWidth.minimum)
    #expect(SidebarWidth.fitted(400, limit: 100) == SidebarWidth.minimum)
  }

  @Test
  func `a drag stops at both ends, and closes the sidebar past half the minimum`() {
    #expect(SidebarWidth.dragged(from: 256, by: 40, limit: 400) == 296)
    #expect(SidebarWidth.dragged(from: 256, by: 400, limit: 400) == 400)
    #expect(SidebarWidth.dragged(from: 256, by: -100, limit: 400) == SidebarWidth.minimum)
    #expect(SidebarWidth.dragged(from: 256, by: -256 + SidebarWidth.minimum / 2, limit: 400) == SidebarWidth.minimum)
    #expect(SidebarWidth.dragged(from: 256, by: -257 + SidebarWidth.minimum / 2, limit: 400) == nil)
  }
}

@MainActor
struct SidebarEdgePullTests {
  @Test
  func `the window comes along less and less, and never far`() {
    #expect(SidebarEdgePull.offset(past: -40) == 0)
    #expect(SidebarEdgePull.offset(past: 0) == 0)
    #expect(SidebarEdgePull.offset(past: 10) == 5)
    #expect(SidebarEdgePull.offset(past: 100) == 35)
    #expect(SidebarEdgePull.offset(past: 1000) == 81)
    #expect(SidebarEdgePull.offset(past: 100_000) == 95)
  }

  @Test
  func `the window goes back to where it was when the drag ends`() async throws {
    let (window, start) = try window(fromRightEdge: 200)
    defer { window.close() }
    let pull = SidebarEdgePull()

    pull.dragBegan(in: window)
    pull.dragged(past: 100)
    #expect(window.frame.origin == CGPoint(x: start.x + 35, y: start.y))
    pull.dragged(past: -10)
    #expect(window.frame.origin == start)

    pull.dragged(past: 100)
    pull.dragEnded(reduceMotion: false)
    for _ in 0 ..< 100 where window.frame.origin != start {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(window.frame.origin == start)
  }

  @Test
  func `a drag that begins while the window goes back starts from where it goes`() throws {
    let (window, start) = try window(fromRightEdge: 200)
    defer { window.close() }
    let pull = SidebarEdgePull()

    pull.dragBegan(in: window)
    pull.dragged(past: 1000)
    pull.dragEnded(reduceMotion: false)
    pull.dragBegan(in: window)
    #expect(window.frame.origin == start)
    pull.dragged(past: 10)
    #expect(window.frame.origin == CGPoint(x: start.x + 5, y: start.y))

    pull.dragEnded(reduceMotion: true)
    #expect(window.frame.origin == start)
  }

  @Test
  func `a window at the screen's edge stays where it is`() throws {
    let (window, start) = try window(fromRightEdge: 0)
    defer { window.close() }
    let pull = SidebarEdgePull()

    pull.dragBegan(in: window)
    pull.dragged(past: 100)
    #expect(window.frame.origin == start)
  }

  private func window(fromRightEdge distance: CGFloat) throws -> (NSWindow, CGPoint) {
    let screen = try #require(NSScreen.main).visibleFrame
    let window = NSWindow(
      contentRect: CGRect(x: screen.maxX - distance - 300, y: screen.minY + 20, width: 300, height: 200),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.orderBack(nil)
    return (window, window.frame.origin)
  }
}

@MainActor
struct SidebarLayoutTests {
  private let defaults: UserDefaults

  init() throws {
    let suite = "SidebarLayoutTests"
    defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
  }

  @Test
  func `the width a drag ends at is there at the next launch`() {
    let layout = SidebarLayout(defaults: defaults)
    #expect(layout.width == SidebarWidth.standard)

    layout.resize(to: 300)
    #expect(SidebarLayout(defaults: defaults).width == SidebarWidth.standard)

    layout.keepWidth()
    #expect(SidebarLayout(defaults: defaults).width == 300)
  }

  @Test
  func `a small window narrows the sidebar, and a larger one gives the width back`() {
    let layout = SidebarLayout(defaults: defaults)
    layout.resize(to: 400)
    layout.pageMinimum = 604

    layout.windowSize = CGSize(width: 900, height: 700)
    #expect(layout.width == 296)

    layout.windowSize = CGSize(width: 1400, height: 700)
    #expect(layout.width == 400)

    layout.pageMinimum = 1050
    #expect(layout.width == 350)
  }
}

struct SidebarSelectionPlaceTests {
  @Test
  func `a row is away only once none of it shows`() {
    #expect(SidebarSelectionPlace(rowHeight: 38, viewport: -100 ... 200) == .visible)
    #expect(SidebarSelectionPlace(rowHeight: 38, viewport: 37 ... 337) == .visible)
    #expect(SidebarSelectionPlace(rowHeight: 38, viewport: 38 ... 338) == .above)
    #expect(SidebarSelectionPlace(rowHeight: 38, viewport: -299 ... 1) == .visible)
    #expect(SidebarSelectionPlace(rowHeight: 38, viewport: -300 ... 0) == .below)
  }
}

@MainActor
struct SidebarSelectionPageTests {
  @Observable
  final class Pages {
    var active = 1
    var place: SidebarSelectionPlace?
  }

  private struct Track: View {
    let pages: Pages

    var body: some View {
      HStack(spacing: 0) {
        ForEach([1, 2], id: \.self) { page in
          Group {
            if page == pages.active {
              ScrollView {
                VStack(spacing: 0) {
                  ForEach(0 ..< 30, id: \.self) { row in
                    Color.clear.frame(height: 38).sidebarSelection(row == 25)
                  }
                }
              }
              .overlayPreferenceValue(SidebarSelectionPlaceKey.self) { place in
                Color.clear.onChange(of: place, initial: true) { pages.place = place }
              }
            } else {
              Color.clear
            }
          }
          .frame(width: 256)
        }
      }
    }
  }

  @Test
  func `the page that leaves doesn't take the selected row's place along`() async throws {
    let pages = Pages()
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 512, height: 300),
      styleMask: [.titled],
      backing: .buffered,
      defer: true,
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = NSHostingView(rootView: Track(pages: pages))
    for page in [1, 2, 1] {
      pages.active = page
      pages.place = nil
      for _ in 0 ..< 5 {
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(pages.place == .below)
    }
  }
}

@MainActor
struct SidebarRevealTests {
  private let clock: TestClock<Duration> = .init()
  private let reveal: SidebarReveal
  private let window: CGSize = .init(width: 1000, height: 700)

  init() {
    reveal = SidebarReveal(clock: clock)
    point(at: 1)
  }

  private func point(at x: CGFloat, y: CGFloat = 300) {
    reveal.pointer = { [window] in (CGPoint(x: x, y: y), window) }
  }

  @Test
  func `resting at the edge shows the sidebar, and leaving it hides it`() async {
    reveal.pointerEnteredEdge()
    #expect(!reveal.isShown)
    await clock.advance(by: SidebarReveal.delay)
    #expect(reveal.isShown)

    point(at: SidebarWidth.standard + SidebarReveal.slack)
    await clock.advance(by: SidebarReveal.interval)
    #expect(reveal.isShown)

    point(at: SidebarWidth.standard + SidebarReveal.slack + 1)
    await clock.advance(by: SidebarReveal.interval)
    #expect(!reveal.isShown)
  }

  @Test
  func `passing the edge on the way elsewhere shows nothing`() async {
    reveal.pointerEnteredEdge()
    point(at: 60)
    await clock.advance(by: SidebarReveal.delay)
    #expect(!reveal.isShown)
  }

  @Test
  func `overshooting the edge a little still counts`() async {
    point(at: -8)
    reveal.pointerEnteredEdge()
    await clock.advance(by: SidebarReveal.delay)
    #expect(reveal.isShown)
  }

  @Test
  func `a menu or a drag from the sidebar holds it open`() async {
    reveal.pointerEnteredEdge()
    await clock.advance(by: SidebarReveal.delay)

    reveal.isHeld = { true }
    point(at: 800)
    await clock.advance(by: SidebarReveal.interval * 5)
    #expect(reveal.isShown)

    reveal.isHeld = { false }
    await clock.advance(by: SidebarReveal.interval)
    #expect(reveal.isShown)
    await clock.advance(by: SidebarReveal.interval)
    #expect(!reveal.isShown)
  }

  @Test
  func `closed with the pointer at the edge, the sidebar waits for it to leave`() async {
    reveal.sidebarToggled()

    reveal.pointerEnteredEdge()
    await clock.advance(by: SidebarReveal.delay)
    #expect(!reveal.isShown)

    reveal.pointerLeftEdge()
    reveal.pointerEnteredEdge()
    await clock.advance(by: SidebarReveal.delay)
    #expect(reveal.isShown)
  }

  @Test(arguments: [SidebarEdgeSensor.width + 1, -1])
  func `closed with the pointer just beside the edge, the sidebar comes at the next visit`(pointer: CGFloat) async {
    point(at: pointer)
    reveal.sidebarToggled()

    point(at: 1)
    reveal.pointerEnteredEdge()
    await clock.advance(by: SidebarReveal.delay)
    #expect(reveal.isShown)
  }

  @Test
  func `opening the sidebar for good ends the reveal`() async {
    reveal.pointerEnteredEdge()
    await clock.advance(by: SidebarReveal.delay)
    #expect(reveal.isShown)

    point(at: 105)
    reveal.sidebarToggled()
    #expect(!reveal.isShown)
    await clock.advance(by: SidebarReveal.interval * 3)
    #expect(!reveal.isShown)
  }

  @Test
  func `typing in the sidebar holds it open, and typing in the page doesn't`() throws {
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 900, height: 400),
      styleMask: [.titled],
      backing: .buffered,
      defer: true,
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let content = try #require(window.contentView)
    let covered = NSTextField(frame: CGRect(x: 20, y: 300, width: 160, height: 22))
    let beside = NSTextField(frame: CGRect(x: 500, y: 300, width: 160, height: 22))
    let sidebar = NSView(frame: CGRect(x: 0, y: 0, width: SidebarWidth.standard, height: 400))
    let search = NSTextField(frame: CGRect(x: 20, y: 300, width: 160, height: 22))
    content.addSubview(covered)
    content.addSubview(beside)
    content.addSubview(sidebar)
    sidebar.addSubview(search)
    let layout = try SidebarLayout(defaults: #require(UserDefaults(suiteName: "SidebarRevealTests")))
    reveal.follow(window, layout: layout)

    #expect(!reveal.isHeld())
    for (field, holds) in [(covered, false), (search, true), (beside, false)] {
      #expect(window.makeFirstResponder(field))
      #expect(reveal.isHeld() == holds)
      reveal.willHide()
      #expect((window.firstResponder is NSTextView) == !holds)
    }
  }
}
