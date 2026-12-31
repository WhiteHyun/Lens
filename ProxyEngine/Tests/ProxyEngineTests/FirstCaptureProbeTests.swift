import Foundation
import Testing
@testable import ProxyEngine

struct FirstCaptureProbeTests {
  private let token: UUID = .init(uuidString: "A4F885DF-2F8C-4EB0-B439-8D18AB4AA025")!

  @Test
  func `probe creates distinct tokenized HTTP and HTTPS URLs`() {
    let probe = FirstCaptureProbe(token: token)

    #expect(probe.url(for: .http).absoluteString ==
      "http://example.com/lens-first-capture/a4f885df-2f8c-4eb0-b439-8d18ab4aa025/http")
    #expect(probe.url(for: .https).absoluteString ==
      "https://example.com/lens-first-capture/a4f885df-2f8c-4eb0-b439-8d18ab4aa025/https")
  }

  @Test
  func `verification page uses the effective endpoint`() {
    let probe = FirstCaptureProbe(token: token)
    let endpoint = ProxyEndpoint(host: "192.168.1.42", port: 9094)

    #expect(probe.verificationPageURL(endpoint: endpoint).absoluteString ==
      "http://192.168.1.42:9094/lens/verify/a4f885df-2f8c-4eb0-b439-8d18ab4aa025")
  }

  @Test
  func `verification matcher accepts relative and matching absolute paths`() {
    let endpoint = ProxyEndpoint(host: "192.168.1.42", port: 9090)
    let relative = "/lens/verify/\(token.uuidString.lowercased())"
    let absolute = "http://192.168.1.42:9090\(relative)"

    #expect(FirstCaptureProbe.verificationProbe(
      from: relative,
      hostHeader: endpoint.displayAddress,
      listenerEndpoint: endpoint,
    )?.token == token)
    #expect(FirstCaptureProbe.verificationProbe(
      from: absolute,
      hostHeader: endpoint.displayAddress,
      listenerEndpoint: endpoint,
    )?.token == token)
  }

  @Test
  func `verification matcher rejects malformed tokens and stale ports`() {
    let endpoint = ProxyEndpoint(host: "192.168.1.42", port: 9090)
    #expect(FirstCaptureProbe.verificationProbe(
      from: "/lens/verify/not-a-token",
      hostHeader: endpoint.displayAddress,
      listenerEndpoint: endpoint,
    ) == nil)
    #expect(FirstCaptureProbe.verificationProbe(
      from: "/lens/verify/\(token.uuidString)?source=stale",
      hostHeader: endpoint.displayAddress,
      listenerEndpoint: endpoint,
    ) == nil)
    #expect(FirstCaptureProbe.verificationProbe(
      from: "http://192.168.1.42:9091/lens/verify/\(token.uuidString)",
      hostHeader: endpoint.displayAddress,
      listenerEndpoint: endpoint,
    ) == nil)
    #expect(FirstCaptureProbe.verificationProbe(
      from: "http://attacker.example:9090/lens/verify/\(token.uuidString)",
      hostHeader: "attacker.example:9090",
      listenerEndpoint: endpoint,
    ) == nil)
    #expect(FirstCaptureProbe.verificationProbe(
      from: "http://attacker.example:9090/lens/verify/\(token.uuidString)",
      hostHeader: endpoint.displayAddress,
      listenerEndpoint: endpoint,
    ) == nil)
    #expect(FirstCaptureProbe.verificationProbe(
      from: "/lens/verify/\(token.uuidString)",
      hostHeader: "attacker.example:9090",
      listenerEndpoint: endpoint,
    ) == nil)
  }

  @Test
  func `verification matcher maps Android emulator alias only to loopback listener`() {
    let path = "/lens/verify/\(token.uuidString.lowercased())"
    let loopback = ProxyEndpoint(host: "127.0.0.1", port: 9090)
    let lan = ProxyEndpoint(host: "192.168.1.42", port: 9090)

    #expect(FirstCaptureProbe.verificationProbe(
      from: "http://10.0.2.2:9090\(path)",
      hostHeader: "10.0.2.2:9090",
      listenerEndpoint: loopback,
    )?.token == token)
    #expect(FirstCaptureProbe.verificationProbe(
      from: "http://10.0.2.2:9090\(path)",
      hostHeader: "10.0.2.2:9090",
      listenerEndpoint: lan,
    ) == nil)
  }

  @Test
  func `leg matching requires exact token scheme host and path`() throws {
    let probe = FirstCaptureProbe(token: token)
    let another = FirstCaptureProbe(token: UUID())

    #expect(probe.matches(probe.url(for: .http), leg: .http))
    #expect(probe.matches(probe.url(for: .https), leg: .https))
    #expect(!probe.matches(probe.url(for: .http), leg: .https))
    #expect(!probe.matches(another.url(for: .https), leg: .https))
    #expect(try !probe.matches(#require(URL(string: "https://other.example/lens-first-capture/\(token)/https")), leg: .https))
    #expect(try !probe.matches(#require(URL(string: "https://example.com:443/lens-first-capture/\(token)/https")), leg: .https))
    #expect(try !probe.matches(
      #require(URL(string: "https://example.com/lens-first-capture/\(token)/https?retry=1")),
      leg: .https,
    ))
  }
}
