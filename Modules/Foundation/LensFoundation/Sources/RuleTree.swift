import Foundation
import ProxyEngine

public nonisolated struct RulePlacement: Codable, Equatable, Hashable, Sendable {
  public var ruleID: UUID
  public var folderID: UUID

  public init(ruleID: UUID, folderID: UUID) {
    self.ruleID = ruleID
    self.folderID = folderID
  }
}

public nonisolated struct RuleTree: Sendable {
  public enum Kind: Sendable {
    case mapLocal
    case rewrite
    case breakpoint
  }

  public struct Rule: Sendable, Equatable {
    public var id: UUID
    public var kind: Kind
    public var folderID: UUID?
    public var sortOrder: Int
    public var isEnabled: Bool
    public var devices: [RuleDevice]?

    public init(
      id: UUID,
      kind: Kind,
      folderID: UUID? = nil,
      sortOrder: Int,
      isEnabled: Bool = true,
      devices: [RuleDevice]? = nil,
    ) {
      self.id = id
      self.kind = kind
      self.folderID = folderID
      self.sortOrder = sortOrder
      self.isEnabled = isEnabled
      self.devices = devices
    }
  }

  public struct Folder: Sendable, Equatable {
    public var id: UUID
    public var parentFolderID: UUID?
    public var name: String
    public var sortOrder: Int
    public var isEnabled: Bool
    public var isAgentFolder: Bool
    public var createdAt: Double
    public var devices: [RuleDevice]?

    public init(
      id: UUID,
      parentFolderID: UUID? = nil,
      name: String = "",
      sortOrder: Int,
      isEnabled: Bool = true,
      isAgentFolder: Bool = false,
      createdAt: Double = 0,
      devices: [RuleDevice]? = nil,
    ) {
      self.id = id
      self.parentFolderID = parentFolderID
      self.name = name
      self.sortOrder = sortOrder
      self.isEnabled = isEnabled
      self.isAgentFolder = isAgentFolder
      self.createdAt = createdAt
      self.devices = devices
    }
  }

  public struct AppliedRule: Sendable, Equatable {
    public var id: UUID
    public var isActive: Bool

    public init(id: UUID, isActive: Bool) {
      self.id = id
      self.isActive = isActive
    }
  }

  private enum Node {
    case folder(Folder)
    case rule(Rule)

    var item: Item {
      switch self {
      case let .folder(folder): .folder(folder.id)
      case let .rule(rule): .rule(rule.id)
      }
    }

    var key: (sortOrder: Int, id: UUID) {
      switch self {
      case let .folder(folder): (folder.sortOrder, folder.id)
      case let .rule(rule): (rule.sortOrder, rule.id)
      }
    }
  }

  public enum Item: Hashable, Sendable, Codable {
    case folder(UUID)
    case rule(UUID)
  }

  private let ordered: [(rule: Rule, foldersEnabled: Bool)]
  private let children: [UUID?: [Item]]
  private let hierarchy: FolderHierarchy
  private let foldersByID: [UUID: Folder]
  private let rulesByID: [UUID: Rule]

  public init(folders: [Folder], rules: [Rule]) {
    let hierarchy = FolderHierarchy(folders.map { ($0.id, $0.parentFolderID) })
    var nodes = [UUID?: [Node]]()
    for folder in folders {
      nodes[hierarchy.parent(of: folder.id), default: []].append(.folder(folder))
    }
    for rule in rules {
      nodes[hierarchy.resolved(rule.folderID), default: []].append(.rule(rule))
    }
    for key in nodes.keys {
      nodes[key]?.sort { FolderHierarchy.precedes($0.key, $1.key) }
    }

    var ordered = [(rule: Rule, foldersEnabled: Bool)]()
    func visit(_ parent: UUID?, enabled: Bool) {
      for node in nodes[parent] ?? [] {
        switch node {
        case let .folder(folder): visit(folder.id, enabled: enabled && folder.isEnabled)
        case let .rule(rule): ordered.append((rule, enabled))
        }
      }
    }
    visit(nil, enabled: true)
    self.ordered = ordered
    children = nodes.mapValues { $0.map(\.item) }
    self.hierarchy = hierarchy
    foldersByID = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    rulesByID = Dictionary(rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let agentFolderID = folders
      .filter(\.isAgentFolder)
      .min { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }?
      .id
    self.agentFolderID = agentFolderID
    if let agentFolderID {
      var inside = Set<UUID>()
      func collect(_ parent: UUID) {
        for case let node in nodes[parent] ?? [] {
          switch node {
          case let .folder(folder): collect(folder.id)
          case let .rule(rule): inside.insert(rule.id)
          }
        }
      }
      collect(agentFolderID)
      agentRuleIDs = inside
    } else {
      agentRuleIDs = []
    }
  }

  public func appliedRules(_ kind: Kind) -> [AppliedRule] {
    ordered
      .filter { $0.rule.kind == kind }
      .map { AppliedRule(id: $0.rule.id, isActive: $0.foldersEnabled && $0.rule.isEnabled) }
  }

  public func foldersAreOn(above ruleID: UUID) -> Bool {
    ordered.first { $0.rule.id == ruleID }?.foldersEnabled ?? true
  }

  public func items(in folderID: UUID?) -> [Item] {
    children[folderID] ?? []
  }

  public let agentFolderID: UUID?

  public let agentRuleIDs: Set<UUID>

  public var folderIDs: [UUID] {
    foldersByID.keys.sorted { $0.uuidString < $1.uuidString }
  }

  public func nextSortOrder(in folderID: UUID?) -> Int {
    (items(in: folderID).compactMap(sortOrder(of:)).max() ?? -1) + 1
  }

  public func sortOrder(of item: Item) -> Int? {
    switch item {
    case let .folder(id): foldersByID[id]?.sortOrder
    case let .rule(id): rulesByID[id]?.sortOrder
    }
  }

  public func folder(_ id: UUID) -> Folder? {
    foldersByID[id]
  }

  public func rule(_ id: UUID) -> Rule? {
    rulesByID[id]
  }

  public func contains(_ item: Item) -> Bool {
    switch item {
    case let .folder(id): foldersByID[id] != nil
    case let .rule(id): rulesByID[id] != nil
    }
  }

  public func parent(of item: Item) -> UUID? {
    switch item {
    case let .folder(id): hierarchy.parent(of: id)
    case let .rule(id): hierarchy.resolved(rulesByID[id]?.folderID)
    }
  }

  public func folderPath(ofRule id: UUID) -> String? {
    parent(of: .rule(id)).map(path(ofFolder:))
  }

  public func path(ofFolder id: UUID) -> String {
    var names = [String]()
    var current: UUID? = id
    while let folderID = current {
      names.insert(foldersByID[folderID]?.name ?? "", at: 0)
      current = hierarchy.parent(of: folderID)
    }
    return names.joined(separator: "/")
  }

  public func folder(_ folderID: UUID, isInside ancestor: UUID) -> Bool {
    hierarchy.folder(folderID, isInside: ancestor)
  }
}

nonisolated extension RuleTree: Equatable {
  public static func == (lhs: RuleTree, rhs: RuleTree) -> Bool {
    lhs.foldersByID == rhs.foldersByID && lhs.rulesByID == rhs.rulesByID
  }
}

nonisolated extension RuleTree {
  public func ruleIDs(inFolder folderID: UUID) -> [UUID] {
    items(in: folderID).flatMap { item -> [UUID] in
      switch item {
      case let .folder(id): ruleIDs(inFolder: id)
      case let .rule(id): [id]
      }
    }
  }

  public func folderIDs(inFolder folderID: UUID) -> [UUID] {
    items(in: folderID).flatMap { item -> [UUID] in
      guard case let .folder(id) = item else { return [] }
      return [id] + folderIDs(inFolder: id)
    }
  }
}

extension RuleTree {
  public nonisolated static let agentFolderName = "Agent changes"
}
