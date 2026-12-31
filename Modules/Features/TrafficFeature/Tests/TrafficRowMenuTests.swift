import AppKit
import ComposableArchitecture
import CustomDump
import Foundation
import LensFoundation
import ProxyControlClient
import RulesClient
import SwiftUI
import Testing
import ToastUI
import TransactionDetailUI
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct TrafficRowMenuTests {
  @Test
  func `a color goes to the ones that don't have it`() throws {
    let requests = try [request(nil), request(.red), request(.blue)]

    expectNoDifference(TrafficHighlight.changes(requests, to: .red).map(\.id), [requests[0].id, requests[2].id])
  }

  @Test
  func `the color all of them have comes off all of them`() throws {
    let requests = try [request(.red), request(.red)]

    expectNoDifference(TrafficHighlight.changes(requests, to: .red).map(\.id), requests.map(\.id))
  }

  @Test
  func `Remove Highlight reaches the ones with a color`() throws {
    let requests = try [request(nil), request(.red), request(.blue)]

    expectNoDifference(TrafficHighlight.changes(requests, to: nil).map(\.id), [requests[1].id, requests[2].id])
    expectNoDifference(TrafficHighlight.changes([requests[0]], to: nil).map(\.id), [])
  }

  @Test
  func `Show Only stays within the page`() throws {
    let request = try request(from: "127.0.0.1", app: shop)
    expectNoDifference(
      TrafficPage(device: .thisMac, app: shop.id).narrowed(toHostOf: request),
      TrafficPage(host: "api.example.com", device: .thisMac, app: shop.id),
    )
    expectNoDifference(
      TrafficPage(host: "api.example.com").narrowed(toSenderOf: request),
      TrafficPage(host: "api.example.com", device: .thisMac, app: shop.id),
    )
  }

  @Test
  func `the sender is one of this Mac's apps, or else the device`() throws {
    let all = TrafficPage.wholeCapture
    try expectNoDifference(
      all.narrowed(toSenderOf: request(from: "127.0.0.1")),
      TrafficPage(device: .thisMac),
    )
    try expectNoDifference(
      all.narrowed(toSenderOf: request(from: "192.168.0.12")),
      TrafficPage(device: .device("192.168.0.12")),
    )
    try expectNoDifference(all.narrowed(toSenderOf: request(from: nil)), TrafficPage(device: .unknown))
    let page = TrafficPage(device: .thisMac)
    #expect(try page.narrowed(toSenderOf: request(from: "127.0.0.1")) == page)
  }

  @Test
  func `a host is muted for its own page, however it is spelled`() {
    let muted: Set = ["api.example.com"]
    func links(on page: TrafficPage) -> TrafficPageLinks {
      TrafficPageLinks(page: page, mutedHosts: muted, open: { _, _ in }, toggleMute: { _ in })
    }
    #expect(links(on: TrafficPage(host: "API.example.com")).isMuted("API.example.com"))
    #expect(!links(on: TrafficPage(host: "www.example.com")).isMuted("www.example.com"))
    #expect(!links(on: .wholeCapture).isMuted("api.example.com"))
  }

  @Test
  func `Create Rule keeps its submenu while the pointer is on it`() async throws {
    let request = try request(from: nil)
    let opened = try await OpenMenu {
      TransactionRuleMenu(transaction: request, access: .personal, spaceId: UUID(), draft: .constant(nil))
    }
    defer { opened.close() }
    let menu = opened.menu
    let item = try #require(menu.items.first { $0.title == "Create Rule" })
    #expect(item.submenu?.items.count == 3)

    menu.delegate?.menu?(menu, willHighlight: item)
    for _ in 0 ..< 10 {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(menu.items.first { $0.title == "Create Rule" } === item)
  }

  @Test(arguments: [
    (isInSpace: true, isLive: true, title: "Edit Map Local Rule…"),
    (isInSpace: false, isLive: true, title: "Map Local…"),
    (isInSpace: true, isLive: false, title: "Map Local…"),
  ])
  func `Create Rule offers the Map Local rule that answered the request, in the place of a new one`(
    isInSpace: Bool,
    isLive: Bool,
    title: String,
  ) async throws {
    let request = try request(from: nil)
    request.statusCode = 200
    let mock = MapLocalRule(replaying: request)
    request.appliedRules = [AppliedRule(ruleID: mock.id, ruleName: mock.name, kind: .mapLocal, phase: .response)]
    let space = UUID()
    var rules = RulesClient()
    rules.mapLocalRule = { id, spaceId in isInSpace && id == mock.id && spaceId == space ? mock : nil }
    let origin = DuplicateCallContext(isLive: isLive, call: { _ in nil }, nPlusOne: { _ in [] })

    let opened = try await OpenMenu {
      TransactionRuleMenu(transaction: request, access: .personal, spaceId: space, draft: .constant(nil))
        .environment(\.ruleEditorRules, rules)
        .environment(\.duplicateCallContext, origin)
    }
    defer { opened.close() }

    let item = try #require(opened.menu.items.first { $0.title == "Create Rule" })
    expectNoDifference(item.submenu?.items.map(\.title), [title, "Rewrite…", "Breakpoint…"])
  }

  @Test
  func `one request's menu goes from looking to sending, marking and deleting, without icons`() async throws {
    let page = Page()
    let request = try request(from: nil)
    let opened = try await OpenMenu { page.menu(for: [request]) }
    defer { opened.close() }

    expectNoDifference(opened.menu.items.map(\.title), [
      "Preview",
      "",
      "Copy URL",
      "Copy Method and Path",
      "Copy Method and Path with :id",
      "Copy as cURL",
      "Copy as",
      "",
      "Repeat Request",
      "Edit and Repeat…",
      "Open in Collections",
      "Save to Collection",
      "New Collection from Selection",
      "",
      "Create Rule",
      "Highlight",
      "Start Marker Here",
      "",
      "Show Only api.example.com",
      "Mute api.example.com",
      "",
      "Why This Rule?",
      "Debug Snapshot…",
      "",
      "Delete",
    ])
    let all = opened.menu.items.flatMap { [$0] + ($0.submenu?.items ?? []) }
    expectNoDifference(all.filter { $0.image != nil }.map(\.title), [])
  }

  @Test
  func `Preview opens Peek on the request`() async throws {
    let page = Page()
    let request = try request(from: nil)
    let opened = try await OpenMenu { page.menu(for: [request]) }
    defer { opened.close() }

    opened.menu.performActionForItem(at: 0)
    for _ in 0 ..< 100 where page.peek.item == nil {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(page.peek.item?.transaction === request)
    #expect(page.peek.item?.point == nil)
  }

  @Test
  func `what is about one request is off for several`() async throws {
    let page = Page()
    let requests = try (0 ..< 3).map { _ in try request(from: nil) }
    let opened = try await OpenMenu { page.menu(for: requests) }
    defer { opened.close() }

    let items = opened.menu.items.filter { !$0.isSeparatorItem }
    expectNoDifference(items.filter { !$0.isEnabled }.map(\.title), [
      "Preview",
      "Repeat Request",
      "Edit and Repeat…",
      "Open in Collections",
      "Save to Collection",
      "Create Rule",
      "Start Marker Here",
      "Why This Rule?",
      "Debug Snapshot…",
    ])
    #expect(items.last?.title == "Delete 3 Requests")
  }

  @Test
  func `Repeat names the proxy it starts first, and is off while it starts or one is on its way`() async throws {
    let request = try request(from: nil)
    for (proxy, isRepeating, title, isOn) in [
      (ProxyStatus.running, false, "Repeat Request", true),
      (ProxyStatus.running, true, "Repeat Request", false),
      (ProxyStatus.stopped, false, "Start Proxy and Repeat", true),
      (ProxyStatus.starting, false, "Start Proxy and Repeat", false),
    ] {
      let page = Page(proxy: proxy) { $0.isRepeating = isRepeating }
      let opened = try await OpenMenu { page.menu(for: [request]) }
      defer { opened.close() }

      let titles = opened.menu.items.map(\.title)
      let place = try #require(titles.firstIndex(of: "Edit and Repeat…"))
      let item = opened.menu.items[place - 1]
      expectNoDifference(item.title, title)
      #expect(item.isEnabled == isOn)
      #expect(opened.menu.items[place].isEnabled)
    }
  }

  @Test
  func `a WebSocket can only be saved`() async throws {
    let socket = try request(from: nil)
    socket.isWebSocket = true
    let page = Page()
    let opened = try await OpenMenu { page.menu(for: [socket]) }
    defer { opened.close() }

    expectNoDifference(opened.offItems(among: Self.sendingItems), [
      "Repeat Request",
      "Edit and Repeat…",
      "Open in Collections",
    ])
  }

  @Test
  func `a tunnel Lens didn't read can't be sent again either`() async throws {
    let tunnel = try request(from: nil, method: "CONNECT")
    #expect(!tunnel.canBeRepeated)
    let page = Page()
    let opened = try await OpenMenu { page.menu(for: [tunnel]) }
    defer { opened.close() }

    expectNoDifference(opened.offItems(among: Self.sendingItems), [
      "Repeat Request",
      "Edit and Repeat…",
      "Open in Collections",
    ])
  }

  @Test
  func `a Space that can only be read keeps what saves nothing in it`() async throws {
    let page = Page { $0.access = .viewer }
    let request = try request(from: nil)
    let opened = try await OpenMenu { page.menu(for: [request]) }
    defer { opened.close() }

    let items = opened.menu.items.filter { Self.sendingItems.contains($0.title) }
    expectNoDifference(items.map(\.title), ["Repeat Request", "Edit and Repeat…", "Open in Collections"])
    expectNoDifference(items.map(\.isEnabled), [true, true, true])
  }

  @Test(arguments: [
    (item: "Repeat Request", action: "repeat"),
    (item: "Edit and Repeat…", action: "edit"),
    (item: "Open in Collections", action: "open"),
    (item: "Save to Collection", action: "save"),
  ])
  func `a session's row reads its body before anything is done with it`(item: String, action: String) async throws {
    let page = Page()
    let row = try request(from: nil)
    let opened = try await OpenMenu {
      page.sessionMenu(for: [row]) { rows, next in
        rows[0].requestBody = Data("order".utf8)
        next(rows)
      }
    }
    defer { opened.close() }
    expectNoDifference(opened.menu.items.map(\.title), [
      "Repeat Request",
      "Edit and Repeat…",
      "Open in Collections",
      "Save to Collection",
    ])

    let place = try #require(opened.menu.items.firstIndex { $0.title == item })
    opened.menu.performActionForItem(at: place)
    for _ in 0 ..< 100 where page.done.value.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    expectNoDifference(page.done.value, [Page.Done(action: action, body: "order")])
  }

  @Test
  func `a session's row whose body can't be read does nothing`() async throws {
    let page = Page()
    let row = try request(from: nil)
    let asked = LockIsolated(0)
    let opened = try await OpenMenu {
      page.sessionMenu(for: [row]) { _, _ in asked.withValue { $0 += 1 } }
    }
    defer { opened.close() }

    opened.menu.performActionForItem(at: 0)
    for _ in 0 ..< 100 where asked.value == 0 {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(asked.value == 1)
    #expect(page.done.value.isEmpty)
  }

  @Test
  func `a request that lost its body isn't opened in Collections without it`() throws {
    let page = Page()
    let request = try request(from: nil)
    request.hasRequestBody = true

    openInCollections(request, space: UUID(), store: page.store)
    #expect(page.done.value.isEmpty)
    request.requestBody = Data("order".utf8)
    openInCollections(request, space: UUID(), store: page.store)
    expectNoDifference(page.done.value, [Page.Done(action: "open", body: "order")])
  }

  private static let sendingItems: Set = [
    "Repeat Request",
    "Edit and Repeat…",
    "Open in Collections",
    "Save to Collection",
    "New Collection from Selection",
  ]

  private let shop: TrafficClientApp = .init(
    name: "Shop",
    bundleIdentifier: "com.example.shop",
    path: "/Applications/Shop.app",
  )

  private func request(_ color: HighlightColor?) throws -> HttpTransaction {
    let request = try request(from: nil)
    request.highlightColor = color
    return request
  }

  private func request(
    from address: String?,
    app: TrafficClientApp? = nil,
    method: String = "GET",
  ) throws -> HttpTransaction {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: #require(URL(string: "https://api.example.com/a")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: address,
    )
    transaction.clientApp = app
    return transaction
  }
}

@MainActor
private final class Page {
  struct Done: Equatable {
    let action: String
    let body: String?

    init(action: String, body: String?) {
      self.action = action
      self.body = body
    }

    init?(_ action: TrafficFeature.Action) {
      switch action {
      case let .repeatButtonTapped(request, from: .session):
        self.init("repeat", request)
      case let .editAndRepeatButtonTapped(request):
        self.init("edit", request)
      case let .delegate(.openInCollections(request, _)):
        self.init("open", request)
      case let .saveRequestButtonTapped(request):
        self.init("save", request)
      default:
        return nil
      }
    }

    private init(_ action: String, _ request: RepeatableRequest) {
      self.init(action: action, body: request.body.map { String(decoding: $0, as: UTF8.self) })
    }
  }

  let done: LockIsolated<[Done]> = .init([])
  let peek: TrafficPeek = .init()
  let store: StoreOf<TrafficFeature>
  private let tools: TrafficTools = .init()
  private let undo: TrafficUndo

  init(proxy: ProxyStatus = .running, _ change: (inout TrafficFeature.State) -> Void = { _ in }) {
    @Shared(.proxyStatus) var proxyStatus
    $proxyStatus.withLock { $0 = proxy }
    var state = TrafficFeature.State()
    change(&state)
    store = Store(initialState: state) { [done] in
      Reduce<TrafficFeature.State, TrafficFeature.Action> { _, action in
        if let item = Done(action) {
          done.withValue { $0.append(item) }
        }
        return .none
      }
    }
    let capture = TrafficStore()
    undo = TrafficUndo(capture: capture, store: store, core: TrafficUndo.Core(capture), toasts: ToastCenter())
  }

  func menu(for requests: [HttpTransaction]) -> some View {
    TrafficRowMenu(
      transaction: requests[0],
      targets: requests,
      sender: nil,
      links: TrafficPageLinks(page: .wholeCapture, mutedHosts: [], open: { _, _ in }, toggleMute: { _ in }),
      store: store,
      selection: TrafficListSelection(),
      ruleDraft: .constant(nil),
    )
    .environment(peek)
    .environment(tools)
    .environment(undo)
  }

  func sessionMenu(
    for requests: [HttpTransaction],
    withBodies: @escaping TransactionCopyItems.BodyLoading,
  ) -> some View {
    TransactionSendingItems(requests, store: store, origin: { .session }, withBodies: withBodies)
  }
}

@MainActor
private final class OpenMenu {
  let menu: NSMenu
  private let window: NSWindow

  init(@ViewBuilder _ content: () -> some View) async throws {
    _ = NSApplication.shared
    let items = content()
    let host = NSHostingView(rootView: Color.white.frame(width: 200, height: 40).contextMenu { items })
    let window = NSWindow(
      contentRect: CGRect(x: -20000, y: -30000, width: 200, height: 40),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    self.window = window
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    let place = NSPoint(x: 100, y: 20)
    let click = try #require(NSEvent.mouseEvent(
      with: .rightMouseDown,
      location: place,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
    menu = try #require(host.hitTest(place)?.menu(for: click))
    let made = menu.items
    menu.delegate?.menuNeedsUpdate?(menu)
    menu.delegate?.menuWillOpen?(menu)
    for _ in 0 ..< 100 where menu.items.first === made.first {
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func offItems(among titles: Set<String>) -> [String] {
    menu.items.filter { titles.contains($0.title) && !$0.isEnabled }.map(\.title)
  }

  func close() {
    window.close()
  }
}
