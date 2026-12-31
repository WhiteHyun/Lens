import Foundation

public nonisolated struct RequestForm: Equatable, Sendable {
  public nonisolated enum Problem: Equatable, Sendable {
    case document
    case lineBreaks
    case notUTF8
    case tooLong
  }

  static let longest = 100_000

  public var rows: [RequestQuery.Row] = []
  private var nextID = 0

  public init(_ text: String = "") {
    replace(with: text)
  }

  public var text: String {
    rows.compactMap(\.component).joined(separator: "&")
  }

  public mutating func append() {
    rows.append(RequestQuery.Row(id: nextID, spelling: .form))
    nextID += 1
  }

  public var unchecked: [UncheckedRows.Pair] {
    rows.unchecked
  }

  public mutating func putBack(_ pairs: [UncheckedRows.Pair]) {
    rows.putBack(pairs, spelling: .form, nextID: &nextID)
  }

  public mutating func paste(_ fields: [PastedField], into id: RequestQuery.Row.ID) {
    rows.paste(fields, into: id, spelling: .form, nextID: &nextID) { $0.isWhitespace }
  }

  public mutating func replace(with text: String) {
    guard !text.hasSameBytes(as: self.text) else { return }
    rows.replacePairs(with: text, spelling: .form, nextID: &nextID)
  }

  public static func problem(in text: String) -> Problem? {
    let start = text.drop(while: \.isWhitespace)
    if let first = start.first, "{[<".contains(first), !start.hasPrefix("{{") {
      return .document
    }
    if text.utf8.contains(where: { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }) {
      return .lineBreaks
    }
    guard text.utf8.count <= longest else { return .tooLong }
    let pairs = text.split(separator: "&", omittingEmptySubsequences: false)
    guard pairs.count <= PastedFields.limit else { return .tooLong }
    return pairs.contains { decoded($0) == nil } ? .notUTF8 : nil
  }

  static func decoded(_ raw: some StringProtocol) -> String? {
    var bytes = [UInt8]()
    var rest = Array(raw.utf8)[...]
    while let byte = rest.popFirst() {
      switch byte {
      case UInt8(ascii: "+"):
        bytes.append(UInt8(ascii: " "))

      case UInt8(ascii: "%"):
        let digits = rest.prefix(2).compactMap { Character(UnicodeScalar($0)).hexDigitValue }
        if digits.count == 2 {
          bytes.append(UInt8(digits[0] * 16 + digits[1]))
          rest = rest.dropFirst(2)
        } else {
          bytes.append(byte)
        }

      default:
        bytes.append(byte)
      }
    }
    return String(validating: bytes, as: UTF8.self)
  }
}
