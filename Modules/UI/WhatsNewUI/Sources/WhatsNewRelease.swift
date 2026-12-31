import Foundation

public struct WhatsNewRelease: Identifiable, Sendable {
  public let version: AppVersion
  public let items: [Item]

  public var id: AppVersion {
    version
  }

  public init(version: AppVersion, items: [Item]) {
    self.version = version
    self.items = items
  }

  public struct Item: Identifiable, Sendable {
    public let id: String
    public let symbol: String
    public let title: LocalizedStringResource
    public let message: LocalizedStringResource
    public let destination: WhatsNewDestination?

    public init(
      id: String,
      symbol: String,
      title: LocalizedStringResource,
      message: LocalizedStringResource,
      destination: WhatsNewDestination? = nil,
    ) {
      self.id = id
      self.symbol = symbol
      self.title = title
      self.message = message
      self.destination = destination
    }
  }
}

public enum WhatsNewDestination: Hashable, Sendable {
  case traffic
  case collections
  case rules
}
