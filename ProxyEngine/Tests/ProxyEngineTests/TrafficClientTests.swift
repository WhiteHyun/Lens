import Foundation
import Testing
@testable import ProxyEngine

struct TrafficClientTests {
  @Test
  func `one address is one device, and loopback is this Mac`() {
    #expect(TrafficClientID(clientAddress: "192.168.0.12") == .device("192.168.0.12"))
    #expect(TrafficClientID(clientAddress: "::ffff:192.168.0.12") == .device("192.168.0.12"))
    #expect(TrafficClientID(clientAddress: "FE80::1C2A%en0") == .device("fe80::1c2a%en0"))
    #expect(TrafficClientID(clientAddress: "127.0.0.1") == .thisMac)
    #expect(TrafficClientID(clientAddress: "::1") == .thisMac)
    #expect(TrafficClientID(clientAddress: "::ffff:127.0.0.1") == .thisMac)
    #expect(TrafficClientID(clientAddress: nil) == .unknown)
    #expect(TrafficClientID(clientAddress: "") == .unknown)
    #expect(TrafficClientID(clientAddress: "127.0.0.1", isSentByLens: true) == .lens)
  }

  @Test
  func `agents read a client as lens, this-mac, unknown or its address`() {
    #expect(TrafficClientID.lens.rawValue == "lens")
    #expect(TrafficClientID.thisMac.rawValue == "this-mac")
    #expect(TrafficClientID.unknown.rawValue == "unknown")
    #expect(TrafficClientID.device("192.168.0.12").rawValue == "192.168.0.12")
    #expect(TrafficClientID.device("192.168.0.12").address == "192.168.0.12")
    #expect(TrafficClientID.thisMac.address == nil)
  }

  @Test(arguments: [
    ("Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", ClientPlatform.iPhone),
    ("Mozilla/5.0 (iPad; CPU OS 26_1 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", .iPad),
    ("NaverMapSDK/3.23.1 (iOS 26.4; arm64)", .iPhone),
    ("Checkout/42 (com.example.checkout; build:7; iOS 26.1.0) Alamofire/5.9.1", .iPhone),
    ("Dalvik/2.1.0 (Linux; U; Android 16; SM-S938N Build/BP2A.250605.031)", .android),
    ("Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36", .android),
    ("okhttp/4.12.0", .android),
    ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/26.0 Safari/605.1.15", .mac),
    ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36", .windows),
    ("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36", .linux),
    ("Checkout/42 CFNetwork/3826.500.111 Darwin/25.1.0", .apple),
  ])
  func `the User-Agent names the platform`(userAgent: String, platform: ClientPlatform) {
    #expect(ClientPlatform.detect(headers: [("User-Agent", userAgent)]) == platform)
  }

  @Test
  func `most requests decide the platform, and one that names the device beats Apple`() {
    #expect(ClientPlatform.leading(in: [:]) == nil)
    #expect(ClientPlatform.leading(in: [.android: 1, .windows: 3]) == .windows)
    #expect(ClientPlatform.leading(in: [.apple: 40, .iPhone: 1]) == .iPhone)
    #expect(ClientPlatform.leading(in: [.apple: 2]) == .apple)
  }

  @Test
  func `a platform-hint header beats a generic User-Agent, and no clue is no platform`() {
    #expect(ClientPlatform.detect(headers: [("User-Agent", "mobile"), ("X-Platform", "iOS 26.1")]) == .iPhone)
    #expect(ClientPlatform.detect(headers: [("user-agent", "okhttp/4.12.0"), ("x-os", "iPadOS")]) == .iPad)
    #expect(ClientPlatform.detect(headers: [("Sec-CH-UA-Platform", "\"Windows\"")]) == .windows)
    #expect(ClientPlatform.detect(headers: [("User-Agent", "curl/8.7.1")]) == nil)
    #expect(ClientPlatform.detect(headers: []) == nil)
    #expect(ClientPlatform.detect(headers: [("User-Agent", "audios/2.0")]) == nil)
  }

  @Test
  func `a device is what most of its requests say, and a named platform beats the bare Apple one`() throws {
    var roster = TrafficClientRoster()
    let phone = TrafficClientID.device("192.168.0.12")
    for _ in 0 ..< 5 {
      roster.add(phone, host: "api.example.com", headers: [("User-Agent", "Checkout/42 CFNetwork/3826.500.111 Darwin/25.1.0")])
    }
    #expect(roster.client(phone)?.platform == .apple)
    #expect(roster.client(phone)?.name == "Apple Device")

    roster.add(
      phone,
      host: "api.example.com",
      headers: [("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X)")],
    )
    roster.add(
      phone,
      host: "api.example.com",
      headers: [("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X)")],
    )
    roster.add(phone, host: "api.example.com", headers: [("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)")])
    let client = try #require(roster.client(phone))
    #expect(client.platform == .iPhone)
    #expect(client.name == "iPhone")
    #expect(client.requestCount == 8)
  }

  @Test
  func `the roster lists the busiest device first and needs no guess for this Mac or Lens`() {
    var roster = TrafficClientRoster()
    #expect(roster.isEmpty)
    roster.add(
      .thisMac,
      host: "localhost:3000",
      headers: [("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X)")],
    )
    roster.add(.lens, host: "api.example.com", headers: [])
    roster.add(.device("192.168.0.30"), host: "api.example.com", headers: [("User-Agent", "okhttp/4.12.0")])
    roster.add(.device("192.168.0.30"), host: "api.example.com", headers: [("User-Agent", "okhttp/4.12.0")])
    roster.add(.device("192.168.0.12"), host: "cdn.example.com", headers: [("User-Agent", "curl/8.7.1")])
    roster.add(.unknown, host: "api.example.com", headers: [])

    #expect(roster.clients.map(\.id) == [
      .device("192.168.0.30"),
      .device("192.168.0.12"),
      .lens,
      .thisMac,
      .unknown,
    ])
    #expect(roster.clients.map(\.name) == ["Android", "Device", "Lens", "This Mac", "Unknown"])
    #expect(roster.client(.thisMac)?.platform == nil)

    roster.removeAll()
    #expect(roster.isEmpty)
    #expect(roster.client(.thisMac) == nil)
    #expect(roster.label(for: .device("192.168.0.30")).name == "Device")
  }

  @Test
  func `each device lists the hosts it called, busiest first`() {
    var roster = TrafficClientRoster()
    let phone = TrafficClientID.device("192.168.0.12")
    roster.add(phone, host: "cdn.example.com", headers: [])
    roster.add(phone, host: "api.example.com", headers: [])
    roster.add(phone, host: "api.example.com", headers: [])
    roster.add(phone, host: "auth.example.com", headers: [])
    roster.add(.thisMac, host: "localhost:3000", headers: [])

    #expect(roster.hosts(of: phone).map(\.host) == ["api.example.com", "auth.example.com", "cdn.example.com"])
    #expect(roster.hosts(of: phone).map(\.count) == [2, 1, 1])
    #expect(roster.hosts(of: .thisMac).map(\.host) == ["localhost:3000"])
    #expect(roster.hosts(of: .lens).isEmpty)
  }

  @Test
  func `a device's requests are counted whole, by app and by host`() {
    var roster = TrafficClientRoster()
    let phone = TrafficClientID.device("192.168.0.12")
    let safari = TrafficClientApp(name: "Safari", bundleIdentifier: "com.apple.Safari", path: "/Safari.app")
    roster.add(phone, host: "api.example.com", headers: [])
    roster.add(phone, host: "api.example.com", headers: [])
    roster.add(phone, host: "cdn.example.com", headers: [])
    roster.add(.thisMac, host: "api.example.com", headers: [], app: safari)
    roster.add(.thisMac, host: "cdn.example.com", headers: [], app: safari)
    roster.add(.thisMac, host: "api.example.com", headers: [])

    #expect(roster.requestCount(of: phone) == 3)
    #expect(roster.requestCount(of: phone, host: "api.example.com") == 2)
    #expect(roster.requestCount(of: phone, host: "auth.example.com") == 0)
    #expect(roster.requestCount(of: .thisMac) == 3)
    #expect(roster.requestCount(of: .thisMac, app: safari.id) == 2)
    #expect(roster.requestCount(of: .thisMac, app: safari.id, host: "cdn.example.com") == 1)
    #expect(roster.requestCount(of: .thisMac, app: "com.figma.Desktop") == 0)
    #expect(roster.requestCount(of: .lens) == 0)
  }

  @Test
  func `a filter on a client shows only that device's requests`() throws {
    let phone = try transaction(clientAddress: "192.168.0.12")
    let mac = try transaction(clientAddress: "127.0.0.1")
    let tunnel = try transaction(clientAddress: nil)
    var filter = TrafficFilter()
    #expect([phone, mac, tunnel].filter(filter.matches).count == 3)

    filter.clientFilter = .device("192.168.0.12")
    #expect([phone, mac, tunnel].filter(filter.matches).map(\.id) == [phone.id])
    filter.clientFilter = .thisMac
    #expect([phone, mac, tunnel].filter(filter.matches).map(\.id) == [mac.id])
    filter.clientFilter = .unknown
    #expect([phone, mac, tunnel].filter(filter.matches).map(\.id) == [tunnel.id])

    #expect(TrafficClientRoster([phone, mac, tunnel]).clients.count == 3)
  }

  private func transaction(clientAddress: String?) throws -> HttpTransaction {
    try HttpTransaction(
      sequenceNumber: 1,
      startTime: Date(timeIntervalSinceReferenceDate: 100),
      method: "GET",
      url: #require(URL(string: "https://api.example.com/v1/orders")),
      host: "api.example.com",
      requestHeaders: [("User-Agent", "curl/8.7.1")],
      requestBody: nil,
      requestSize: 10,
      isHTTPS: true,
      clientAddress: clientAddress,
    )
  }
}
