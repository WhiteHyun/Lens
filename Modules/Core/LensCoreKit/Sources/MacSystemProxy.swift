import CFNetwork
import Foundation
import ProxyEngine

public enum MacSystemProxy {
  public nonisolated static func points(at endpoint: ProxyEndpoint) -> Bool {
    guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return false }
    return points(at: endpoint, settings: settings)
  }

  nonisolated static func points(at endpoint: ProxyEndpoint, settings: [String: Any]) -> Bool {
    let web = proxy(in: settings, enable: "HTTPEnable", host: "HTTPProxy", port: "HTTPPort")
    let secureWeb = proxy(in: settings, enable: "HTTPSEnable", host: "HTTPSProxy", port: "HTTPSPort")
    guard let web, web == secureWeb, web.port == endpoint.port else { return false }
    return [endpoint.host, "127.0.0.1", "localhost", "::1"].contains(web.host)
      || web.host == ProxyCoordinator.resolveLocalIPAddress(for: "0.0.0.0")
  }

  private nonisolated static func proxy(
    in settings: [String: Any],
    enable: String,
    host: String,
    port: String,
  ) -> ProxyEndpoint? {
    guard
      settings[enable] as? Int == 1,
      let host = settings[host] as? String,
      let port = settings[port] as? Int
    else { return nil }
    return ProxyEndpoint(host: host, port: port)
  }
}
