import Foundation

public struct FirstCaptureProbe: Equatable, Sendable {
  public enum Leg: String, Sendable {
    case http
    case https
  }

  public static let verificationPathPrefix = "/lens/verify/"
  public static let host = "example.com"

  public let token: UUID

  public init(token: UUID = UUID()) {
    self.token = token
  }

  public func url(for leg: Leg) -> URL {
    let tokenPath = token.uuidString.lowercased()
    return URL(string: "\(leg.rawValue)://\(Self.host)/lens-first-capture/\(tokenPath)/\(leg.rawValue)")!
  }

  public func verificationPageURL(endpoint: ProxyEndpoint) -> URL {
    URL(string: "http://\(endpoint.urlAuthority)\(Self.verificationPathPrefix)\(token.uuidString.lowercased())")!
  }

  public func matches(_ url: URL, leg: Leg) -> Bool {
    guard
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      components.scheme?.lowercased() == leg.rawValue,
      components.host?.lowercased() == Self.host,
      components.port == nil,
      components.user == nil,
      components.password == nil,
      components.query == nil,
      components.fragment == nil
    else { return false }
    return components.path == self.url(for: leg).path
  }

  public static func verificationProbe(
    from uri: String,
    hostHeader: String?,
    listenerEndpoint: ProxyEndpoint,
  ) -> Self? {
    guard authorityMatches(hostHeader, endpoint: listenerEndpoint) else { return nil }
    let path: String
    if uri.hasPrefix("/") {
      guard
        let components = URLComponents(string: uri),
        components.query == nil,
        components.fragment == nil
      else { return nil }
      path = components.path
    } else {
      guard
        let components = URLComponents(string: uri),
        components.scheme?.lowercased() == "http",
        authorityMatches(components, endpoint: listenerEndpoint),
        components.user == nil,
        components.password == nil,
        components.query == nil,
        components.fragment == nil
      else { return nil }
      path = components.path
    }
    guard path.hasPrefix(verificationPathPrefix) else { return nil }
    let rawToken = String(path.dropFirst(verificationPathPrefix.count))
    guard !rawToken.contains("/"), let token = UUID(uuidString: rawToken) else { return nil }
    return Self(token: token)
  }

  private static func authorityMatches(
    _ authority: String?,
    endpoint: ProxyEndpoint,
  ) -> Bool {
    guard
      let authority,
      let components = URLComponents(string: "http://\(authority)")
    else { return false }
    return authorityMatches(components, endpoint: endpoint)
  }

  private static func authorityMatches(
    _ components: URLComponents,
    endpoint: ProxyEndpoint,
  ) -> Bool {
    guard let host = components.host else { return false }
    guard components.port == endpoint.port else { return false }
    let requestHost = normalizedHost(host)
    let listenerHost = normalizedHost(endpoint.host)
    return requestHost == listenerHost
      || (requestHost == "10.0.2.2" && isLoopbackHost(listenerHost))
  }

  private static func normalizedHost(_ host: String) -> String {
    (host.removingPercentEncoding ?? host).lowercased()
  }

  private static func isLoopbackHost(_ host: String) -> Bool {
    host.hasPrefix("127.") || host == "::1" || host == "0:0:0:0:0:0:0:1"
  }
}
