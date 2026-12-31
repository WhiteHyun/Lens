import SwiftUI

nonisolated struct FormBody: Equatable, Sendable {
  static let longest = 100_000

  let fields: [URLQueryItem]

  init?(_ body: Data) {
    guard body.count <= Self.longest, body.contains(UInt8(ascii: "=")) else { return nil }
    guard let first = body.first(where: { $0 > UInt8(ascii: " ") }), !"{[<".utf8.contains(first) else { return nil }
    var fields = [URLQueryItem]()
    for field in body.split(separator: UInt8(ascii: "&")) {
      let equals = field.firstIndex(of: UInt8(ascii: "="))
      guard let name = Self.text(of: field[..<(equals ?? field.endIndex)]) else { return nil }
      var value: String?
      if let equals {
        value = Self.text(of: field[field.index(after: equals)...])
        guard value != nil else { return nil }
      }
      fields.append(URLQueryItem(name: name, value: value))
    }
    self.fields = fields
  }

  var rows: [KVRow] {
    KVRow.plainRows(fields.map { ($0.name, $0.value ?? "") })
  }

  private static func text(of encoded: Data) -> String? {
    var bytes = [UInt8]()
    bytes.reserveCapacity(encoded.count)
    var rest = encoded.makeIterator()
    while let byte = rest.next() {
      switch byte {
      case UInt8(ascii: "+"):
        bytes.append(UInt8(ascii: " "))

      case UInt8(ascii: "%"):
        guard let high = hexDigit(rest.next()), let low = hexDigit(rest.next()) else { return nil }
        bytes.append(high << 4 | low)

      default:
        bytes.append(byte)
      }
    }
    return String(bytes: bytes, encoding: .utf8)
  }

  private static func hexDigit(_ byte: UInt8?) -> UInt8? {
    guard let byte, let digit = Character(UnicodeScalar(byte)).hexDigitValue else { return nil }
    return UInt8(digit)
  }
}

struct FormRows: View {
  let rows: [KVRow]
  let transactionID: UUID

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(rows) { row in
          KVRowView(
            row: row,
            transactionID: transactionID,
            isRevealed: false,
            variableKind: nil,
            toggleReveal: {
            },
          )
        }
      }
      .padding(.vertical, 4)
    }
  }
}
