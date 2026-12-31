import Foundation
import LensFoundation

struct HeldAddress: Equatable {
  private let held: String
  private var query: RequestQuery

  init(_ held: String) {
    self.held = held
    query = RequestQuery(held, spelling: .held)
  }

  var text: String {
    get { query.address }
    set { query.replace(with: newValue) }
  }

  var rows: [RequestQuery.Row] {
    get { query.rows }
    set { query.rows = newValue }
  }

  mutating func appendRow() {
    query.append()
  }

  var sent: String {
    let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !typed.isEmpty, !typed.hasSameBytes(as: held) else { return held }
    return encoded(needsSlash(typed) ? "/" + typed : typed)
  }

  var isEdited: Bool {
    !sent.hasSameBytes(as: held)
  }

  private func needsSlash(_ typed: String) -> Bool {
    guard held.hasPrefix("/"), !typed.hasPrefix("/"), typed != "*" else { return false }
    return !typed.prefix { !"/?#".contains($0) }.hasSuffix(":")
  }

  private func encoded(_ typed: String) -> String {
    let printable: ClosedRange<Unicode.Scalar> = "!" ... "~"
    guard !typed.unicodeScalars.allSatisfy(printable.contains) else { return typed }
    let unencoded = Set(held.unicodeScalars)
    return typed.unicodeScalars.reduce(into: "") { encoded, scalar in
      let stands = printable.contains(scalar) || unencoded.contains(scalar)
      encoded += (stands ? nil : String(scalar).addingPercentEncoding(withAllowedCharacters: [])) ?? String(scalar)
    }
  }
}
