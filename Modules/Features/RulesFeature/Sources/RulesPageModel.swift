import Foundation
import LensFoundation

public nonisolated struct RulesPageModel: Sendable {
  public struct RuleInfo: Sendable, Equatable {
    public var kind: RuleTree.Kind
    public var searchableText: [String]
  }

  public struct Row: Identifiable, Sendable, Equatable {
    public var item: RuleTree.Item
    public var depth: Int
    public var isUnderOffFolder: Bool
    public var ruleCount: Int
    public var isExpanded: Bool

    public var id: RuleTree.Item {
      item
    }
  }

  public let tree: RuleTree
  public let rules: [UUID: RuleInfo]
  public let searchText: String
  public let kind: RuleTree.Kind?
  public let expandedFolders: Set<UUID>
  public let pinnedRuleID: UUID?

  public init(
    tree: RuleTree,
    rules: [UUID: RuleInfo],
    searchText: String = "",
    kind: RuleTree.Kind? = nil,
    expandedFolders: Set<UUID> = [],
    pinnedRuleID: UUID? = nil,
  ) {
    self.tree = tree
    self.rules = rules
    self.searchText = searchText
    self.kind = kind
    self.expandedFolders = expandedFolders
    self.pinnedRuleID = pinnedRuleID
  }

  public var isFiltering: Bool {
    !query.isEmpty || kind != nil
  }

  public var totalRuleCount: Int {
    ruleCount(in: nil)
  }

  public var visibleRuleCount: Int {
    allRuleIDs(in: nil).count { matches($0) }
  }

  public var rows: [Row] {
    var rows = [Row]()
    func visit(_ parent: UUID?, depth: Int, underOff: Bool) {
      for item in tree.items(in: parent) {
        switch item {
        case let .folder(id):
          if isFiltering, !allRuleIDs(in: id).contains(where: matches) {
            continue
          }
          let isExpanded = isFiltering || expandedFolders.contains(id)
          rows.append(Row(
            item: item,
            depth: depth,
            isUnderOffFolder: underOff,
            ruleCount: ruleCount(in: id),
            isExpanded: isExpanded,
          ))
          let isOff = underOff || tree.folder(id)?.isEnabled == false
          if isExpanded {
            visit(id, depth: depth + 1, underOff: isOff)
          } else if let pinnedRuleID, allRuleIDs(in: id).contains(pinnedRuleID) {
            appendRule(pinnedRuleID, depth: depth + 1, underOff: isOff)
          }

        case let .rule(id):
          guard !isFiltering || matches(id) else { continue }
          appendRule(id, depth: depth, underOff: underOff)
        }
      }
    }
    func appendRule(_ id: UUID, depth: Int, underOff: Bool) {
      rows.append(Row(item: .rule(id), depth: depth, isUnderOffFolder: underOff, ruleCount: 0, isExpanded: false))
    }
    visit(nil, depth: 0, underOff: false)
    if let pinnedRuleID, tree.rule(pinnedRuleID) == nil {
      appendRule(pinnedRuleID, depth: 0, underOff: false)
    }
    return rows
  }

  public enum DropPosition: Sendable {
    case before
    case after
    case into
  }

  public struct Move: Sendable, Equatable {
    public var folderID: UUID?
    public var index: Int
  }

  public func canReorder(canEdit: Bool, isEditing: Bool) -> Bool {
    canEdit && !isEditing && !isFiltering
  }

  public func moveUp(_ item: RuleTree.Item) -> Move? {
    let parent = tree.parent(of: item)
    guard let index = tree.items(in: parent).firstIndex(of: item), index > 0 else { return nil }
    return Move(folderID: parent, index: index - 1)
  }

  public func moveDown(_ item: RuleTree.Item) -> Move? {
    let parent = tree.parent(of: item)
    let siblings = tree.items(in: parent)
    guard let index = siblings.firstIndex(of: item), index < siblings.count - 1 else { return nil }
    return Move(folderID: parent, index: index + 1)
  }

  public struct DropTarget: Sendable, Equatable {
    public var row: RuleTree.Item?
    public var position: DropPosition
    public var depth: Int
    public var folderID: UUID?
    public var index: Int
  }

  public func dropTarget(
    over row: Row,
    next: Row?,
    fraction: Double,
    indent: Int,
    moving: [RuleTree.Item],
  ) -> DropTarget? {
    let moving = Set(outermost(moving))
    guard !moving.isEmpty, !moving.contains(row.item) else { return nil }
    var position: DropPosition
    var opensIntoChild = false
    switch row.item {
    case .rule:
      position = fraction < 0.5 ? .before : .after
    case .folder:
      if fraction < 0.25 {
        position = .before
      } else if fraction > 0.75 {
        position = .after
        opensIntoChild = row.isExpanded && (next?.depth ?? 0) > row.depth
      } else {
        position = .into
      }
    }
    switch position {
    case .into:
      guard case let .folder(folderID) = row.item, canReceive(moving, in: folderID) else { return nil }
      let index = tree.items(in: folderID).filter { !moving.contains($0) }.count
      return DropTarget(row: row.item, position: .into, depth: row.depth + 1, folderID: folderID, index: index)

    case .before:
      return slot(next: row.item, depth: row.depth, row: row.item, position: .before, moving: moving)

    case .after:
      if opensIntoChild, case let .folder(folderID) = row.item {
        guard canReceive(moving, in: folderID) else { return nil }
        return DropTarget(row: row.item, position: .after, depth: row.depth + 1, folderID: folderID, index: 0)
      }
      let shallowest = min(row.depth, next?.depth ?? 0)
      let depth = min(row.depth, max(shallowest, indent))
      guard let anchor = ancestor(of: row.item, atDepth: depth, from: row.depth) else { return nil }
      return slot(after: anchor, depth: depth, row: row.item, moving: moving)
    }
  }

  public func dropTargetAtEnd(moving: [RuleTree.Item]) -> DropTarget? {
    let moving = Set(outermost(moving))
    guard !moving.isEmpty else { return nil }
    let index = tree.items(in: nil).filter { !moving.contains($0) }.count
    return DropTarget(row: nil, position: .after, depth: 0, folderID: nil, index: index)
  }

  public func placements(
    _ items: [RuleTree.Item],
    into folderID: UUID?,
    at index: Int,
  ) -> [(item: RuleTree.Item, move: Move)] {
    let items = outermost(items)
    guard canReceive(Set(items), in: folderID) else { return [] }
    let others = tree.items(in: folderID).filter { !items.contains($0) }
    let cut = min(max(index, 0), others.count)
    let final = Array(others[..<cut]) + items + Array(others[cut...])
    var current = tree.items(in: folderID)
    var result = [(item: RuleTree.Item, move: Move)]()
    for item in items {
      current.removeAll { $0 == item }
      let rank = final.firstIndex(of: item) ?? 0
      let position = current.count { (final.firstIndex(of: $0) ?? .max) < rank }
      current.insert(item, at: position)
      result.append((item, Move(folderID: folderID, index: position)))
    }
    return result
  }

  public func outermost(_ items: [RuleTree.Item]) -> [RuleTree.Item] {
    let set = Set(items)
    var result = [RuleTree.Item]()
    func visit(_ parent: UUID?) {
      for item in tree.items(in: parent) {
        if set.contains(item) {
          result.append(item)
        } else if case let .folder(id) = item {
          visit(id)
        }
      }
    }
    visit(nil)
    return result
  }

  private func canReceive(_ moving: Set<RuleTree.Item>, in folderID: UUID?) -> Bool {
    guard let folderID else { return true }
    return !moving.contains { item in
      guard case let .folder(id) = item else { return false }
      return id == folderID || tree.folder(folderID, isInside: id)
    }
  }

  private func ancestor(of item: RuleTree.Item, atDepth depth: Int, from itemDepth: Int) -> RuleTree.Item? {
    var current = item
    for _ in 0 ..< max(itemDepth - depth, 0) {
      guard let parent = tree.parent(of: current) else { return nil }
      current = .folder(parent)
    }
    return current
  }

  private func slot(
    next item: RuleTree.Item,
    depth: Int,
    row: RuleTree.Item,
    position: DropPosition,
    moving: Set<RuleTree.Item>,
  ) -> DropTarget? {
    let parent = tree.parent(of: item)
    guard canReceive(moving, in: parent) else { return nil }
    let siblings = tree.items(in: parent).filter { !moving.contains($0) }
    guard let index = siblings.firstIndex(of: item) else { return nil }
    return DropTarget(row: row, position: position, depth: depth, folderID: parent, index: index)
  }

  private func slot(
    after anchor: RuleTree.Item,
    depth: Int,
    row: RuleTree.Item,
    moving: Set<RuleTree.Item>,
  ) -> DropTarget? {
    guard !moving.contains(anchor) else { return nil }
    let parent = tree.parent(of: anchor)
    guard canReceive(moving, in: parent) else { return nil }
    let siblings = tree.items(in: parent).filter { !moving.contains($0) }
    guard let index = siblings.firstIndex(of: anchor) else { return nil }
    return DropTarget(row: row, position: .after, depth: depth, folderID: parent, index: index + 1)
  }

  public func move(_ item: RuleTree.Item, into folderID: UUID?, at index: Int? = nil) -> Move? {
    if case let .folder(moving) = item, let folderID, tree.folder(folderID, isInside: moving) {
      return nil
    }
    let count = tree.items(in: folderID).filter { $0 != item }.count
    return Move(folderID: folderID, index: min(index ?? count, count))
  }

  private var query: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func matches(_ ruleID: UUID) -> Bool {
    if ruleID == pinnedRuleID {
      return true
    }
    guard let info = rules[ruleID] else { return false }
    if let kind, info.kind != kind {
      return false
    }
    return query.isEmpty || info.searchableText.contains { $0.localizedCaseInsensitiveContains(query) }
  }

  private func allRuleIDs(in folderID: UUID?) -> [UUID] {
    tree.items(in: folderID).flatMap { item -> [UUID] in
      switch item {
      case let .folder(id): allRuleIDs(in: id)
      case let .rule(id): [id]
      }
    }
  }

  private func ruleCount(in folderID: UUID?) -> Int {
    allRuleIDs(in: folderID).count
  }
}

enum RuleRowTitle {
  static func short(_ title: String, folderTitle: String?, method: String?, status: Int?) -> String {
    var rest = Substring(title)
    if
      let folderTitle, !folderTitle.isEmpty, rest.hasPrefix(folderTitle),
      rest.dropFirst(folderTitle.count).first.map(separators.contains) ?? true {
      rest = nonEmpty(rest.dropFirst(folderTitle.count).drop(while: separators.contains)) ?? rest
    } else if let method {
      let prefix = method.uppercased() + " "
      if rest.hasPrefix(prefix) {
        rest = nonEmpty(rest.dropFirst(prefix.count)) ?? rest
      }
    }
    if let status, rest.hasPrefix("\(status) ") {
      rest = nonEmpty(rest.dropFirst("\(status) ".count)) ?? rest
    }
    return String(rest)
  }

  private static let separators: Set<Character> = [" ", "→", "-", ">", ":", "·"]

  private static func nonEmpty(_ text: Substring) -> Substring? {
    let trimmed = text.drop { $0 == " " }
    return trimmed.isEmpty ? nil : trimmed
  }
}
