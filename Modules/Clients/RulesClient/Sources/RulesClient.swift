import APISpecKit
import Dependencies
import DependenciesMacros
import Foundation
import LensFoundation
import ModelCodeKit
import ProxyEngine

public struct RulesSnapshot: Equatable, Sendable {
  public var spaceId: UUID = Space.defaultID
  public var breakpoints: [BreakpointRule] = []
  public var mapLocal: [MapLocalRule] = []
  public var rewrite: [RewriteRule] = []
  public var inactiveRuleIDs: Set<UUID> = []
  public var isBreakpointArmed = false
  public var tree: RuleTree = .init(folders: [], rules: [])
  public var mapLocalMatchCounts: [UUID: MapLocalMatchCount] = [:]

  public var localSwitches = false

  public init(
    spaceId: UUID = Space.defaultID,
    localSwitches: Bool = false,
    breakpoints: [BreakpointRule] = [],
    mapLocal: [MapLocalRule] = [],
    rewrite: [RewriteRule] = [],
    inactiveRuleIDs: Set<UUID> = [],
    isBreakpointArmed: Bool = false,
    tree: RuleTree = RuleTree(folders: [], rules: []),
    mapLocalMatchCounts: [UUID: MapLocalMatchCount] = [:],
  ) {
    self.spaceId = spaceId
    self.localSwitches = localSwitches
    self.breakpoints = breakpoints
    self.mapLocal = mapLocal
    self.rewrite = rewrite
    self.inactiveRuleIDs = inactiveRuleIDs
    self.isBreakpointArmed = isBreakpointArmed
    self.tree = tree
    self.mapLocalMatchCounts = mapLocalMatchCounts
  }

  public func matchesUsed(by rule: MapLocalRule) -> Int {
    guard let limit = rule.matchLimit, let count = mapLocalMatchCounts[rule.id], count.limit == limit else { return 0 }
    return max(0, count.used)
  }

  public func matchesLeft(for rule: MapLocalRule) -> Int? {
    rule.matchLimit.map { max(0, $0 - matchesUsed(by: rule)) }
  }
}

extension RulesSnapshot {
  public func rivals(of rule: MapLocalRule, chosenAhead: [RuleDevice]? = nil) -> Set<UUID> {
    guard rule.matchLimit == nil else { return [] }
    let folder = tree.parent(of: .rule(rule.id))
    let method = rule.matchMethod?.uppercased()
    let devices = tree.contains(.rule(rule.id)) ? deviceIDs(of: rule.id) : chosenAhead.map { Set($0.map(\.id)) }
    return Set(mapLocal.filter { other in
      other.id != rule.id
        && other.isEnabled
        && other.matchLimit == nil
        && other.matchPattern == rule.matchPattern
        && other.matchMode == rule.matchMode
        && other.matchMethod?.uppercased() == method
        && tree.parent(of: .rule(other.id)) == folder
        && deviceIDs(of: other.id) == devices
    }.map(\.id))
  }

  private func deviceIDs(of ruleID: UUID) -> Set<TrafficClientID>? {
    tree.devices(of: .rule(ruleID)).map { Set($0.map(\.id)) }
  }

  public func rivalsSwitchedOff(bySaving rule: MapLocalRule, chosenAhead: [RuleDevice]? = nil) -> Set<UUID> {
    let before = mapLocal.first { $0.id == rule.id }
    let answeredEveryMatch = before.map { $0.isEnabled && $0.matchLimit == nil } ?? false
    guard rule.isEnabled, !answeredEveryMatch else { return [] }
    return rivals(of: rule, chosenAhead: chosenAhead)
  }

  public func mapLocalRule(
    ahead ruleID: UUID,
    url: String,
    method: String,
    sentBy sender: TrafficClientID = .unknown,
  ) -> MapLocalRule? {
    guard
      let index = mapLocal.firstIndex(where: { $0.id == ruleID }),
      answers(mapLocal[index], url: url, method: method, sentBy: sender)
    else { return nil }
    return mapLocal[..<index].first {
      $0.matchLimit == nil && answers($0, url: url, method: method, sentBy: sender)
    }
  }

  private func answers(_ rule: MapLocalRule, url: String, method: String, sentBy sender: TrafficClientID) -> Bool {
    guard rule.isEnabled, !inactiveRuleIDs.contains(rule.id), rule.hasValidResponseSource else { return false }
    guard deviceIDs(of: rule.id)?.contains(sender) ?? true else { return false }
    if let expected = rule.matchMethod, !expected.isEmpty, expected.uppercased() != method.uppercased() {
      return false
    }
    guard let pattern = rule.matchPattern, !pattern.isEmpty else { return true }
    return PatternMatcher.matches(fullURL: url, pattern: pattern, mode: rule.matchMode)
  }
}

extension RulesSnapshot {
  public func canSwitch(with access: SpaceAccess) -> Bool {
    access.canPersistWorkspaceChanges || (access == .viewer && localSwitches)
  }

  public func isRuleOn(_ id: UUID) -> Bool? {
    if let rule = breakpoints.first(where: { $0.id == id }) {
      return rule.isEnabled
    }
    if let rule = mapLocal.first(where: { $0.id == id }) {
      return rule.isEnabled && !rule.needsLocalFile
    }
    return rewrite.first { $0.id == id }?.isEnabled
  }

  public mutating func setRuleEnabled(_ id: UUID, _ isEnabled: Bool) -> RuleTree.Kind? {
    if let index = breakpoints.firstIndex(where: { $0.id == id }) {
      guard breakpoints[index].isEnabled != isEnabled else { return nil }
      breakpoints[index].isEnabled = isEnabled
      return .breakpoint
    }
    if let index = mapLocal.firstIndex(where: { $0.id == id }) {
      guard mapLocal[index].isEnabled != isEnabled else { return nil }
      let switchedOff = isEnabled ? rivals(of: mapLocal[index]) : []
      mapLocal[index].isEnabled = isEnabled
      for other in mapLocal.indices where switchedOff.contains(mapLocal[other].id) {
        mapLocal[other].isEnabled = false
      }
      return .mapLocal
    }
    if let index = rewrite.firstIndex(where: { $0.id == id }) {
      guard rewrite[index].isEnabled != isEnabled else { return nil }
      rewrite[index].isEnabled = isEnabled
      return .rewrite
    }
    return nil
  }
}

extension MapLocalRule {
  public var needsLocalFile: Bool {
    responseSource == .localFile && localPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}

public struct RulesFile: Equatable, Sendable {
  public var name: String
  public var data: Data

  public init(name: String, data: Data) {
    self.name = name
    self.data = data
  }
}

public enum RulesImport: Equatable, Sendable {
  case failed(String)
  case imported(folderID: UUID)
}

public enum RuleDraft: Equatable, Sendable {
  case breakpoint(BreakpointRule)
  case mapLocal(MapLocalRule)
  case rewrite(RewriteRule)

  public var kind: RuleTree.Kind {
    switch self {
    case .breakpoint: .breakpoint
    case .mapLocal: .mapLocal
    case .rewrite: .rewrite
    }
  }

  public static func upserting<Rule: Identifiable>(_ rule: Rule, into rules: [Rule], isNew: Bool) -> [Rule]?
    where Rule.ID == UUID {
    var rules = rules
    if let index = rules.firstIndex(where: { $0.id == rule.id }) {
      rules[index] = rule
    } else if isNew {
      rules.append(rule)
    } else {
      return nil
    }
    return rules
  }

  public func keepingSwitch(in rules: RulesSnapshot) -> Self {
    switch self {
    case var .breakpoint(rule):
      if let saved = rules.breakpoints.first(where: { $0.id == rule.id }) {
        rule.isEnabled = saved.isEnabled
      }
      return .breakpoint(rule)

    case var .mapLocal(rule):
      if let saved = rules.mapLocal.first(where: { $0.id == rule.id }) {
        rule.isEnabled = saved.isEnabled
      }
      return .mapLocal(rule)

    case var .rewrite(rule):
      if let saved = rules.rewrite.first(where: { $0.id == rule.id }) {
        rule.isEnabled = saved.isEnabled
      }
      return .rewrite(rule)
    }
  }
}

public struct SavedRule: Equatable, Sendable {
  public var switchedOff: [UUID: String]

  public init(switchedOff: [UUID: String] = [:]) {
    self.switchedOff = switchedOff
  }
}

public enum SpaceExit: Equatable, Sendable {
  case switchSpace(UUID)
  case quit
}

@DependencyClient
public struct RulesClient: Sendable {
  public var snapshots: @MainActor @Sendable () -> AsyncStream<RulesSnapshot> = { .finished }
  public var setBreakpointsArmed: @MainActor @Sendable (_ isArmed: Bool) -> Void
  public var setRuleEnabled: @MainActor @Sendable (_ id: UUID, _ isEnabled: Bool, _ spaceId: UUID) async -> Void
  public var saveRule: @MainActor @Sendable (
    _ draft: RuleDraft,
    _ isNew: Bool,
    _ spaceId: UUID,
  ) async -> SavedRule? = { _, _, _ in nil }

  public var mapLocalRule: @MainActor @Sendable (_ id: UUID, _ spaceId: UUID) -> MapLocalRule? = { _, _ in nil }
  public var mapLocalRuleAhead: @MainActor @Sendable (
    _ ruleID: UUID,
    _ url: String,
    _ method: String,
    _ sender: TrafficClientID,
  ) -> MapLocalRule? = { _, _, _, _ in nil }

  public var delete: @MainActor @Sendable (_ item: RuleTree.Item, _ spaceId: UUID) async -> Bool = { _, _ in false }

  public var duplicateRule: @MainActor @Sendable (_ id: UUID, _ spaceId: UUID) async -> UUID? = { _, _ in nil }

  public var setMapLocalFile: @MainActor @Sendable (_ path: String?, _ ruleID: UUID, _ spaceId: UUID) -> Bool = { _, _, _ in
    false
  }

  public var createFolder: @MainActor @Sendable (_ id: UUID, _ name: String, _ parentID: UUID?) async -> Bool = { _, _, _ in
    false
  }

  public var renameFolder: @MainActor @Sendable (_ id: UUID, _ name: String) async -> Bool = { _, _ in false }
  public var setFolderEnabled: @MainActor @Sendable (_ id: UUID, _ isEnabled: Bool) async -> Bool = { _, _ in false }
  public var setDevices: @MainActor @Sendable (_ devices: [RuleDevice]?, _ item: RuleTree.Item) async -> Bool = { _, _ in
    false
  }

  public var deviceChoices: @MainActor @Sendable () async -> RuleDeviceChoices = { .init() }

  public var deleteFolder: @MainActor @Sendable (_ id: UUID) async -> Bool = { _ in false }
  public var move: @MainActor @Sendable (_ item: RuleTree.Item, _ folderID: UUID?, _ index: Int) async -> Bool = { _, _, _ in
    false
  }

  public var resetMatchCounts: @MainActor @Sendable (_ ruleIDs: Set<UUID>) -> Void

  public var chooseLocalFile: @MainActor @Sendable () -> String?
  public var exportFile: @MainActor @Sendable (_ folderID: UUID?) -> RulesFile?
  public var importFile: @MainActor @Sendable (_ data: Data, _ name: String) async -> RulesImport = { _, _ in .failed("") }
  public var mapLocalSchemas: @MainActor @Sendable (_ spaceId: UUID) -> [UUID: ModelSchema] = { _ in [:] }
  public var mapLocalSchema: @MainActor @Sendable (_ ruleId: UUID) -> ModelSchema? = { _ in nil }
  public var applySpecImport: @MainActor @Sendable (
    _ changes: APISpecImportChanges,
    _ spaceId: UUID,
    _ progress: @escaping @Sendable (APISpecImportProgress) async -> Void,
  ) async -> String?
  public var leave: @MainActor @Sendable (_ exit: SpaceExit) -> Void
  public var stay: @MainActor @Sendable (_ exit: SpaceExit) -> Void
  public var showPage: @MainActor @Sendable (_ exit: SpaceExit) -> Void
}

extension RulesClient: TestDependencyKey {
  public static let testValue: RulesClient = .init()
}

extension DependencyValues {
  public var rules: RulesClient {
    get { self[RulesClient.self] }
    set { self[RulesClient.self] = newValue }
  }
}
