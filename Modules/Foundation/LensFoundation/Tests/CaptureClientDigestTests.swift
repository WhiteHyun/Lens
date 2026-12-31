import Foundation
import Testing
@testable import LensFoundation
@testable import ProxyEngine

struct CaptureClientDigestTests {
  private func transactions(
    address: String?,
    userAgent: String,
    count: Int,
    simulator: TrafficSimulator? = nil,
  ) throws -> [HttpTransaction] {
    try (0 ..< count).map { index in
      try HttpTransaction(
        sequenceNumber: index,
        method: "GET",
        url: #require(URL(string: "https://api.example.com/\(index)")),
        host: "api.example.com",
        requestHeaders: [("User-Agent", userAgent)],
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
        clientAddress: address,
        clientApp: simulator.map { TrafficClientApp(name: "Shop", path: "/Shop.app", simulator: $0) },
      )
    }
  }

  @Test
  func `each simulator is a client by its own name`() throws {
    let pro = TrafficSimulator(udid: "A", name: "iPhone 17 Pro", system: "iOS 27.2")
    let duo = TrafficSimulator(udid: "B", name: "iPhone Duo", system: "iOS 27.2")
    let userAgent = "Shop/1 CFNetwork/1498 Darwin/27.2.0"
    var all = try transactions(address: "127.0.0.1", userAgent: userAgent, count: 3, simulator: pro)
    all += try transactions(address: "127.0.0.1", userAgent: userAgent, count: 2, simulator: duo)
    all += try transactions(address: "127.0.0.1", userAgent: Self.macAppUA, count: 1)

    let clients = CaptureClientDigest.clients(from: all)
    #expect(clients.map(\.label) == ["iPhone 17 Pro", "iPhone Duo", "macOS App"])
    #expect(clients.map(\.detail) == ["iOS 27.2", "iOS 27.2", "127.0.0.1"])
    #expect(clients.map(\.origin) == [.iOSSimulator, .iOSSimulator, .macOSApp])
    #expect(Set(clients.map(\.id)).count == 3)
    #expect(CaptureClientDigest.summary(from: all) == "iPhone 17 Pro, iPhone Duo +1")
  }

  private static let iOSSafariUA =
    "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605 Version/17.0 Mobile Safari/604.1"
  private static let iOSAppUA = "MyApp/2.0 (iPhone; iOS 17.0)"
  private static let macAppUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"

  @Test
  func `empty input yields no clients and no summary`() {
    #expect(CaptureClientDigest.clients(from: []).isEmpty)
    #expect(CaptureClientDigest.summary(from: []) == nil)
  }

  @Test
  func `groups by address busiest first and classifies origin`() throws {
    var all = [HttpTransaction]()
    all += try transactions(address: "127.0.0.1", userAgent: Self.iOSSafariUA, count: 2)
    all += try transactions(address: "192.168.0.5", userAgent: Self.iOSAppUA, count: 1)

    let clients = CaptureClientDigest.clients(from: all)
    #expect(clients.count == 2)
    #expect(clients[0].origin == .iOSSimulator)
    #expect(clients[0].count == 2)
    #expect(clients[0].address == "127.0.0.1")
    #expect(clients[1].origin == .iOSDevice)
    #expect(clients[1].count == 1)
    #expect(CaptureClientDigest.summary(from: all) == "iOS Sim, iOS Device")
  }

  @Test
  func `dominant origin wins per address`() throws {
    var all = try transactions(address: "127.0.0.1", userAgent: Self.iOSAppUA, count: 2)
    all += try transactions(address: "127.0.0.1", userAgent: Self.macAppUA, count: 1)

    let clients = CaptureClientDigest.clients(from: all)
    #expect(clients.count == 1)
    #expect(clients[0].origin == .iOSSimulator)
    #expect(clients[0].count == 3)
  }

  @Test
  func `summary caps at two labels with an overflow count`() throws {
    var all = [HttpTransaction]()
    all += try transactions(address: "127.0.0.1", userAgent: Self.iOSSafariUA, count: 3)
    all += try transactions(address: "192.168.0.5", userAgent: Self.iOSAppUA, count: 2)
    all += try transactions(address: "10.0.0.9", userAgent: Self.macAppUA, count: 1)

    #expect(CaptureClientDigest.summary(from: all) == "iOS Sim, iOS Device +1")
  }

  @Test
  func `unknown client falls back to its address as the label`() throws {
    let all = try transactions(address: "203.0.113.7", userAgent: "", count: 1)
    let client = try #require(CaptureClientDigest.clients(from: all).first)
    #expect(client.origin == .unknown)
    #expect(client.label == "203.0.113.7")
    #expect(client.detail == nil)
  }

  @Test
  func `shown names equal the stored ones in english`() {
    for origin in TrafficOrigin.allCases {
      #expect(origin.localizedName() == origin.displayName)
    }
    let summaries = ["iOS Sim, macOS App", "iOS Sim, iOS Device +1", "203.0.113.7", "Unknown client, Bot +12", "Lens"]
    for stored in summaries {
      #expect(CaptureClientDigest.displaySummary(stored) == stored)
    }
    let unknown = CaptureClientDigest.Client(address: nil, origin: .unknown, count: 1)
    #expect(unknown.displayLabel() == unknown.label)
  }
}
