import Foundation

public nonisolated struct RowSwap<Row: Identifiable> {
  struct Placed {
    let row: Row
    let index: Int
    let above: Row.ID?
    let below: Row.ID?

    func index(in rows: [Row]) -> Int {
      if let above, let index = rows.firstIndex(where: { $0.id == above }) {
        return index + 1
      }
      if let below, let index = rows.firstIndex(where: { $0.id == below }) {
        return index
      }
      return min(index, rows.count)
    }
  }

  public let outgoing: [Row.ID]
  private let placed: [Placed]

  public var incoming: [Row] {
    placed.map(\.row)
  }

  public init(from present: [Row], backTo past: [Row]) where Row: Equatable {
    let presentRows = Dictionary(present.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let pastRows = Dictionary(past.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    outgoing = present.filter { pastRows[$0.id] != $0 }.map(\.id)
    placed = past.enumerated().filter { presentRows[$1.id] != $1 }.map { index, row in
      Placed(
        row: row,
        index: index,
        above: index > 0 ? past[index - 1].id : nil,
        below: index + 1 < past.count ? past[index + 1].id : nil,
      )
    }
  }

  public func apply(to rows: inout [Row]) {
    let outgoing = Set(outgoing)
    rows.removeAll { outgoing.contains($0.id) }
    for coming in placed where !rows.contains(where: { $0.id == coming.row.id }) {
      rows.insert(coming.row, at: coming.index(in: rows))
    }
  }
}

extension RowSwap.Placed: Equatable where Row: Equatable {
}

extension RowSwap.Placed: Sendable where Row: Sendable, Row.ID: Sendable {
}

extension RowSwap: Equatable where Row: Equatable {
}

extension RowSwap: Sendable where Row: Sendable, Row.ID: Sendable {
}

nonisolated extension Array where Element: Identifiable {
  public subscript<Part>(row id: Element.ID, part: WritableKeyPath<Element, Part>, gone gone: Part) -> Part {
    get { first { $0.id == id }?[keyPath: part] ?? gone }
    set {
      guard let index = firstIndex(where: { $0.id == id }) else { return }
      self[index][keyPath: part] = newValue
    }
  }

  public mutating func paste(
    _ fields: [PastedField],
    into id: Element.ID,
    row: (Element.ID?, PastedField) -> Element,
  ) {
    guard let index = firstIndex(where: { $0.id == id }), !fields.isEmpty else { return }
    let rows = fields.enumerated().map { place, field in row(place == 0 ? id : nil, field) }
    replaceSubrange(index ... index, with: rows)
  }
}
