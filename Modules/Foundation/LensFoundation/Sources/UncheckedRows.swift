import Foundation

public nonisolated struct UncheckedRows: Codable, Equatable, Sendable {
  public nonisolated struct Pair: Codable, Equatable, Sendable {
    public var position: Int
    public var text: String

    public init(position: Int, text: String) {
      self.position = position
      self.text = text
    }

    public func decoded(_ spelling: RequestQuery.Spelling) -> (name: String, value: String) {
      let row = RequestQuery.Row(id: 0, raw: text, spelling: spelling)
      return (row.key, row.value)
    }
  }

  public nonisolated struct Header: Codable, Equatable, Sendable {
    public var position: Int
    public var name: String
    public var value: String

    public init(position: Int, name: String, value: String) {
      self.position = position
      self.name = name
      self.value = value
    }
  }

  public var parameters: [Pair]
  public var headers: [Header]
  public var fields: [Pair]

  public init(parameters: [Pair] = [], headers: [Header] = [], fields: [Pair] = []) {
    self.parameters = parameters
    self.headers = headers
    self.fields = fields
  }

  public var isEmpty: Bool {
    parameters.isEmpty && headers.isEmpty && fields.isEmpty
  }
}

nonisolated extension [RequestQuery.Row] {
  var unchecked: [UncheckedRows.Pair] {
    var kept = [UncheckedRows.Pair]()
    var position = 0
    for row in self {
      guard let text = row.text, row.enabled || !row.key.isEmpty || !row.value.isEmpty else { continue }
      if !row.enabled {
        kept.append(UncheckedRows.Pair(position: position, text: text))
      }
      position += 1
    }
    return kept
  }

  mutating func putBack(
    _ pairs: [UncheckedRows.Pair],
    spelling: RequestQuery.Spelling,
    nextID: inout Int,
  ) {
    for pair in pairs {
      var row = RequestQuery.Row(id: nextID, raw: pair.text, spelling: spelling)
      nextID += 1
      row.enabled = false
      insert(row, at: Swift.min(Swift.max(pair.position, 0), count))
    }
  }
}

nonisolated extension [HeaderField] {
  public var unchecked: [UncheckedRows.Header] {
    var kept = [UncheckedRows.Header]()
    var position = 0
    for header in self {
      guard !header.name.isEmpty || !header.enabled && !header.value.isEmpty else { continue }
      if !header.enabled {
        kept.append(UncheckedRows.Header(position: position, name: header.name, value: header.value))
      }
      position += 1
    }
    return kept
  }

  public mutating func putBack(_ headers: [UncheckedRows.Header], id: () -> UUID) {
    for header in headers {
      let row = HeaderField(id: id(), name: header.name, value: header.value, enabled: false)
      insert(row, at: Swift.min(Swift.max(header.position, 0), count))
    }
  }
}
