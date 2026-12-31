import ProxyEngine
import SwiftUI

public nonisolated struct InspectedHostsContext: Sendable {
  public var isInspectionEnabled: Bool
  public var add: @MainActor @Sendable (String) -> Void
  public var remove: @MainActor @Sendable (String) -> Void

  private let index: InspectedHosts
  private let entries: Set<String>
  private let wildcards: InspectedHosts

  public init(
    hosts: [String] = [],
    isInspectionEnabled: Bool = true,
    add: @escaping @MainActor @Sendable (String) -> Void = { _ in },
    remove: @escaping @MainActor @Sendable (String) -> Void = { _ in },
  ) {
    self.isInspectionEnabled = isInspectionEnabled
    self.add = add
    self.remove = remove
    index = InspectedHosts(hosts)
    entries = Set(index.current)
    wildcards = InspectedHosts(index.current.filter { $0.hasPrefix("*.") })
  }

  public func contains(_ host: String) -> Bool {
    index.contains(host)
  }

  public func canAdd(_ host: String) -> Bool {
    isInspectionEnabled && !contains(host)
  }

  public func canRemove(_ host: String) -> Bool {
    guard let host = InspectedHosts.normalized(host) else { return false }
    return entries.contains(host) && !wildcards.contains(host)
  }
}

extension EnvironmentValues {
  @Entry public var inspectedHosts: InspectedHostsContext = .init()
}
