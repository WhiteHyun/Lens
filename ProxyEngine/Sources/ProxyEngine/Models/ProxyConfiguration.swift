import Foundation

public struct ProxyConfiguration: Codable, Sendable, Equatable {
  public var port: Int
  public var bindAddress: String
  public var mitmEnabled: Bool
  public var maxBodyCaptureSize: Int
  public var inspectedHosts: [String]
  public var maxPortRetries: Int

  public init(
    port: Int = 9090,
    bindAddress: String = "0.0.0.0",
    mitmEnabled: Bool = true,
    maxBodyCaptureSize: Int = 10_485_760,
    inspectedHosts: [String] = [],
    maxPortRetries: Int = 10,
  ) {
    self.port = port
    self.bindAddress = bindAddress
    self.mitmEnabled = mitmEnabled
    self.maxBodyCaptureSize = maxBodyCaptureSize
    self.inspectedHosts = inspectedHosts
    self.maxPortRetries = maxPortRetries
  }

  public func isHostInspected(_ host: String) -> Bool {
    InspectedHosts.matches(host, patterns: inspectedHosts)
  }

  @discardableResult
  public mutating func inspect(_ entries: [String]) -> [String] {
    var index = HostIndex(inspectedHosts)
    let added = entries.compactMap { index.insertUnlessCovered($0) }
    inspectedHosts.append(contentsOf: added)
    return added
  }
}
