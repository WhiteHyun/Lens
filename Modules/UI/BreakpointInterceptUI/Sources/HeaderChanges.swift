import LensFoundation

struct HeaderChanges {
  private(set) var struck: Set<EditableHeader.ID> = []
  private(set) var added: [String] = []

  init(from rows: [EditableHeader], to sent: [(String, String)]) {
    let difference = sent.difference(from: rows.map { ($0.name, $0.value) }) {
      $0.0.hasSameBytes(as: $1.0) && $0.1.hasSameBytes(as: $1.1)
    }
    for change in difference {
      switch change {
      case let .remove(offset, _, _):
        struck.insert(rows[offset].id)
      case let .insert(_, header, _):
        added.append("\(header.0): \(header.1)")
      }
    }
  }
}
