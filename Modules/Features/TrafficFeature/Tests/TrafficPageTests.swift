import Foundation
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct TrafficPageTests {
  private static let phone = "192.168.0.12"
  private static let tablet = "192.168.0.31"
  private static let safari: TrafficClientApp = .init(name: "Safari", bundleIdentifier: "com.apple.Safari", path: "/Safari.app")
  private static let figma: TrafficClientApp = .init(name: "Figma", bundleIdentifier: "com.figma.Desktop", path: "/Figma.app")

  private let capture: [HttpTransaction] = [
    Self.request(0, host: "api.example.com", from: phone),
    Self.request(1, host: "cdn.example.com", from: phone),
    Self.request(2, host: "api.example.com", from: tablet),
    Self.request(3, host: "api.example.com", from: "127.0.0.1", app: safari),
    Self.request(4, host: "cdn.example.com", from: "127.0.0.1", app: safari),
    Self.request(5, host: "api.example.com", from: "127.0.0.1", app: figma),
    Self.request(6, host: "api.example.com", from: "127.0.0.1"),
    Self.request(7, host: "api.example.com", from: nil),
    Self.request(8, host: "tunnel.example.com:8443", from: phone, method: "CONNECT"),
    Self.request(9, host: "tunnel.example.com:8443", from: "127.0.0.1", method: "CONNECT"),
    Self.request(10, host: "api.example.com", from: "127.0.0.1", sentByLens: true),
  ]

  private func indexes(_ page: TrafficPage) -> [Int] {
    let ids = page.transactionIDs(in: capture)
    return capture.filter { ids.contains($0.id) }.map(\.sequenceNumber)
  }

  @Test
  func `Traffic itself holds every row`() {
    #expect(TrafficPage.wholeCapture.isWholeCapture)
    #expect(indexes(.wholeCapture) == Array(0 ... 10))
    #expect(!TrafficPage(host: "api.example.com").isWholeCapture)
    #expect(!TrafficPage(device: .thisMac).isWholeCapture)
  }

  @Test
  func `a device's page holds what that device sent, its unread connections included`() {
    #expect(indexes(TrafficPage(device: .device(Self.phone))) == [0, 1, 8])
    #expect(indexes(TrafficPage(device: .device(Self.tablet))) == [2])
    #expect(indexes(TrafficPage(device: .thisMac)) == [3, 4, 5, 6, 9])
    #expect(indexes(TrafficPage(device: .lens)) == [10])
    #expect(indexes(TrafficPage(device: .unknown)) == [7])
    #expect(indexes(TrafficPage(device: .device("10.0.0.9"))).isEmpty)
  }

  @Test
  func `a host's page holds every sender's traffic to that host`() {
    #expect(indexes(TrafficPage(host: "api.example.com")) == [0, 2, 3, 5, 6, 7, 10])
    #expect(indexes(TrafficPage(host: "cdn.example.com")) == [1, 4])
    #expect(indexes(TrafficPage(host: "tunnel.example.com:8443")) == [8, 9])
    #expect(indexes(TrafficPage(host: "tunnel.example.com")).isEmpty)
  }

  @Test
  func `a host under a device or an app holds only what that sender sent there`() {
    #expect(indexes(TrafficPage(host: "api.example.com", device: .device(Self.phone))) == [0])
    #expect(indexes(TrafficPage(host: "tunnel.example.com:8443", device: .device(Self.phone))) == [8])
    #expect(indexes(TrafficPage(device: .thisMac, app: Self.safari.id)) == [3, 4])
    #expect(indexes(TrafficPage(host: "cdn.example.com", device: .thisMac, app: Self.safari.id)) == [4])
    #expect(indexes(TrafficPage(host: "cdn.example.com", device: .thisMac, app: Self.figma.id)).isEmpty)
  }

  @Test
  func `a page holds exactly the rows its filter lists`() {
    let pages = [
      TrafficPage.wholeCapture,
      TrafficPage(host: "api.example.com"),
      TrafficPage(device: .device(Self.phone)),
      TrafficPage(device: .thisMac, app: Self.safari.id),
      TrafficPage(host: "cdn.example.com", device: .thisMac, app: Self.safari.id),
      TrafficPage(host: "tunnel.example.com:8443", device: .thisMac),
    ]
    for page in pages {
      let filter = TrafficFilter(hostFilter: page.host, clientFilter: page.device, clientAppFilter: page.app)
      #expect(indexes(page) == capture.filter(filter.matches).map(\.sequenceNumber))
    }
  }

  @Test
  func `a page counts its rows from the store's tallies`() {
    let store = TrafficStore()
    store.apply(TrafficMirrorBatch(
      version: 1,
      isFullSnapshot: true,
      rows: capture.map(TrafficRow.init),
      removedIDs: [],
      isPaused: false,
    ))
    let pages = [
      TrafficPage.wholeCapture,
      TrafficPage(host: "api.example.com"),
      TrafficPage(host: "nowhere.example.com"),
      TrafficPage(device: .device(Self.phone)),
      TrafficPage(device: .device("10.0.0.9")),
      TrafficPage(host: "api.example.com", device: .device(Self.phone)),
      TrafficPage(device: .thisMac, app: Self.safari.id),
      TrafficPage(host: "cdn.example.com", device: .thisMac, app: Self.safari.id),
      TrafficPage(host: "cdn.example.com", device: .thisMac, app: Self.figma.id),
      TrafficPage(app: Self.safari.id),
    ]
    for page in pages {
      #expect(page.transactionCount(in: store) == page.transactionIDs(in: store.transactions).count)
    }

    let phone = TrafficPage(device: .device(Self.phone))
    store.deleteTransactions(ids: phone.transactionIDs(in: store.transactions))
    #expect(phone.transactionCount(in: store) == 0)
    #expect(TrafficPage.wholeCapture.transactionCount(in: store) == 8)
    #expect(TrafficPage(host: "api.example.com").transactionCount(in: store) == 6)
    #expect(TrafficPage(host: "cdn.example.com").transactionCount(in: store) == 1)
    #expect(store.clientRoster.client(.device(Self.phone)) == nil)
  }

  @Test
  func `a page is titled with its host and who sent to it`() {
    let roster = TrafficClientRoster(capture)
    #expect(TrafficPage.wholeCapture.title() == "Traffic")
    #expect(TrafficPage(host: "api.example.com").title() == "api.example.com")
    #expect(TrafficPage(device: .thisMac).title(devices: roster) == "This Mac")
    #expect(TrafficPage(device: .device(Self.phone)).title(devices: roster) == "Device · 192.168.0.12")
    #expect(TrafficPage(device: .thisMac, app: Self.safari.id).title(devices: roster) == "Safari")
    #expect(
      TrafficPage(host: "api.example.com", device: .device(Self.phone)).title(devices: roster)
        == "api.example.com · Device"
    )
    #expect(
      TrafficPage(host: "cdn.example.com", device: .thisMac, app: Self.safari.id).title(devices: roster)
        == "cdn.example.com · Safari"
    )
    #expect(TrafficPage(device: .thisMac, app: Self.safari.id).title() == "com.apple.Safari")
  }

  @Test
  func `a simulator's page holds what ran in it`() {
    func shop(on simulator: TrafficSimulator?) -> TrafficClientApp {
      TrafficClientApp(name: "Shop", bundleIdentifier: "com.example.shop", path: "/Shop.app", simulator: simulator)
    }
    let pro = TrafficSimulator(udid: "A", name: "iPhone 17 Pro", system: "iOS 27.2")
    let duo = TrafficSimulator(udid: "B", name: "iPhone Duo", system: "iOS 27.2")
    let capture = [
      Self.request(0, host: "api.example.com", from: "127.0.0.1", app: shop(on: pro)),
      Self.request(1, host: "cdn.example.com", from: "127.0.0.1", app: shop(on: duo)),
      Self.request(2, host: "api.example.com", from: "127.0.0.1", app: shop(on: nil)),
      Self.request(
        3,
        host: "api.example.com",
        from: "127.0.0.1",
        app: TrafficClientApp(name: "curl", path: "/curl", simulator: pro),
      ),
    ]
    let store = TrafficStore()
    store.apply(TrafficMirrorBatch(
      version: 1,
      isFullSnapshot: true,
      rows: capture.map(TrafficRow.init),
      removedIDs: [],
      isPaused: false,
    ))
    func rows(_ page: TrafficPage) -> [Int] {
      let ids = page.transactionIDs(in: store.transactions)
      #expect(page.transactionCount(in: store) == ids.count)
      let filter = TrafficFilter(hostFilter: page.host, clientFilter: page.device, clientAppFilter: page.app)
      #expect(store.transactions.filter(filter.matches).map(\.id).allSatisfy(ids.contains))
      return store.transactions.filter { ids.contains($0.id) }.map(\.sequenceNumber)
    }
    #expect(rows(TrafficPage(device: .thisMac)) == [0, 1, 2, 3])
    #expect(rows(TrafficPage(device: .simulator("A"))) == [0, 3])
    #expect(rows(TrafficPage(device: .simulator("A"), app: "com.example.shop")) == [0])
    #expect(rows(TrafficPage(device: .thisMac, app: "com.example.shop")) == [2])
    #expect(rows(TrafficPage(host: "cdn.example.com", device: .simulator("B"))) == [1])

    let only = TrafficPage.wholeCapture.narrowed(toSenderOf: capture[0])
    #expect(only == TrafficPage(device: .simulator("A"), app: "com.example.shop"))
    let roster = store.clientRoster
    #expect(only.title(devices: roster) == "Shop · iPhone 17 Pro")
    #expect(TrafficPage(device: .simulator("A")).title(devices: roster) == "iPhone 17 Pro · iOS 27.2")
    #expect(TrafficPage(device: .thisMac, app: "com.example.shop").title(devices: roster) == "Shop")
    #expect(
      TrafficPage(host: "cdn.example.com", device: .simulator("B")).title(devices: roster)
        == "cdn.example.com · iPhone Duo"
    )
  }

  @Test
  func `clearing is named after what the page holds`() {
    #expect(TrafficPage.wholeCapture.clearTitle() == "Clear All Traffic")
    #expect(TrafficPage(host: "api.example.com").clearTitle() == "Clear Traffic for api.example.com")
    #expect(
      TrafficPage(device: .thisMac, app: Self.safari.id).clearTitle(devices: TrafficClientRoster(capture))
        == "Clear Traffic for Safari"
    )
  }

  private static func request(
    _ index: Int,
    host: String,
    from clientAddress: String?,
    app: TrafficClientApp? = nil,
    method: String = "GET",
    sentByLens: Bool = false,
  ) -> HttpTransaction {
    let transaction = HttpTransaction(
      id: UUID(),
      sequenceNumber: index,
      startTime: Date(timeIntervalSinceReferenceDate: 1_000_000 + Double(index)),
      method: method,
      url: URL(string: "https://\(host)/items/\(index)")!,
      host: host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: clientAddress,
      clientApp: app,
    )
    transaction.isSentByLens = sentByLens
    return transaction
  }
}
