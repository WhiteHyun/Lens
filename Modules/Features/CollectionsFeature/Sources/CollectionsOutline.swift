import Foundation
import LensDatabase
import LensFoundation

public struct CollectionsOutline: Sendable {
  struct Row: Identifiable, Sendable, Equatable {
    var item: CollectionTree.Item
    var depth: Int
    var requestCount: Int
    var isExpanded: Bool
    var endsGroup = false
    var matchedAddress: String?

    var selection: CollectionsSelection {
      switch item {
      case let .collection(id): .collection(id)
      case let .request(id): .request(id)
      }
    }

    var id: CollectionTree.Item {
      item
    }
  }

  let tree: CollectionTree
  let requests: [UUID: [String]]
  let searchText: String
  var expandedCollections: Set<UUID>

  init(
    tree: CollectionTree,
    requests: [UUID: [String]],
    searchText: String = "",
    expandedCollections: Set<UUID> = [],
  ) {
    self.tree = tree
    self.requests = requests
    self.searchText = searchText
    self.expandedCollections = expandedCollections
  }

  var isFiltering: Bool {
    !query.isEmpty
  }

  var rows: [Row] {
    var rows = [Row]()
    func visit(_ parent: UUID, depth: Int, showAll: Bool) {
      for item in tree.items(in: parent) {
        append(item, depth: depth, showAll: showAll)
      }
    }
    func append(_ item: CollectionTree.Item, depth: Int, showAll: Bool) {
      switch item {
      case let .collection(id):
        let nameMatches = showAll || nameMatches(id)
        guard nameMatches || containsMatch(id) else { return }
        let isExpanded = isFiltering || expandedCollections.contains(id)
        rows.append(Row(
          item: item,
          depth: depth,
          requestCount: tree.requestIDs(in: id).count,
          isExpanded: isExpanded,
        ))
        if isExpanded {
          visit(id, depth: depth + 1, showAll: nameMatches)
          if depth == 0 {
            rows[rows.endIndex - 1].endsGroup = true
          }
        }

      case let .request(id):
        guard showAll || matches(id) else { return }
        rows.append(Row(
          item: item,
          depth: depth,
          requestCount: 0,
          isExpanded: false,
          matchedAddress: showAll ? nil : matchedAddress(of: id),
        ))
      }
    }
    for item in tree.items(in: nil) {
      append(item, depth: 0, showAll: !isFiltering)
    }
    return rows
  }

  func collapsedAncestor(of request: UUID) -> UUID? {
    guard !isFiltering else { return nil }
    return tree.containingFolders(of: .request(request)).last { !expandedCollections.contains($0) }
  }

  public struct Move: Sendable, Equatable {
    public var collectionID: UUID?
    public var index: Int

    public init(collectionID: UUID?, index: Int) {
      self.collectionID = collectionID
      self.index = index
    }
  }

  func canReorder(canEdit: Bool) -> Bool {
    canEdit && !isFiltering
  }

  func moveUp(_ item: CollectionTree.Item) -> Move? {
    let parent = tree.parent(of: item)
    guard let index = tree.items(in: parent).firstIndex(of: item), index > 0 else { return nil }
    return Move(collectionID: parent, index: index - 1)
  }

  func moveDown(_ item: CollectionTree.Item) -> Move? {
    let parent = tree.parent(of: item)
    let siblings = tree.items(in: parent)
    guard let index = siblings.firstIndex(of: item), index < siblings.count - 1 else { return nil }
    return Move(collectionID: parent, index: index + 1)
  }

  func move(_ item: CollectionTree.Item, into collectionID: UUID?, at index: Int? = nil) -> Move? {
    switch item {
    case let .collection(moving):
      if let collectionID, tree.collection(collectionID, isInside: moving) {
        return nil
      }

    case .request:
      if collectionID == nil {
        return nil
      }
    }
    let count = tree.items(in: collectionID).filter { $0 != item }.count
    return Move(collectionID: collectionID, index: min(index ?? count, count))
  }

  private var query: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func matches(_ requestID: UUID) -> Bool {
    query.isEmpty || (requests[requestID] ?? []).contains { $0.localizedStandardContains(query) }
  }

  private func matchedAddress(of requestID: UUID) -> String? {
    guard
      let fields = requests[requestID], let address = fields.last,
      !fields.dropLast().contains(where: { $0.localizedStandardContains(query) })
    else { return nil }
    return Self.part(of: address, matching: query)
  }

  static func part(of address: String, matching query: String) -> String {
    func isDelimiter(_ character: Character) -> Bool {
      "/?#".contains(character)
    }
    var rest = address[...]
    if let scheme = address.range(of: "://"), !address[..<scheme.lowerBound].contains(where: isDelimiter) {
      rest = address[scheme.upperBound...]
    }
    let pathStart = rest.firstIndex(where: isDelimiter) ?? rest.endIndex
    let target = rest[pathStart...]
    let path = target.prefix { $0 != "?" }
    let parts = [path, target, rest[..<pathStart], rest]
    return String(parts.first { $0.localizedStandardContains(query) } ?? address[...])
  }

  private func nameMatches(_ collectionID: UUID) -> Bool {
    tree.collection(collectionID)?.name.localizedStandardContains(query) == true
  }

  private func containsMatch(_ collectionID: UUID) -> Bool {
    tree.requestIDs(in: collectionID).contains(where: matches)
      || tree.collectionIDs(in: collectionID).contains(where: nameMatches)
  }
}

extension CollectionTree {
  func containingFolders(of item: Item) -> [UUID] {
    var path = [UUID]()
    var visited = Set<UUID>()
    var current = parent(of: item)
    while let id = current, visited.insert(id).inserted {
      path.append(id)
      current = parent(of: .collection(id))
    }
    return path
  }
}
