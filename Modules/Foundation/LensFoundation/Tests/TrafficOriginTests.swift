import Foundation
import ProxyEngine
import Testing
@testable import LensFoundation

struct TrafficOriginTests {
  @Test
  func `a request Lens sent reads Lens whatever its user agent says`() throws {
    let transaction = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com")),
      host: "example.com",
      requestHeaders: [("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) Safari/604.1")],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: "127.0.0.1",
    )
    transaction.isSentByLens = true

    let origin = TrafficOrigin.classify(transaction)

    #expect(origin == .lens)
    #expect(origin.displayName == "Lens")
  }

  @Test
  func `macOS Safari user-agent classifies as macOS Safari`() {
    let ua = "mozilla/5.0 (macintosh; intel mac os x 10_15_7) applewebkit/605.1.15 (khtml, like gecko) version/17.0 safari/605.1.15"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "192.168.1.10")
    #expect(origin == .macOSSafari)
  }

  @Test
  func `iOS Safari from LAN classifies as iOS Safari`() {
    let ua = "mozilla/5.0 (iphone; cpu iphone os 17_0 like mac os x) applewebkit/605.1.15 (khtml, like gecko) version/17.0 mobile/15e148 safari/604.1"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "192.168.1.20")
    #expect(origin == .iOSSafari)
  }

  @Test
  func `iOS Safari from loopback classifies as iOS Simulator`() {
    let ua = "mozilla/5.0 (iphone; cpu iphone os 17_0 like mac os x) applewebkit/605.1.15 version/17.0 mobile/15e148 safari/604.1"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "127.0.0.1")
    #expect(origin == .iOSSimulator)
  }

  @Test
  func `iOS Safari from IPv6 loopback classifies as iOS Simulator`() {
    let ua = "mozilla/5.0 (iphone; cpu iphone os 17_0 like mac os x) safari/604.1"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "::1")
    #expect(origin == .iOSSimulator)
  }

  @Test
  func `iOS Safari from IPv4-mapped IPv6 loopback classifies as iOS Simulator`() {
    let ua = "mozilla/5.0 (iphone; cpu iphone os 17_0 like mac os x) safari/604.1"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "::ffff:127.0.0.1")
    #expect(origin == .iOSSimulator)
  }

  @Test
  func `Chrome on macOS classifies as macOS App, not Safari`() {
    let ua = "mozilla/5.0 (macintosh; intel mac os x 10_15_7) applewebkit/537.36 (khtml, like gecko) chrome/120.0.0.0 safari/537.36"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "127.0.0.1")
    #expect(origin == .macOSApp)
  }

  @Test
  func `Firefox on macOS classifies as macOS App, not Safari`() {
    let ua = "mozilla/5.0 (macintosh; intel mac os x 14.0; rv:120.0) gecko/20100101 firefox/120.0"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "127.0.0.1")
    #expect(origin == .macOSApp)
  }

  @Test
  func `iOS native app from loopback classifies as iOS Simulator`() {
    let ua = "myapp/2.0 (iphone; cpu iphone os 17_0 like mac os x)"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "127.0.0.1")
    #expect(origin == .iOSSimulator)
  }

  @Test
  func `iOS native app from LAN classifies as iOS Device`() {
    let ua = "myapp/2.0 (iphone; cpu iphone os 17_0 like mac os x)"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "10.0.0.42")
    #expect(origin == .iOSDevice)
  }

  @Test
  func `bare CFNetwork-Darwin UA classifies as Native App`() {
    let ua = "myapp/1.0 cfnetwork/3826.500.62 darwin/24.6.0"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "127.0.0.1")
    #expect(origin == .nativeApp)
  }

  @Test
  func `SDK-style parenthetical UA classifies as iOS family`() {
    let ua = "navermapsdk/3.23.1 (ios 26.4; arm64)"
    let originLAN = TrafficOrigin.classify(userAgent: ua, clientAddress: "192.168.1.10")
    #expect(originLAN == .iOSDevice)
    let originLoopback = TrafficOrigin.classify(userAgent: ua, clientAddress: "127.0.0.1")
    #expect(originLoopback == .iOSSimulator)
  }

  @Test
  func `audios in UA does not false-positive as iOS`() {
    let ua = "audios/1.0 (Linux; arm64)"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "127.0.0.1")
    #expect(origin == .unknown)
  }

  @Test
  func `Googlebot classifies as bot`() {
    let ua = "mozilla/5.0 (compatible; googlebot/2.1; +http://www.google.com/bot.html)"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: "10.0.0.1")
    #expect(origin == .bot)
  }

  @Test
  func `generic crawler classifies as bot`() {
    let ua = "somecrawler/1.0"
    let origin = TrafficOrigin.classify(userAgent: ua, clientAddress: nil)
    #expect(origin == .bot)
  }

  @Test
  func `nil user-agent classifies as unknown`() {
    let origin = TrafficOrigin.classify(userAgent: nil, clientAddress: "127.0.0.1")
    #expect(origin == .unknown)
  }

  @Test
  func `empty user-agent classifies as unknown`() {
    let origin = TrafficOrigin.classify(userAgent: "", clientAddress: "127.0.0.1")
    #expect(origin == .unknown)
  }

  @Test
  func `random unknown UA classifies as unknown`() {
    let origin = TrafficOrigin.classify(userAgent: "rust-reqwest/0.11", clientAddress: "127.0.0.1")
    #expect(origin == .unknown)
  }

  @Test
  func `header-form classify reads User-Agent case-insensitively`() {
    let headers = [
      ("Content-Type", "application/json"),
      ("user-agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.0 Safari/605.1.15"),
    ]
    let origin = TrafficOrigin.classify(headers: headers, clientAddress: "127.0.0.1")
    #expect(origin == .macOSSafari)
  }

  @Test
  func `header-form classify with no User-Agent header is unknown`() {
    let headers = [("Content-Type", "application/json")]
    let origin = TrafficOrigin.classify(headers: headers, clientAddress: "127.0.0.1")
    #expect(origin == .unknown)
  }

  @Test
  func `X-Platform iOS plus generic UA from loopback is iOS Simulator`() {
    let headers = [
      ("User-Agent", "mobile"),
      ("X-Platform", "iOS"),
    ]
    let origin = TrafficOrigin.classify(headers: headers, clientAddress: "127.0.0.1")
    #expect(origin == .iOSSimulator)
  }

  @Test
  func `X-Platform iOS plus generic UA from LAN is iOS Device`() {
    let headers = [
      ("User-Agent", "mobile"),
      ("X-Platform", "iOS"),
    ]
    let origin = TrafficOrigin.classify(headers: headers, clientAddress: "192.168.1.55")
    #expect(origin == .iOSDevice)
  }

  @Test
  func `X-Client-OS iPhone classifies as iOS family`() {
    let headers = [
      ("User-Agent", "okhttp/4.12.0"),
      ("X-Client-OS", "iPhone OS 17.4"),
    ]
    let origin = TrafficOrigin.classify(headers: headers, clientAddress: "10.0.0.7")
    #expect(origin == .iOSDevice)
  }

  @Test
  func `X-Platform Android classifies as Android`() {
    let headers = [
      ("User-Agent", "mobile"),
      ("X-Platform", "Android"),
    ]
    #expect(TrafficOrigin.classify(headers: headers, clientAddress: "10.0.0.7") == .androidDevice)
    #expect(TrafficOrigin.classify(headers: headers, clientAddress: "127.0.0.1") == .androidEmulator)
  }

  @Test(arguments: [
    "dalvik/2.1.0 (linux; u; android 16; sm-s938n build/bp2a.250605.031)",
    "mozilla/5.0 (linux; android 10; k) applewebkit/537.36 chrome/131.0.0.0 mobile safari/537.36",
    "okhttp/4.12.0",
  ])
  func `an Android User-Agent is a phone on the network and the emulator on loopback`(userAgent: String) {
    #expect(TrafficOrigin.classify(userAgent: userAgent, clientAddress: "192.168.0.30") == .androidDevice)
    #expect(TrafficOrigin.classify(userAgent: userAgent, clientAddress: "127.0.0.1") == .androidEmulator)
  }

  @Test
  func `a Windows or Linux browser has no origin of its own`() {
    let windows = "mozilla/5.0 (windows nt 10.0; win64; x64) applewebkit/537.36 chrome/131.0.0.0 safari/537.36"
    #expect(TrafficOrigin.classify(userAgent: windows, clientAddress: "192.168.0.40") == .unknown)
    #expect(TrafficOrigin.classify(userAgent: "curl/8.7.1", clientAddress: "127.0.0.1") == .unknown)
  }

  @Test
  func `X-Platform macOS classifies as macOS App`() {
    let headers = [
      ("User-Agent", "MyTool/1.0"),
      ("X-Platform", "macOS"),
    ]
    let origin = TrafficOrigin.classify(headers: headers, clientAddress: "127.0.0.1")
    #expect(origin == .macOSApp)
  }

  @Test
  func `Sec-CH-UA-Platform iOS is honored`() {
    let headers = [
      ("User-Agent", "mobile"),
      ("Sec-CH-UA-Platform", "\"iOS\""),
    ]
    let origin = TrafficOrigin.classify(headers: headers, clientAddress: "127.0.0.1")
    #expect(origin == .iOSSimulator)
  }

  @Test
  func `unrelated platform hint value falls through to UA`() {
    let headers = [
      ("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X) Safari/605.1.15"),
      ("X-Platform", "Windows"),
    ]
    let origin = TrafficOrigin.classify(headers: headers, clientAddress: "127.0.0.1")
    #expect(origin == .macOSSafari)
  }

  @Test
  func `platform hint with no UA is still classified`() {
    let headers = [("X-Platform", "iOS")]
    let origin = TrafficOrigin.classify(headers: headers, clientAddress: "127.0.0.1")
    #expect(origin == .iOSSimulator)
  }

  @Test
  func `127_0_0_1 is loopback`() {
    #expect(TrafficOrigin.isLoopbackAddress("127.0.0.1"))
  }

  @Test
  func `127_0_0_5 is loopback`() {
    #expect(TrafficOrigin.isLoopbackAddress("127.0.0.5"))
  }

  @Test
  func `IPv6 loopback shorthand is loopback`() {
    #expect(TrafficOrigin.isLoopbackAddress("::1"))
  }

  @Test
  func `IPv6 loopback expanded is loopback`() {
    #expect(TrafficOrigin.isLoopbackAddress("0:0:0:0:0:0:0:1"))
  }

  @Test
  func `LAN address is not loopback`() {
    #expect(!TrafficOrigin.isLoopbackAddress("192.168.1.10"))
  }

  @Test
  func `nil address is not loopback`() {
    #expect(!TrafficOrigin.isLoopbackAddress(nil))
  }
}
