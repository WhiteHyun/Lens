import Foundation
import LensFoundation
import SidebarUI

struct OutlineLayout: Equatable {
  struct Place: Identifiable, Equatable {
    var row: CollectionsOutline.Row
    var span: Range<CGFloat>
    var top: CGFloat

    var id: CollectionTree.Item {
      row.item
    }
  }

  struct Card: Identifiable, Equatable {
    var id: CollectionTree.Item
    var top: CGFloat
    var height: CGFloat
  }

  private(set) var places: [Place] = []
  private(set) var cards: [Card] = []

  init(_ rows: [CollectionsOutline.Row]) {
    var y: CGFloat = 0
    for row in rows {
      let insets = SidebarMetrics.groupInsets(expanded: row.isOnCard, first: row.startsGroup, last: row.closesGroup)
      let span = y ..< y + insets.top + SidebarMetrics.rowHeight + insets.bottom
      places.append(Place(row: row, span: span, top: y + insets.top))
      if row.startsGroup, row.isExpanded {
        cards.append(Card(id: row.item, top: y + SidebarMetrics.groupSpacing, height: 0))
      }
      if row.endsGroup, let last = cards.indices.last {
        cards[last].height = span.upperBound - cards[last].top
      }
      y = span.upperBound
    }
  }

  func top(of item: CollectionTree.Item) -> CGFloat? {
    places.first { $0.id == item }?.top
  }
}

extension CollectionsOutline.Row {
  var isOnCard: Bool {
    depth > 0 || isExpanded
  }

  var startsGroup: Bool {
    depth == 0
  }

  var closesGroup: Bool {
    endsGroup || !isOnCard
  }
}

struct OutlineDrag: Equatable {
  struct Target: Equatable {
    var move: CollectionsOutline.Move
    var gap: Gap?
  }

  struct Gap: Equatable {
    var index: Int
    var depth: Int
  }

  private struct Slot: Equatable {
    var end: CGFloat
    var target: Target
  }

  private static let endHeight: CGFloat = 8

  let item: CollectionTree.Item
  let home: Target
  private(set) var target: Target
  private(set) var held: [CollectionsOutline.Row]
  private(set) var layout: OutlineLayout

  private let others: [CollectionsOutline.Row]
  private let slots: [Slot]
  private var homeSpan: Range<CGFloat>?

  init?(_ item: CollectionTree.Item, in rows: [CollectionsOutline.Row], tree: CollectionTree) {
    guard let start = rows.firstIndex(where: { $0.item == item }) else { return nil }
    let end = rows[(start + 1)...].firstIndex { $0.depth <= rows[start].depth } ?? rows.endIndex
    let parent = tree.parent(of: item)
    let home = Target(
      move: .init(collectionID: parent, index: tree.items(in: parent).firstIndex(of: item) ?? 0),
      gap: Gap(index: start, depth: rows[start].depth),
    )
    let others = Self.closingGroups(Array(rows[..<start] + rows[end...]))
    self.item = item
    self.home = home
    self.others = others
    target = home
    held = Array(rows[start ..< end])
    layout = OutlineLayout(rows)
    slots = Self.slots(for: item, among: others, tree: tree)
    homeSpan = layout.places[start].span
  }

  var receiver: CollectionTree.Item? {
    target.move.collectionID.map(CollectionTree.Item.collection)
  }

  var closedReceiver: UUID? {
    target.gap == nil ? target.move.collectionID : nil
  }

  var joinsCard: Bool {
    target.gap.map { $0.depth > 0 } ?? false
  }

  var holdsCard: Bool {
    held[0].isExpanded && !joinsCard
  }

  var restingTop: CGFloat {
    layout.top(of: item) ?? receiver.flatMap { layout.top(of: $0) } ?? 0
  }

  mutating func point(at y: CGFloat) -> Bool {
    if let homeSpan {
      guard !homeSpan.contains(y) else { return false }
      self.homeSpan = nil
    }
    return aim(at: slots.first { y < $0.end }?.target ?? home)
  }

  mutating func returnHome() {
    homeSpan = nil
    _ = aim(at: home)
  }

  func over(_ rows: [CollectionsOutline.Row], tree: CollectionTree, pointer y: CGFloat) -> Self? {
    guard var drag = Self(item, in: rows, tree: tree) else { return nil }
    if homeSpan == nil {
      drag.homeSpan = nil
    }
    _ = drag.point(at: y)
    return drag
  }

  private mutating func aim(at next: Target) -> Bool {
    guard next != target else { return false }
    target = next
    let depth = next.gap?.depth ?? (others.first { $0.item == receiver }?.depth ?? -1) + 1
    let shift = depth - held[0].depth
    for index in held.indices {
      held[index].depth += shift
    }
    var rows = others
    if let gap = next.gap {
      rows.insert(contentsOf: held, at: gap.index)
    }
    layout = OutlineLayout(Self.closingGroups(rows))
    return true
  }

  static func closingGroups(_ rows: [CollectionsOutline.Row]) -> [CollectionsOutline.Row] {
    var rows = rows
    var isOpen = false
    for index in rows.indices {
      if rows[index].startsGroup {
        isOpen = rows[index].isExpanded
      }
      let next = index + 1
      rows[index].endsGroup = isOpen && (next == rows.endIndex || rows[next].startsGroup)
    }
    return rows
  }

  private static func slots(
    for item: CollectionTree.Item,
    among others: [CollectionsOutline.Row],
    tree: CollectionTree,
  ) -> [Slot] {
    let isRequest =
      if case .request = item {
        true
      } else {
        false
      }
    let places = OutlineLayout(others).places
    var slots = [Slot]()
    var path: [(id: UUID?, count: Int)] = [(nil, 0)]

    func leave(to depth: Int, at index: Int, from y: CGFloat, room: CGFloat) -> Bool {
      let count = path.count - 1 - depth
      guard count > 0 else { return false }
      let height = min(endHeight, room / CGFloat(count + 1))
      for step in 1 ... count {
        let collection = path.removeLast()
        slots.append(Slot(end: y + height * CGFloat(step), target: Target(
          move: .init(collectionID: collection.id, index: collection.count),
          gap: Gap(index: index, depth: path.count),
        )))
      }
      return true
    }

    for (index, place) in places.enumerated() {
      let row = place.row
      let id: UUID? =
        if case let .collection(id) = row.item {
          id
        } else {
          nil
        }
      let lowered = row.startsGroup && row.isExpanded ? SidebarMetrics.cardInset : 0
      let middle = id == nil ? place.span.upperBound : place.top - lowered + SidebarMetrics.rowHeight / 2
      let start = place.span.lowerBound
      let left = leave(to: row.depth, at: index, from: start, room: middle - start)
      let parent = path[path.count - 1]
      if parent.id != nil || !isRequest {
        slots.append(Slot(end: middle, target: Target(
          move: .init(collectionID: parent.id, index: parent.count),
          gap: Gap(index: index, depth: row.depth),
        )))
      } else if left {
        slots[slots.count - 1].end = middle
      }
      path[path.count - 1].count += 1
      guard let id else { continue }
      if row.isExpanded {
        slots.append(Slot(end: place.span.upperBound, target: Target(
          move: .init(collectionID: id, index: 0),
          gap: Gap(index: index + 1, depth: row.depth + 1),
        )))
        path.append((id, 0))
      } else {
        slots.append(Slot(end: place.span.upperBound, target: Target(
          move: .init(collectionID: id, index: tree.items(in: id).count { $0 != item }),
          gap: nil,
        )))
      }
    }

    _ = leave(to: 0, at: places.count, from: places.last?.span.upperBound ?? 0, room: .infinity)
    if !isRequest {
      slots.append(Slot(end: .infinity, target: Target(
        move: .init(collectionID: nil, index: path[0].count),
        gap: Gap(index: places.count, depth: 0),
      )))
    }
    if !slots.isEmpty {
      slots[slots.count - 1].end = .infinity
    }
    return slots
  }
}
