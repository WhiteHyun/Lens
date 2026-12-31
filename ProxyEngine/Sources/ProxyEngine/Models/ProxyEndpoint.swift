import Foundation

public struct ProxyEndpoint: Codable, Equatable, Sendable {
  private static let wildcardHosts: Set<String> = ["0.0.0.0", "::", "0:0:0:0:0:0:0:0"]

  public let host: String
  public let port: Int

  public init(host: String, port: Int) {
    self.host = host
    self.port = port
  }

  public var displayAddress: String {
    host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
  }

  public var urlAuthority: String {
    let encodedHost = host.replacingOccurrences(of: "%", with: "%25")
    return host.contains(":") ? "[\(encodedHost)]:\(port)" : "\(encodedHost):\(port)"
  }

  public var isWildcard: Bool {
    Self.wildcardHosts.contains(host)
  }
}
