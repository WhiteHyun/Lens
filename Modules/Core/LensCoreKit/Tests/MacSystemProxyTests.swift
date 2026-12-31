import Foundation
import ProxyEngine
import Testing
@testable import LensCoreKit

struct MacSystemProxyTests {
  private let endpoint: ProxyEndpoint = .init(host: "192.168.20.7", port: 9090)

  private func settings(host: String = "192.168.20.7", port: Int = 9090, web: Int = 1, secureWeb: Int = 1) -> [String: Any] {
    [
      "HTTPEnable": web,
      "HTTPProxy": host,
      "HTTPPort": port,
      "HTTPSEnable": secureWeb,
      "HTTPSProxy": host,
      "HTTPSPort": port,
    ]
  }

  @Test(arguments: ["192.168.20.7", "127.0.0.1", "localhost"])
  func `on when both proxies point at the listener`(host: String) {
    #expect(MacSystemProxy.points(at: endpoint, settings: settings(host: host)))
  }

  @Test
  func `off when nothing is set, half of it is, or it points elsewhere`() {
    #expect(!MacSystemProxy.points(at: endpoint, settings: [:]))
    #expect(!MacSystemProxy.points(at: endpoint, settings: settings(web: 0)))
    #expect(!MacSystemProxy.points(at: endpoint, settings: settings(secureWeb: 0)))
    #expect(!MacSystemProxy.points(at: endpoint, settings: settings(port: 8888)))
    #expect(!MacSystemProxy.points(at: endpoint, settings: settings(host: "proxy.example.com")))
  }
}
