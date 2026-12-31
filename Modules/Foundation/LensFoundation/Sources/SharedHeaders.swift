import Foundation
import ProxyEngine

public nonisolated struct InheritedHeader: Equatable, Sendable, Codable {
  public var name: String
  public var value: String
  public var collectionID: UUID

  public init(name: String, value: String, collectionID: UUID) {
    self.name = name
    self.value = value
    self.collectionID = collectionID
  }
}

public nonisolated enum SharedHeaders {
  static let reservedNames: Set<String> = ["host", "content-length", "transfer-encoding", "connection"]

  public static func isReserved(_ name: String) -> Bool {
    reservedNames.contains(key(name))
  }

  public static func cleaned(_ headers: [OrderedRequestHeader]) -> [OrderedRequestHeader] {
    headers.compactMap { header in
      let name = header.name.trimmingCharacters(in: .whitespaces)
      return name.isEmpty ? nil : OrderedRequestHeader(name: name, value: header.value)
    }
  }

  public static func inherited(
    from lists: [(collectionID: UUID, headers: [OrderedRequestHeader])]
  ) -> [InheritedHeader] {
    var rows = [InheritedHeader]()
    for list in lists {
      let names = Set(list.headers.map { key($0.name) })
      rows.removeAll { names.contains(key($0.name)) }
      rows += list.headers.map {
        InheritedHeader(name: $0.name, value: $0.value, collectionID: list.collectionID)
      }
    }
    return rows
  }

  public static func sharesCredential(_ header: OrderedRequestHeader) -> Bool {
    SensitiveHeaderClassifier.isSensitive(headerName: header.name.trimmingCharacters(in: .whitespaces))
      && !header.value.trimmingCharacters(in: .whitespaces).isEmpty
      && !header.value.contains("{{")
  }

  public static func isOverridden(_ name: String, by own: [String]) -> Bool {
    own.contains { key($0) == key(name) && !key($0).isEmpty }
  }

  public static func rows(
    _ rows: [HeaderField],
    showing stored: [OrderedRequestHeader],
    newID: () -> UUID,
  ) -> [HeaderField] {
    var known = rows.filter(isStored)
    func takeRow(where matches: (HeaderField) -> Bool) -> HeaderField? {
      known.firstIndex(where: matches).map { known.remove(at: $0) }
    }
    var kept = stored.map { header in
      takeRow { key($0.name) == key(header.name) && $0.value == header.value }.map { row in
        row.name.trimmingCharacters(in: .whitespaces) == header.name.trimmingCharacters(in: .whitespaces)
          ? row
          : HeaderField(id: row.id, name: header.name, value: row.value)
      }
    }
    for (index, header) in stored.enumerated() where kept[index] == nil {
      kept[index] = takeRow { key($0.name) == key(header.name) }
        .map { HeaderField(id: $0.id, name: header.name, value: header.value) }
    }
    var shown = zip(stored, kept).map { header, row in
      row ?? HeaderField(id: newID(), name: header.name, value: header.value)
    }
    for (index, row) in rows.enumerated() where !isStored(row) {
      let above = rows[..<index].last { row in shown.contains { $0.id == row.id } }
      let place = above.flatMap { above in shown.firstIndex { $0.id == above.id } }
      shown.insert(row, at: place.map { $0 + 1 } ?? 0)
    }
    return shown
  }

  private static func isStored(_ row: HeaderField) -> Bool {
    !key(row.name).isEmpty && !isReserved(row.name)
  }

  static func key(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespaces).lowercased()
  }
}

nonisolated extension RepeatableRequest {
  public func inheriting(_ inherited: [InheritedHeader]) -> RepeatableRequest {
    inheriting(RequestInheritance(headers: inherited))
  }
}

nonisolated extension CollectionTree {
  public func path(to collectionID: UUID) -> [UUID] {
    guard collection(collectionID) != nil else { return [] }
    var path = [collectionID]
    var current = parent(of: .collection(collectionID))
    while let id = current, !path.contains(id) {
      path.append(id)
      current = parent(of: .collection(id))
    }
    return path.reversed()
  }
}
