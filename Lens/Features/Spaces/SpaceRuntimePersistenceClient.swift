import Foundation
import LensFoundation
import LensPersistence
import ProxyEngine

nonisolated struct SpaceRuntimeSnapshot: Equatable {
  var breakpointRules: [BreakpointRule]
  var mapLocalRules: [MapLocalRule]
  var mutedHosts: Set<String>
  var rewriteRules: [RewriteRule]
}

// swiftlint:disable:next no_unchecked_sendable -- Stores call this client on the main actor while swapping main-actor proxy engine state; it wraps main-actor PersistenceManager methods.
nonisolated struct SpaceRuntimePersistenceClient: @unchecked Sendable {
  var load: (UUID) -> SpaceRuntimeSnapshot?
  var reloadBreakpointRules: (UUID) throws -> [BreakpointRule]
  var reloadMapLocalRules: (UUID) throws -> [MapLocalRule]
  var reloadRewriteRules: (UUID) throws -> [RewriteRule]
  var replaceBreakpointRules: ([BreakpointRule], UUID) throws -> [BreakpointRule]
  var replaceMapLocalRules: ([MapLocalRule], UUID) throws -> [MapLocalRule]
  var replaceRewriteRules: ([RewriteRule], UUID) throws -> [RewriteRule]
  var setMapLocalFileBinding: (String?, UUID, UUID) throws -> MapLocalRule
  var loadMapLocalFileBinding: (UUID, UUID) throws -> String?
  var saveMutedHosts: (UUID, Set<String>) throws -> Void
  var save: (UUID, SpaceRuntimeSnapshot) throws -> Void
  var loadRuleTree: (UUID) throws -> RuleTree = { _ in RuleTree(folders: [], rules: []) }
  var changeRuleTree: (RuleTreeChange, UUID) throws -> Void = { _, _ in }
  var rulesToRemove: (RuleTree.Item, UUID) throws -> RemovedRules = { item, spaceId in
    RemovedRules(item: item, spaceID: spaceId)
  }

  var mapLocalSchemas: (UUID) throws -> [UUID: Data] = { _ in [:] }
  var mapLocalSchema: (UUID) throws -> Data? = { _ in nil }
  var setMapLocalSchemas: ([UUID: Data?], UUID) throws -> Void = { _, _ in }

  static var noop: Self {
    Self(
      load: { _ in nil },
      reloadBreakpointRules: { _ in [] },
      reloadMapLocalRules: { _ in [] },
      reloadRewriteRules: { _ in [] },
      replaceBreakpointRules: { rules, _ in rules },
      replaceMapLocalRules: { rules, _ in rules },
      replaceRewriteRules: { rules, _ in rules },
      setMapLocalFileBinding: { _, _, _ in throw RulePersistenceError.mapLocalRuleUnavailable },
      loadMapLocalFileBinding: { _, _ in throw RulePersistenceError.mapLocalRuleUnavailable },
      saveMutedHosts: { _, _ in },
      save: { _, _ in },
    )
  }
}

nonisolated enum RuleTreeChange: Sendable, Equatable {
  case createFolder(id: UUID, name: String, parentFolderID: UUID?)
  case createAgentFolder(id: UUID)
  case move(RuleTree.Item, toFolder: UUID?, at: Int)
  case place([RulePlacement])
  case renameFolder(id: UUID, name: String)
  case setFolderEnabled(id: UUID, isEnabled: Bool)
  case setDevices([RuleDevice]?, for: RuleTree.Item)
  case delete(RuleTree.Item)
  case insert(RemovedRules)
  case restore(RemovedRules)
}

extension SpaceRuntimePersistenceClient {
  @MainActor
  init(persistence: PersistenceManager?) {
    self.init(
      load: { spaceId in
        MainActor.assumeIsolated {
          guard let persistence else { return nil }
          return SpaceRuntimeSnapshot(
            breakpointRules: persistence.loadBreakpointRules(forSpace: spaceId),
            mapLocalRules: persistence.loadMapLocalRules(forSpace: spaceId),
            mutedHosts: persistence.loadMutedHosts(forSpace: spaceId),
            rewriteRules: persistence.loadRewriteRules(forSpace: spaceId),
          )
        }
      },
      reloadBreakpointRules: { spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { return [] }
          return try persistence.reloadBreakpointRules(forSpace: spaceId)
        }
      },
      reloadMapLocalRules: { spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { return [] }
          return try persistence.reloadMapLocalRules(forSpace: spaceId)
        }
      },
      reloadRewriteRules: { spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { return [] }
          return try persistence.reloadRewriteRules(forSpace: spaceId)
        }
      },
      replaceBreakpointRules: { rules, spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { return rules }
          return try persistence.replaceBreakpointRules(rules, forSpace: spaceId)
        }
      },
      replaceMapLocalRules: { rules, spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { return rules }
          return try persistence.replaceMapLocalRules(rules, forSpace: spaceId)
        }
      },
      replaceRewriteRules: { rules, spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { return rules }
          return try persistence.replaceRewriteRules(rules, forSpace: spaceId)
        }
      },
      setMapLocalFileBinding: { localPath, ruleId, spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { throw RulePersistenceError.mapLocalRuleUnavailable }
          return try persistence.setMapLocalFileBinding(localPath, forRule: ruleId, inSpace: spaceId)
        }
      },
      loadMapLocalFileBinding: { ruleId, spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { throw RulePersistenceError.mapLocalRuleUnavailable }
          return try persistence.loadMapLocalFileBinding(forRule: ruleId, inSpace: spaceId)
        }
      },
      saveMutedHosts: { spaceId, hosts in
        try MainActor.assumeIsolated {
          try persistence?.persistMutedHosts(hosts, forSpace: spaceId)
        }
      },
      save: { spaceId, snapshot in
        try MainActor.assumeIsolated {
          try persistence?.persistMutedHosts(snapshot.mutedHosts, forSpace: spaceId)
        }
      },
      loadRuleTree: { spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { return RuleTree(folders: [], rules: []) }
          return try persistence.loadRuleTree(forSpace: spaceId)
        }
      },
      changeRuleTree: { change, spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { return }
          switch change {
          case let .createFolder(id, name, parentFolderID):
            try persistence.createRuleFolder(id: id, name: name, parentFolderID: parentFolderID, inSpace: spaceId)

          case let .createAgentFolder(id):
            try persistence.createRuleFolder(
              id: id,
              name: RuleTree.agentFolderName,
              parentFolderID: nil,
              isAgentFolder: true,
              inSpace: spaceId,
            )

          case let .move(item, folderID, index):
            try persistence.moveRuleTreeItem(item, toFolder: folderID, at: index, inSpace: spaceId)

          case let .place(placements):
            try persistence.placeRules(placements, inSpace: spaceId)

          case let .renameFolder(id, name):
            try persistence.renameRuleFolder(id: id, name: name, inSpace: spaceId)

          case let .setFolderEnabled(id, isEnabled):
            try persistence.setRuleFolderEnabled(id: id, isEnabled: isEnabled, inSpace: spaceId)

          case let .setDevices(devices, item):
            try persistence.setRuleDevices(devices, for: item, inSpace: spaceId)

          case let .delete(item):
            try persistence.deleteRuleTreeItem(item, inSpace: spaceId)

          case let .insert(rules), let .restore(rules):
            try persistence.restoreRules(rules)
          }
        }
      },
      rulesToRemove: { item, spaceId in
        try MainActor.assumeIsolated {
          guard let persistence else { return RemovedRules(item: item, spaceID: spaceId) }
          return try persistence.rulesToRemove(item, inSpace: spaceId)
        }
      },
      mapLocalSchemas: { spaceId in
        try MainActor.assumeIsolated { try persistence?.mapLocalSchemas(forSpace: spaceId) ?? [:] }
      },
      mapLocalSchema: { ruleId in
        try MainActor.assumeIsolated { try persistence?.mapLocalSchema(forRule: ruleId) }
      },
      setMapLocalSchemas: { schemas, spaceId in
        try MainActor.assumeIsolated { try persistence?.setMapLocalSchemas(schemas, forSpace: spaceId) }
      },
    )
  }
}
