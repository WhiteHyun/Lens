import AppKit
import ComposableArchitecture
import LensFoundation
import ProxyEngine
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
struct RequestSwitcherTests {
  @Test
  func `a tap goes to the request used before and back again, without the list`() async {
    let requests = Requests(3)
    for expected in [2, 1, 2] {
      requests.pressTab()
      await requests.clock.advance(by: .milliseconds(140))
      requests.switcher.controlReleased()
      #expect(requests.inView == UUID(expected))
      await requests.clock.advance(by: .seconds(1))
      #expect(!requests.switcher.isListShown)
    }
    expectNoDifference(requests.recent, [2, 1, 3].map { UUID($0) })
    #expect(requests.selections == 3)
  }

  @Test
  func `held, it brings up the list, and Tab goes round it`() async {
    let requests = Requests(3)
    requests.pressTab()
    await requests.clock.advance(by: .milliseconds(149))
    #expect(!requests.switcher.isListShown)
    await requests.clock.advance(by: .milliseconds(1))
    #expect(requests.switcher.isListShown)
    #expect(requests.switcher.choice == UUID(2))

    for expected in [3, 1, 2] {
      requests.pressTab()
      #expect(requests.switcher.choice == UUID(expected))
    }
    for expected in [1, 3] {
      requests.pressTab(-1)
      #expect(requests.switcher.choice == UUID(expected))
    }
    #expect(requests.inView == UUID(1))

    requests.switcher.controlReleased()
    #expect(requests.inView == UUID(3))
    #expect(!requests.switcher.isListShown)
    #expect(requests.switcher.choice == nil)
  }

  @Test
  func `Tab pressed again before the list is up goes one further`() {
    let requests = Requests(3)
    requests.pressTab()
    requests.pressTab()
    requests.switcher.controlReleased()
    #expect(requests.inView == UUID(3))
  }

  @Test
  func `the arrow keys choose as far as the list goes`() async {
    let requests = Requests(3)
    requests.switcher.arrowKeyPressed(.down)
    #expect(requests.switcher.choice == nil)

    await requests.showList()
    for (direction, expected) in [(SelectionDirection.down, 3), (.down, 3), (.up, 2), (.up, 1), (.up, 1)] {
      requests.switcher.arrowKeyPressed(direction)
      #expect(requests.switcher.choice == UUID(expected))
    }
  }

  @Test
  func `the pointer chooses once it has moved, and again after a key`() async {
    let requests = Requests(3)
    await requests.showList()
    let switcher = requests.switcher
    switcher.pointerMoved(to: CGPoint(x: 40, y: 100), over: UUID(3))
    #expect(switcher.choice == UUID(2))
    switcher.pointerMoved(to: CGPoint(x: 40, y: 103), over: UUID(3))
    #expect(switcher.choice == UUID(3))
    switcher.pointerMoved(to: CGPoint(x: 40, y: 200), over: nil)
    #expect(switcher.choice == UUID(3))

    switcher.arrowKeyPressed(.up)
    switcher.pointerMoved(to: CGPoint(x: 41, y: 200), over: UUID(3))
    #expect(switcher.choice == UUID(2))
    switcher.pointerMoved(to: CGPoint(x: 44, y: 200), over: UUID(3))
    #expect(switcher.choice == UUID(3))

    switcher.rowPressed(UUID(1))
    #expect(requests.selections == 1)
    #expect(!switcher.isListShown)
  }

  @Test
  func `a release that never came is seen when the list would come up`() async {
    let requests = Requests(3)
    requests.pressTab()
    requests.isControlDown = false
    await requests.clock.advance(by: .milliseconds(150))
    #expect(!requests.switcher.isListShown)
    #expect(requests.inView == UUID(2))
  }

  @Test
  func `a release that never came is seen while the list is up`() async {
    let requests = Requests(3)
    await requests.showList()
    requests.isControlDown = false
    await requests.clock.advance(by: .milliseconds(100))
    #expect(!requests.switcher.isListShown)
    #expect(requests.inView == UUID(2))
  }

  @Test
  func `cancelled, it goes nowhere, not even later`() async {
    let requests = Requests(3)
    requests.pressTab()
    requests.switcher.cancel()
    await requests.clock.advance(by: .seconds(1))
    requests.switcher.controlReleased()
    #expect(!requests.switcher.isListShown)
    #expect(requests.selections == 0)
  }

  @Test
  func `one open request is enough only while a folder is in view`() {
    let requests = Requests(1)
    #expect(requests.pressTab() == false)

    requests.inView = nil
    #expect(requests.pressTab() == true)
    requests.switcher.controlReleased()
    #expect(requests.inView == UUID(1))

    let none = Requests(0)
    #expect(none.pressTab() == false)
  }

  @Test
  func `a request that closes while choosing is no longer in the round`() async {
    let requests = Requests(4)
    await requests.showList()
    requests.recent.removeAll { $0 == UUID(2) }
    requests.pressTab()
    #expect(requests.switcher.choice == UUID(1))
    requests.pressTab()
    #expect(requests.switcher.choice == UUID(3))

    requests.recent = [UUID(1)]
    #expect(requests.pressTab() == false)
    #expect(!requests.switcher.isListShown)
  }

  @Test
  func `the keys for the tabs beside it go round the strip, and from a folder to the request used last`() {
    var state = openTabs(3)
    #expect(state.tab(steppedBy: 1) == UUID(1))
    #expect(state.tab(steppedBy: -1) == UUID(2))

    state.activeTabID = UUID(2)
    #expect(state.tab(steppedBy: 1) == UUID(3))
    state.activeTabID = nil
    #expect(state.tab(steppedBy: 1) == UUID(2))
    #expect(state.tab(steppedBy: -1) == UUID(2))

    var single = openTabs(1)
    #expect(single.tab(steppedBy: 1) == nil)
    single.activeTabID = nil
    #expect(single.tab(steppedBy: 1) == UUID(1))
    #expect(openTabs(0).tab(steppedBy: 1) == nil)
  }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RequestSwitchListTests {
  @Test
  func `Control and Tab reach the switcher and nothing else`() async throws {
    let host = try await SwitchHost(3)
    #expect(try host.takes(.tab))
    try host.modifiersChanged([.control, .shift])
    #expect(host.inView == UUID(3))
    try host.modifiersChanged([])
    #expect(host.inView == UUID(2))
    try await host.expectNoList()

    for modifiers in [[], .shift, .option, [.control, .option]] as [NSEvent.ModifierFlags] {
      #expect(try !host.takes(.tab, modifiers))
    }
    #expect(try !host.takes(.escape))
    #expect(try !host.takes(.down))
    #expect(host.switcher.choice == nil)
  }

  @Test
  func `while the list is up the other keys do nothing, and Esc takes it away`() async throws {
    let host = try await SwitchHost(3)
    try await host.showList()
    for (key, expected) in [(SwitchHost.Key.down, 1), (.up, 2), (.p, 3), (.n, 2), (.a, 2)] {
      #expect(try host.takes(key))
      #expect(host.switcher.choice == UUID(expected))
    }

    #expect(try host.takes(.escape))
    try host.modifiersChanged([])
    try await host.expectNoList()
    #expect(host.inView == UUID(3))

    try await host.showList()
    #expect(try !host.takes(.w, [.control, .command]))
    #expect(host.switcher.choice == nil)
  }

  @Test
  func `a click on the list goes there, one beside it is for what is there`() async throws {
    let host = try await SwitchHost(4)
    try await host.showList()
    try host.press(at: host.row(3))
    #expect(host.inView == UUID(1))
    #expect(host.pressesBeside == 0)
    try await host.expectNoList()

    try await host.showList()
    try host.press(at: CGPoint(x: 20, y: 20))
    #expect(host.pressesBeside == 1)
    #expect(host.inView == UUID(1))
    try await host.expectNoList()
  }

  @Test
  func `the row under the pointer is the one it is drawn in`() async throws {
    let host = try await SwitchHost(3)
    try await host.showList()
    let view = try #require(host.pressView)
    #expect(view.bounds.height == RequestSwitchList.inset * 2 + RequestSwitchList.rowHeight * 3 + RequestSwitchList.spacing * 2)
    try view.mouseEntered(with: host.event(.mouseMoved, at: host.row(2)))
    #expect(host.switcher.choice == UUID(2))
    for (row, expected) in [(0, 3), (1, 2), (2, 1)] {
      try view.mouseMoved(with: host.event(.mouseMoved, at: host.row(row)))
      #expect(host.switcher.choice == UUID(expected))
    }
  }

  @Test
  func `something else that has the keys keeps the switcher out`() async throws {
    let host = try await SwitchHost(3)
    host.isAvailable = false
    #expect(try !host.takes(.tab))

    host.isAvailable = true
    try await host.showList()
    host.isAvailable = false
    try host.modifiersChanged([])
    #expect(host.inView == UUID(3))
    try await host.expectNoList()

    host.isAvailable = true
    try await host.showList()
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: host.window)
    try await host.expectNoList()
    #expect(host.inView == UUID(3))

    host.window.isKey = false
    #expect(try !host.takes(.tab))
  }

  @Test
  func `a question about unsaved edits is answered first`() async throws {
    var state = openTabs(3)
    state.pendingChange = .close
    let host = try await SwitchHost(state: state)
    #expect(try !host.takes(.tab))
    #expect(host.switcher.choice == nil)
  }
}

@MainActor
private final class Requests {
  let clock: TestClock<Duration> = .init()
  let switcher: RequestSwitcher
  var recent: [UUID]
  var inView: UUID?
  var isControlDown = true
  private(set) var selections = 0

  init(_ count: Int) {
    recent = (0 ..< count).map { UUID($0 + 1) }
    inView = recent.first
    switcher = RequestSwitcher(clock: clock)
    switcher.isControlDown = { [weak self] in self?.isControlDown == true }
    switcher.recent = { [weak self] in (self?.recent ?? [], self?.inView) }
    switcher.select = { [weak self] in self?.show($0) }
  }

  private func show(_ id: UUID) {
    selections += 1
    inView = id
    recent.removeAll { $0 == id }
    recent.insert(id, at: 0)
  }

  @discardableResult
  func pressTab(_ step: Int = 1) -> Bool {
    switcher.tabKeyPressed(step)
  }

  func showList() async {
    pressTab()
    await clock.advance(by: RequestSwitcher.patience)
    #expect(switcher.isListShown)
  }
}

private func openTabs(_ count: Int) -> RequestWindowFeature.State {
  var state = RequestWindowFeature.State()
  for index in 0 ..< count {
    let id = UUID(index + 1)
    state.keepOnOpen = id
    state.showTab(RequestEditor.State(request: RepeatableRequest(
      id: id,
      source: .saved(id),
      name: "Request \(index + 1)",
      method: "GET",
      urlString: "https://api.example.com/\(index + 1)",
      headers: [],
      body: nil,
    )))
  }
  return state
}

@MainActor
private final class SwitchHost {
  enum Key: UInt16 {
    case tab = 48
    case escape = 53
    case down = 125
    case up = 126
    case n = 45
    case p = 35
    case a = 0
    case w = 13

    var characters: String {
      switch self {
      case .tab: "\t"
      case .escape: "\u{1B}"
      case .down: "\u{F701}"
      case .up: "\u{F700}"
      case .n: "\u{0E}"
      case .p: "\u{10}"
      case .a: "\u{01}"
      case .w: "\u{17}"
      }
    }
  }

  final class Window: NSWindow {
    var isKey = true

    override var isKeyWindow: Bool {
      isKey
    }
  }

  final class Page: NSView {
    var presses = 0

    override func mouseDown(with _: NSEvent) {
      presses += 1
    }

    override func rightMouseDown(with _: NSEvent) {
      presses += 1
    }
  }

  struct PageView: NSViewRepresentable {
    func makeNSView(context _: Context) -> Page {
      Page()
    }

    func updateNSView(_: Page, context _: Context) {
    }
  }

  final class Availability {
    var isOn = true
  }

  let window: Window
  private let listener: RequestSwitchListener
  private let store: StoreOf<RequestWindowFeature>
  private let content: NSView
  private let availability: Availability

  convenience init(_ count: Int) async throws {
    try await self.init(state: openTabs(count))
  }

  init(state: RequestWindowFeature.State) async throws {
    _ = NSApplication.shared
    let store = Store(initialState: state) { RequestWindowFeature(tabbed: true) }
    let availability = Availability()
    self.store = store
    self.availability = availability
    window = Window(
      contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let content = NSHostingView(rootView: PageView().requestSwitcher(store) { availability.isOn })
    self.content = content
    window.contentView = content
    window.orderFrontRegardless()
    try await Self.wait { Self.find(RequestSwitchListener.self, in: content) != nil }
    listener = try #require(Self.find(RequestSwitchListener.self, in: content))
    switcher.isControlDown = { true }
  }

  isolated deinit {
    window.orderOut(nil)
  }

  var switcher: RequestSwitcher {
    listener.switcher
  }

  var isAvailable: Bool {
    get { availability.isOn }
    set { availability.isOn = newValue }
  }

  var inView: UUID? {
    store.activeTabID
  }

  var pressView: RequestSwitchPressView? {
    Self.find(RequestSwitchPressView.self, in: content)
  }

  var pressesBeside: Int {
    Self.find(Page.self, in: content)?.presses ?? 0
  }

  func showList() async throws {
    #expect(try takes(.tab))
    try await Self.wait { pressView?.bounds.isEmpty == false }
    #expect(switcher.isListShown)
  }

  func expectNoList() async throws {
    #expect(!switcher.isListShown)
    #expect(switcher.choice == nil)
    try await Self.wait { pressView == nil }
    #expect(pressView == nil)
  }

  func row(_ index: Int) throws -> CGPoint {
    let view = try #require(pressView)
    let top = RequestSwitchList.inset + CGFloat(index) * (RequestSwitchList.rowHeight + RequestSwitchList.spacing)
    return view.convert(CGPoint(x: view.bounds.midX, y: top + RequestSwitchList.rowHeight / 2), to: nil)
  }

  func takes(_ key: Key, _ modifiers: NSEvent.ModifierFlags = .control) throws -> Bool {
    try listener.takes(event(.keyDown, characters: key.characters, code: key.rawValue, modifiers: modifiers))
  }

  func modifiersChanged(_ modifiers: NSEvent.ModifierFlags) throws {
    try NSApp.sendEvent(event(.flagsChanged, characters: "", code: 59, modifiers: modifiers))
  }

  func press(at point: CGPoint) throws {
    try NSApp.sendEvent(event(.leftMouseDown, at: point))
    try NSApp.sendEvent(event(.leftMouseUp, at: point))
  }

  func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
      with: type,
      location: point,
      modifierFlags: .control,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
  }

  private func event(
    _ type: NSEvent.EventType,
    characters: String,
    code: UInt16,
    modifiers: NSEvent.ModifierFlags,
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
      keyCode: code,
    ))
  }

  static func wait(until condition: () -> Bool) async throws {
    for _ in 0 ..< 150 where !condition() {
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  static func find<Found: NSView>(_ type: Found.Type, in view: NSView) -> Found? {
    if let found = view as? Found {
      return found
    }
    return view.subviews.lazy.compactMap { find(type, in: $0) }.first
  }
}
