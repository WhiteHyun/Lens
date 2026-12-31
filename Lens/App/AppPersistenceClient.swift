import Foundation
import LensFoundation
import LensPersistence
import ProxyEngine
import SpaceManagementClient

// swiftlint:disable:next no_unchecked_sendable -- MainWindow schedules these writes on the main actor; the closures only call main-actor PersistenceManager methods.
nonisolated struct AppPersistenceClient: @unchecked Sendable {
  var ensureDefaultSpace: () -> Void
  var loadSpaces: () -> [Space]
  var loadSpaceThemes: () -> [UUID: Data]
  var normalizeWorkspaceSortOrders: () -> Void
  var ruleCountsBySpace: () -> [UUID: Int]
  var spaceContents: (UUID) -> SpaceContents?
  var loadRuleDigests: (UUID) -> [SpaceRuleDigest]
  var saveConfiguration: (ProxyConfiguration) throws -> Void
  var saveMutedHosts: (Set<String>, UUID) throws -> Void
  var saveActiveSpaceId: (UUID) throws -> Void

  static var noop: Self {
    Self(
      ensureDefaultSpace: {
      },
      loadSpaces: { [.makeDefault()] },
      loadSpaceThemes: { [:] },
      normalizeWorkspaceSortOrders: {
      },
      ruleCountsBySpace: { [:] },
      spaceContents: { _ in nil },
      loadRuleDigests: { _ in [] },
      saveConfiguration: { _ in },
      saveMutedHosts: { _, _ in },
      saveActiveSpaceId: { _ in },
    )
  }
}

extension AppPersistenceClient {
  @MainActor
  init(persistence: PersistenceManager?) {
    self.init(
      ensureDefaultSpace: {
        MainActor.assumeIsolated {
          persistence?.ensureDefaultSpace()
        }
      },
      loadSpaces: {
        MainActor.assumeIsolated {
          persistence?.loadSpaces() ?? [.makeDefault()]
        }
      },
      loadSpaceThemes: {
        MainActor.assumeIsolated {
          persistence?.loadSpaceThemes() ?? [:]
        }
      },
      normalizeWorkspaceSortOrders: {
        MainActor.assumeIsolated {
          persistence?.normalizeWorkspaceSortOrders()
        }
      },
      ruleCountsBySpace: {
        MainActor.assumeIsolated {
          persistence?.ruleCountsBySpace() ?? [:]
        }
      },
      spaceContents: { spaceId in
        MainActor.assumeIsolated {
          persistence?.contents(ofSpace: spaceId)
        }
      },
      loadRuleDigests: { spaceId in
        MainActor.assumeIsolated {
          persistence?.loadRuleDigests(forSpace: spaceId) ?? []
        }
      },
      saveConfiguration: { configuration in
        try MainActor.assumeIsolated {
          try persistence?.persistConfiguration(configuration)
        }
      },
      saveMutedHosts: { hosts, spaceId in
        try MainActor.assumeIsolated {
          try persistence?.persistMutedHosts(hosts, forSpace: spaceId)
        }
      },
      saveActiveSpaceId: { spaceId in
        try MainActor.assumeIsolated {
          try persistence?.persistActiveSpaceId(spaceId)
        }
      },
    )
  }
}
