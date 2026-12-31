import AppKit
import ComposableArchitecture
import Foundation
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RequestTabStripTests {
  @Test
  func `a tab is chosen as it is pressed, before it is let go`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    try host.press(at: host.title(2))
    expectNoDifference(host.model.performed, [.init(.select, UUID(2))])
    try host.release(at: host.title(2))
    #expect(host.model.performed.count == 1)
  }

  @Test
  func `an x closes its tab where it is let go, without choosing it`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    try host.press(at: host.mark(2))
    #expect(host.model.performed.isEmpty)
    try host.drag(to: host.title(2))
    try host.release(at: host.title(2))
    #expect(host.model.performed.isEmpty)

    try host.press(at: host.mark(2))
    try host.release(at: host.mark(2))
    expectNoDifference(host.model.performed, [.init(.close, UUID(2))])
    #expect(host.model.selection == UUID(1))
  }

  @Test
  func `three tabs close one after another under a pointer that doesn't move`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health", "Delete customer", "Ping")
    let mark = host.mark(2)
    for id in [2, 3, 4] {
      try host.press(at: mark, clickCount: id - 1)
      try host.release(at: mark, clickCount: id - 1)
      #expect(host.model.performed.last == .init(.close, UUID(id)))
      try await Host.wait { !host.shows(UUID(id)) }
    }
    #expect(host.model.tabs.map(\.id) == [1, 5].map { UUID($0) })
    #expect(host.model.performed.count == 3)
    #expect(host.model.selection == UUID(1))
  }

  @Test
  func `a tab that comes back while it is still closing is whole again`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    let last = try #require(host.model.layout.place(of: UUID(2))?.x) ..< host.model.layout.length
    let before = try host.picture(of: last)
    let closed = host.model.tabs.remove(at: 1)
    try await Host.wait { (try? host.picture(of: last)) != before }
    host.model.tabs.insert(closed, at: 1)
    try await Host.wait { (try? host.picture(of: last)) == before }
    #expect(try host.picture(of: last) == before)
  }

  @Test
  func `the strip waits a moment for a pointer that slipped off it`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health", "Delete customer")
    let mark = host.mark(2)
    try host.press(at: mark)
    try host.release(at: mark)
    try await Host.wait { host.spot(at: mark)?.id == UUID(3) }
    let held = host.spot(at: mark)
    expectNoDifference(held, .init(id: UUID(3), part: .mark))

    host.pressView.pointerMoved(nil)
    host.update()
    host.pressView.pointerMoved(mark.x + RequestTabLayout.washOutset)
    try await host.settle()
    expectNoDifference(host.spot(at: mark), held)

    let left = ContinuousClock.now
    host.pressView.pointerMoved(nil)
    try await Host.wait { host.spot(at: mark) != held }
    #expect(host.spot(at: mark)?.id == UUID(4))
    #expect(ContinuousClock.now - left >= .seconds(0.3))
  }

  @Test
  func `a double click renames the tab it began on`() async throws {
    let host = try await Host("List accounts", "Create checkout")
    try host.press(at: host.title(1))
    try host.release(at: host.title(1))
    try host.press(at: host.title(1), clickCount: 2)
    expectNoDifference(host.model.performed, [.init(.select, UUID(1)), .init(.rename, UUID(1))])
    try host.press(at: host.title(2))
    try host.press(at: host.mark(2), clickCount: 2)
    try host.release(at: host.mark(2), clickCount: 2)
    #expect(host.model.performed.last == .init(.rename, UUID(2)))
  }

  @Test
  func `a middle click closes a tab from anywhere on it`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    try host.middleClick(from: host.title(2), to: host.mark(2))
    expectNoDifference(host.model.performed, [.init(.close, UUID(2))])
    try await Host.wait { !host.shows(UUID(2)) }
    try host.middleClick(from: host.title(1), to: host.title(3))
    #expect(host.model.performed.count == 1)
  }

  @Test
  func `the strip takes only presses on its tabs`() async throws {
    let host = try await Host("List accounts", "Create checkout")
    #expect(host.view(at: host.title(1), for: .leftMouseDown) === host.pressView)
    #expect(host.view(at: host.mark(1), for: .leftMouseDown) === host.pressView)
    #expect(host.view(at: host.title(1), for: .leftMouseDown, modifiers: .control) !== host.pressView)
    #expect(host.view(at: host.title(1), for: .rightMouseDown) !== host.pressView)
    #expect(host.view(at: host.title(1), for: .mouseMoved) !== host.pressView)
    #expect(host.view(at: CGPoint(x: 580, y: host.title(1).y), for: .leftMouseDown) !== host.pressView)

    host.model.renaming = UUID(1)
    try await Host.wait { host.view(at: host.point(4), for: .leftMouseDown) !== host.pressView }
    #expect(host.view(at: host.point(4), for: .leftMouseDown) !== host.pressView)
    host.model.renaming = nil

    host.model.isEnabled = false
    try await Host.wait { !host.pressView.isEnabled }
    #expect(host.view(at: host.title(1), for: .leftMouseDown) !== host.pressView)
  }

  @Test
  func `a press is on the title that is drawn there, however far the strip is scrolled`() async throws {
    let titles = [
      "List accounts",
      "Create checkout",
      "Health",
      "Delete customer",
      "Ping",
      "Get order",
      "Refund a payment",
      "Search products",
    ]
    let host = try await Host(titles, reducesMotion: true)
    for id in [2, 8, 7, 1] {
      host.model.selection = UUID(id)
      try await Host.wait { host.isPressedWhereUnderlined(UUID(id)) }
      #expect(host.isPressedWhereUnderlined(UUID(id)), "\(titles[id - 1])")
    }
  }

  @Test(arguments: CGDisplayIsAsleep(CGMainDisplayID()) == 0 ? [true, false] : [true])
  func `the strip scrolls to the tab in view, also one that was just added or came back`(reducesMotion: Bool) async throws {
    let titles = (1 ... 8).map { "A request with a name of its own \($0)" }
    let host = try await Host(titles, selected: 7, reducesMotion: reducesMotion)
    try await Host.wait { host.showsWhole(UUID(7)) }
    #expect(host.showsWhole(UUID(7)))

    host.model.add(id: UUID(9), title: "The ninth request, just made", at: 8)
    try await Host.wait { host.showsWhole(UUID(9)) }
    #expect(host.showsWhole(UUID(9)))

    host.model.selection = UUID(1)
    try await Host.wait { host.showsWhole(UUID(1)) }
    #expect(host.showsWhole(UUID(1)))
    host.model.add(id: UUID(10), title: "One that comes back to its old place", at: 7)
    try await Host.wait { host.showsWhole(UUID(10)) }
    #expect(host.showsWhole(UUID(10)))

    host.model.selection = UUID(1)
    host.model.tabs.remove(at: 7)
    try await Host.wait { host.showsWhole(UUID(1)) }
    #expect(host.showsWhole(UUID(1)))
  }

  @Test
  func `the strip follows the tab in view, but stays for the next xmark`() async throws {
    let titles = (1 ... 8).map { "A request with a name of its own \($0)" }
    let host = try await Host(titles, selected: 7, reducesMotion: true)
    try await Host.wait { host.showsWhole(UUID(7)) }
    let mark = try host.find(.mark, of: UUID(7))
    try host.press(at: mark)
    try host.release(at: mark)
    try await host.settle()
    #expect(host.model.selection == UUID(1))
    #expect(!host.shows(UUID(1)))
    expectNoDifference(host.spot(at: mark), .init(id: UUID(8), part: .mark))

    host.model.selection = UUID(3)
    try await Host.wait { host.showsWhole(UUID(3)) }
    #expect(host.showsWhole(UUID(3)))

    try host.pressView.pointerMoved(host.find(.title, of: UUID(3)).x + RequestTabLayout.washOutset)
    host.model.perform(.close, UUID(3))
    try await Host.wait { host.showsWhole(UUID(1)) }
    #expect(host.showsWhole(UUID(1)))
  }

  @Test
  func `the x pales while its request is saved, not while it is sent`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    let place = try #require(host.model.layout.place(of: UUID(2)))
    let tab = place.x ..< place.maxX
    host.pressView.pointerMoved(host.title(2).x + RequestTabLayout.washOutset)
    try await host.settle()
    let before = try host.picture(of: tab)

    host.model.tabs[1].isBusy = true
    try await host.settle()
    #expect(try host.picture(of: tab) == before)

    host.model.tabs[1].isSaving = true
    try await Host.wait { (try? host.picture(of: tab)) != before }
    #expect(try host.picture(of: tab) != before)
  }

  @Test
  func `in a window behind, a press on a title counts and one on an x doesn't`() async throws {
    let host = try await Host("List accounts", "Create checkout")
    #expect(try host.pressView.acceptsFirstMouse(for: host.event(.leftMouseDown, at: host.title(2))))
    #expect(try !host.pressView.acceptsFirstMouse(for: host.event(.leftMouseDown, at: host.mark(2))))
  }

  @Test
  func `the other tabs are drawn where they were, whichever is chosen or pointed at`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health", "Ping")
    let last = try #require(host.model.layout.place(of: UUID(3))?.x) ..< host.model.layout.length
    let before = try host.picture(of: last)

    try host.press(at: host.title(2))
    try host.release(at: host.title(2))
    try await Host.wait { host.model.selection == UUID(2) }
    try await host.settle()
    #expect(try host.picture(of: last) == before)

    host.model.tabs[1].isEdited = true
    try await host.settle()
    #expect(try host.picture(of: last) == before)
    #expect(Set(before).count > 8)
  }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RequestTabStripDragTests {
  @Test
  func `a tab dragged over another takes its place, and the strip looks as if it had always been there`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health", "Ping", selected: 2)
    try host.press(at: host.title(2))
    try host.drag(by: 9)
    #expect(host.drag.held == UUID(2))
    #expect(host.model.performed == [.init(.select, UUID(2))])
    #expect(try host.drag.x == host.place(2).x + RequestTabLayout.washOutset + 9)

    try host.drag(by: host.width(3))
    try host.release()
    expectNoDifference(host.model.performed, [.init(.select, UUID(2)), .init(.move(to: 2), UUID(2))])
    try await Host.wait { host.drag.held == nil }
    #expect(host.model.tabs.map(\.id) == [1, 3, 2, 4].map { UUID($0) })
    #expect(host.model.selection == UUID(2))
    #expect(host.spot(at: host.title(2))?.id == UUID(2))
    #expect(host.taps == 1)

    host.pressView.pointerMoved(nil)
    try await host.settle()
    let whole = 0 ..< host.model.layout.length
    let other = try await Host("List accounts", "Health", "Create checkout", "Ping", selected: 3)
    try await other.settle()
    #expect(try host.picture(of: whole) == other.picture(of: whole))
  }

  @Test
  func `the others are seen whole where they stand while they make way for it`() async throws {
    let host = try await Host(["List accounts", "Create checkout", "Health", "Ping"], selected: 1, reducesMotion: true)
    try host.press(at: host.title(1))
    try host.drag(by: host.width(2) + host.width(3))
    #expect(host.drag.offsets.count == 2)
    try await host.settle()

    let titles = ["Create checkout", "Health", "List accounts", "Ping"]
    let other = try await Host(titles, selected: 3, reducesMotion: true)
    try await other.settle()
    let passed = 0 ..< host.width(2) + host.width(3) - 16
    #expect(try host.picture(of: passed) == other.picture(of: passed))
  }

  @Test
  func `under eight points it is the press it was`() async throws {
    let host = try await Host("List accounts", "Create checkout")
    try host.press(at: host.title(2))
    try host.drag(by: -7)
    #expect(host.drag.held == nil)
    try host.release()
    try host.press(at: host.title(2), clickCount: 2)
    expectNoDifference(host.model.performed, [.init(.select, UUID(2)), .init(.rename, UUID(2))])
  }

  @Test
  func `a drag is no first click, and one back to its place moves nothing`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    try host.press(at: host.title(2))
    try host.drag(by: 30)
    try host.drag(by: 3)
    #expect(host.drag.isFollowing)
    try host.release()
    #expect(host.model.performed == [.init(.select, UUID(2))])

    try host.press(at: host.title(2), clickCount: 2)
    expectNoDifference(host.model.performed, [.init(.select, UUID(2)), .init(.select, UUID(2))])
  }

  @Test
  func `a press right after a drop is on the tab that stands there`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    try host.press(at: host.title(1))
    try host.drag(by: host.width(2))
    try host.release()
    host.update()
    #expect(host.drag.isSettling)
    try host.press(at: host.point(4))
    #expect(host.model.performed.last == .init(.select, UUID(2)))
    #expect(host.drag.held == nil)
  }

  @Test
  func `Esc puts the tab back, and no other key or button does anything`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    try host.press(at: host.title(1))
    try host.drag(by: host.width(2) + host.width(3))
    #expect(host.drag.offsets.count == 2)

    try host.key("\r", code: 36)
    host.send(.rightMouseDown)
    host.send(.otherMouseDown)
    #expect(host.window.received.isEmpty)
    #expect(host.drag.isFollowing)

    try host.key("\u{1B}", code: 53)
    #expect(host.drag.isSettling)
    expectNoDifference(host.drag.offsets, [:])
    #expect(try host.drag.x == host.place(1).x + RequestTabLayout.washOutset)
    try host.drag(by: host.width(2))
    #expect(!host.drag.isFollowing)
    try host.release()
    #expect(host.model.performed == [.init(.select, UUID(1))])
    try await Host.wait { host.drag.held == nil }
    #expect(host.drag.held == nil)

    host.send(.rightMouseDown)
    #expect(host.window.received == [.rightMouseDown])
  }

  @Test
  func `another window or app that comes to the front ends the drag`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    try host.press(at: host.title(1))
    try host.drag(by: host.width(2))
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: host.window)
    #expect(host.drag.isSettling)
    expectNoDifference(host.drag.offsets, [:])
    try host.release()
    #expect(host.model.performed == [.init(.select, UUID(1))])
  }

  @Test
  func `tabs that close, come and are renamed leave the drag where the pointer is`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health", "Ping", "Refund a payment")
    try host.press(at: host.title(4))
    try host.drag(by: -host.width(3))
    let x = host.drag.x
    host.model.tabs.remove(at: 1)
    host.model.tabs[0].title = "All of the accounts"
    host.model.add(id: UUID(9), title: "Just made", at: 4)
    try await Host.wait { host.drag.offsets.isEmpty || host.shows(UUID(9)) }
    #expect(host.drag.isFollowing)
    #expect(host.drag.x == x)
    host.model.performed = []
    try host.drag(to: host.point(0))
    try host.release()
    expectNoDifference(host.model.performed, [.init(.move(to: 0), UUID(4))])
    try await Host.wait { host.drag.held == nil }
    #expect(host.model.tabs.map(\.id) == [4, 1, 3, 5, 9].map { UUID($0) })
    #expect(host.model.selection == UUID(9))
  }

  @Test
  func `a tab that closes in the hand is let go`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    try host.press(at: host.title(2))
    try host.drag(by: 20)
    host.model.tabs.remove(at: 1)
    try await Host.wait { host.drag.held == nil }
    #expect(host.drag.held == nil)
    host.send(.rightMouseDown)
    #expect(host.window.received == [.rightMouseDown])
    try host.drag(by: 60)
    try host.release()
    #expect(host.model.performed == [.init(.select, UUID(2))])
  }

  @Test
  func `a strip that folds away or leaves its window lets go of the tab`() async throws {
    let host = try await Host("List accounts", "Create checkout", "Health")
    try host.press(at: host.title(2))
    try host.drag(by: 20)
    host.model.isEnabled = false
    try await Host.wait { host.drag.held == nil }
    #expect(host.drag.held == nil)
    try host.release()

    host.model.isEnabled = true
    try await Host.wait { host.pressView.isEnabled }
    try host.press(at: host.title(2))
    try host.drag(by: 20)
    #expect(host.drag.held == UUID(2))
    host.window.contentView = nil
    #expect(host.drag.held == nil)
  }

  @Test
  func `a tab alone in the strip stays`() async throws {
    let host = try await Host("List accounts")
    try host.press(at: host.title(1))
    try host.drag(by: 60)
    #expect(host.drag.held == nil)
  }

  @Test
  func `at its end the strip goes on under the tab, to the last place`() async throws {
    let titles = (1 ... 8).map { "A request with a name of its own \($0)" }
    let host = try await Host(titles, reducesMotion: true)
    try host.press(at: host.title(1))
    try host.drag(to: host.point(590))
    let start = host.drag.x
    #expect(host.drag.offsets.count == 2)
    host.pressView.scroll(at: 0, frames: 1)
    #expect(host.drag.scrollView?.contentView.bounds.minX == -RequestTabLayout.washOutset)

    let length = host.model.layout.length
    try await Host.wait {
      host.pressView.scroll(at: 0.3, frames: length)
      return host.drag.offsets.count == 7
    }
    #expect(host.drag.offsets.count == 7)
    #expect(host.drag.x == start)
    let edge = length + RequestTabLayout.washOutset - host.pressView.bounds.width
    #expect(host.drag.scrollView?.contentView.bounds.minX == edge)

    try host.release()
    #expect(host.model.performed.last == .init(.move(to: 7), UUID(1)))
    try await Host.wait { host.drag.held == nil && host.showsWhole(UUID(1)) }
    #expect(host.showsWhole(UUID(1)))
  }
}

@MainActor
private final class Host {
  struct Performed: Equatable {
    var command: RequestTabCommand
    var id: UUID

    init(_ command: RequestTabCommand, _ id: UUID) {
      self.command = command
      self.id = id
    }
  }

  @MainActor
  @Observable
  final class Model {
    var tabs: [RequestTabItem]
    var selection: UUID?
    var renaming: UUID?
    var isEnabled = true
    var performed: [Performed] = []

    init(tabs: [RequestTabItem], selection: UUID) {
      self.tabs = tabs
      self.selection = selection
    }

    func add(id: UUID, title: String, at index: Int) {
      tabs.insert(RequestTabItem(id: id, title: title), at: index)
      selection = id
    }

    var layout: RequestTabLayout {
      var layout = RequestTabLayout()
      layout.show(.init(tabs: tabs, selection: selection, renaming: renaming), pointer: nil)
      return layout
    }

    func perform(_ command: RequestTabCommand, _ id: UUID) {
      performed.append(Performed(command, id))
      switch command {
      case .select: selection = id

      case .close:
        tabs.removeAll { $0.id == id }
        if selection == id {
          selection = tabs.first?.id
        }

      case let .move(place):
        if let index = tabs.firstIndex(where: { $0.id == id }) {
          tabs.insert(tabs.remove(at: index), at: place)
        }

      default: break
      }
    }
  }

  struct Strip: View {
    let model: Model
    let reducesMotion: Bool

    var body: some View {
      RequestTabStrip(
        tabs: model.tabs,
        selection: model.selection,
        renaming: model.renaming,
        perform: model.perform,
      ) { tab in
        Text(verbatim: tab.title)
      }
      .disabled(!model.isEnabled)
      .environment(\._accessibilityReduceMotion, reducesMotion)
      .frame(maxHeight: .infinity, alignment: .top)
    }
  }

  final class MiddleEvent: NSEvent {
    var place: CGPoint = .zero

    override var buttonNumber: Int {
      2
    }

    override var locationInWindow: NSPoint {
      place
    }
  }

  final class Window: NSWindow {
    private(set) var received = [NSEvent.EventType]()

    override func sendEvent(_ event: NSEvent) {
      received.append(event.type)
    }
  }

  let model: Model
  let window: Window
  let pressView: RequestTabPressView
  private(set) var taps = 0
  private let content: NSView
  private var pressed: CGPoint = .zero
  private var pointer: CGPoint = .zero

  convenience init(_ titles: String..., selected: Int = 1) async throws {
    try await self.init(titles, selected: selected)
  }

  init(_ titles: [String], selected: Int = 1, reducesMotion: Bool = false) async throws {
    _ = NSApplication.shared
    let tabs = titles.enumerated().map { RequestTabItem(id: UUID($0.offset + 1), title: $0.element) }
    let model = Model(tabs: tabs, selection: UUID(selected))
    self.model = model
    window = Window(
      contentRect: NSRect(x: 0, y: 0, width: 600, height: 40),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let content = NSHostingView(rootView: Strip(model: model, reducesMotion: reducesMotion))
    self.content = content
    window.contentView = content
    window.orderFrontRegardless()
    try await Self.wait { Self.find(RequestTabPressView.self, in: content)?.spot(8) != nil }
    pressView = try #require(Self.find(RequestTabPressView.self, in: content))
    content.layoutSubtreeIfNeeded()
    pressView.drag.feedback = { [weak self] in self?.taps += 1 }
  }

  var drag: RequestTabDragController {
    pressView.drag
  }

  func place(_ id: Int) throws -> RequestTabLayout.Place {
    try #require(model.layout.place(of: UUID(id)))
  }

  func width(_ id: Int) -> CGFloat {
    model.layout.place(of: UUID(id)).map { $0.maxX - $0.x } ?? 0
  }

  isolated deinit {
    window.orderOut(nil)
  }

  func point(_ x: CGFloat) -> CGPoint {
    CGPoint(x: x, y: window.frame.height - 12)
  }

  func title(_ id: Int) -> CGPoint {
    point((model.layout.place(of: UUID(id))?.x ?? 0) + 4)
  }

  func mark(_ id: Int) -> CGPoint {
    point((model.layout.place(of: UUID(id))?.maxX ?? 0) - 10)
  }

  func find(_ part: RequestTabLayout.Spot.Part, of id: UUID) throws -> CGPoint {
    let seen = stride(from: CGFloat(0), to: pressView.bounds.width, by: 1).filter {
      pressView.spot($0) == .init(id: id, part: part)
    }
    return try point(#require(seen.dropFirst(seen.count / 2).first) - RequestTabLayout.washOutset)
  }

  func spot(at point: CGPoint) -> RequestTabLayout.Spot? {
    pressView.spot(point.x + RequestTabLayout.washOutset)
  }

  func shows(_ id: UUID) -> Bool {
    stride(from: CGFloat(0), to: window.frame.width, by: 4).contains { pressView.spot($0)?.id == id }
  }

  func showsWhole(_ id: UUID) -> Bool {
    guard let place = model.layout.place(of: id) else { return false }
    let seen = stride(from: CGFloat(0), to: pressView.bounds.width, by: 0.5).filter { pressView.spot($0)?.id == id }
    return CGFloat(seen.count) * 0.5 >= place.maxX - place.x - 1
  }

  func press(at point: CGPoint, clickCount: Int = 1) throws {
    pressed = point
    pointer = point
    try pressView.mouseDown(with: event(.leftMouseDown, at: point, clickCount: clickCount))
  }

  func drag(to point: CGPoint) throws {
    pointer = point
    try pressView.mouseDragged(with: event(.leftMouseDragged, at: point))
  }

  func release(at point: CGPoint, clickCount: Int = 1) throws {
    try pressView.mouseUp(with: event(.leftMouseUp, at: point, clickCount: clickCount))
  }

  func drag(by distance: CGFloat) throws {
    try drag(to: CGPoint(x: pressed.x + distance, y: pressed.y))
  }

  func release() throws {
    try release(at: pointer)
  }

  func send(_ type: NSEvent.EventType) {
    if let event = try? event(type, at: pointer) {
      NSApp.sendEvent(event)
    }
  }

  func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
    let event = NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: characters,
      charactersIgnoringModifiers: characters,
      isARepeat: false,
      keyCode: code,
    )
    try NSApp.sendEvent(#require(event))
  }

  func middleClick(from start: CGPoint, to end: CGPoint) throws {
    let event = MiddleEvent()
    event.place = start
    pressView.otherMouseDown(with: event)
    event.place = end
    pressView.otherMouseUp(with: event)
  }

  func view(at point: CGPoint, for type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags = []) -> NSView? {
    guard let event = try? event(type, at: point, modifiers: modifiers) else { return nil }
    NSApp.postEvent(event, atStart: true)
    _ = NSApp.nextEvent(matching: .any, until: .now + 1, inMode: .default, dequeue: true)
    return content.hitTest(point)
  }

  func isPressedWhereUnderlined(_ id: UUID) -> Bool {
    let title = stride(from: CGFloat(0), to: window.frame.width, by: 0.5).filter {
      pressView.spot($0 + RequestTabLayout.washOutset) == .init(id: id, part: .title)
    }
    guard let underline = try? underline(), let start = title.first, let end = title.last else { return false }
    return abs(start - underline.lowerBound) <= 1 && abs(end - underline.upperBound) <= 1
  }

  private func underline() throws -> ClosedRange<CGFloat>? {
    let bitmap = try bitmap()
    let scale = CGFloat(bitmap.pixelsWide) / content.bounds.width
    let row = Int((RequestTabLayout.height - 1) * scale)
    let drawn = (0 ..< bitmap.pixelsWide).filter { bitmap.colorAt(x: $0, y: row)?.alphaComponent ?? 0 > 0.5 }
    guard let first = drawn.first, let last = drawn.last else { return nil }
    return CGFloat(first) / scale ... CGFloat(last) / scale
  }

  private func bitmap() throws -> NSBitmapImageRep {
    let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
    content.cacheDisplay(in: content.bounds, to: bitmap)
    return bitmap
  }

  func picture(of range: Range<CGFloat>) throws -> [UInt32] {
    let bitmap = try bitmap()
    let scale = CGFloat(bitmap.pixelsWide) / content.bounds.width
    return (0 ..< bitmap.pixelsHigh).flatMap { y in
      (Int(range.lowerBound * scale) ..< Int(range.upperBound * scale)).map { x in
        var pixel = [0, 0, 0, 0]
        bitmap.getPixel(&pixel, atX: x, y: y)
        return pixel.reduce(0) { $0 << 8 | UInt32($1 & 0xFF) }
      }
    }
  }

  func update() {
    content.layoutSubtreeIfNeeded()
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(600))
  }

  func event(
    _ type: NSEvent.EventType,
    at point: CGPoint,
    modifiers: NSEvent.ModifierFlags = [],
    clickCount: Int = 1,
  ) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
      with: type,
      location: point,
      modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: clickCount,
      pressure: 1,
    ))
  }

  static func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 150 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  static func find<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
    (view as? View) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
  }
}
