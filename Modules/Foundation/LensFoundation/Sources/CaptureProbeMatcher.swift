import Foundation
import ProxyEngine

public nonisolated struct CaptureProbeMatcher: Codable, Sendable, Equatable {
  public let startedAt: Date
  public let httpURL: URL
  public let httpsURL: URL
  public let requiresRemoteClient: Bool
  public let endpointHost: String

  public init(startedAt: Date, httpURL: URL, httpsURL: URL, requiresRemoteClient: Bool, endpointHost: String) {
    self.startedAt = startedAt
    self.httpURL = httpURL
    self.httpsURL = httpsURL
    self.requiresRemoteClient = requiresRemoteClient
    self.endpointHost = Self.normalizedAddress(endpointHost)
  }

  public func shouldObserve(_ request: TrafficVerificationRequest) -> Bool {
    shouldObserve(
      url: request.url,
      isHTTPS: request.isHTTPS,
      startTime: request.startTime,
      clientAddress: request.clientAddress,
    )
  }

  public func shouldObserve(url: URL, isHTTPS: Bool, startTime: Date, clientAddress: String?) -> Bool {
    guard startTime >= startedAt else { return false }
    if requiresRemoteClient {
      guard
        let clientAddress,
        !TrafficOrigin.isLoopbackAddress(clientAddress),
        Self.normalizedAddress(clientAddress) != endpointHost
      else { return false }
    }
    return isHTTPS ? Self.matches(url, expected: httpsURL) : Self.matches(url, expected: httpURL)
  }

  private static func matches(_ url: URL, expected: URL) -> Bool {
    url.scheme?.lowercased() == expected.scheme?.lowercased()
      && url.host?.lowercased() == expected.host?.lowercased()
      && url.port == expected.port
      && url.user == nil
      && url.password == nil
      && url.query == nil
      && url.fragment == nil
      && url.path == expected.path
  }

  private static func normalizedAddress(_ address: String) -> String {
    address.split(separator: "%", maxSplits: 1).first.map(String.init)?.lowercased() ?? address.lowercased()
  }
}
