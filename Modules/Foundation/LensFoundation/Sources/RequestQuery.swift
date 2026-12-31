import Foundation

public nonisolated struct RequestQuery: Equatable, Sendable {
  public nonisolated enum Spelling: Equatable, Sendable {
    case template
    case held
    case form
  }

  public nonisolated struct Row: Equatable, Identifiable, Sendable {
    public let id: Int
    public var enabled = true
    public var key: String
    public var value: String
    private let original: String?
    private let spelling: Spelling

    init(id: Int, raw: String? = nil, spelling: Spelling) {
      self.id = id
      self.spelling = spelling
      original = raw
      let pair = Self.parts(raw ?? "")
      key = Self.decoded(pair.0, spelling)
      value = Self.decoded(pair.1, spelling)
    }

    private static func parts(_ raw: String) -> (String, String) {
      guard let i = raw.firstIndex(of: "=") else { return (raw, "") }
      return (String(raw[..<i]), String(raw[raw.index(after: i)...]))
    }

    private static func decoded(_ raw: String, _ spelling: Spelling) -> String {
      let text = spelling == .form ? RequestForm.decoded(raw) : raw.removingPercentEncoding
      return text ?? raw
    }

    private func encoded(_ value: String, preserving raw: String) -> String {
      if Self.decoded(raw, spelling).hasSameBytes(as: value) {
        return raw
      }
      return switch spelling {
      case .template: RequestFieldEncoding.query.template(value)
      case .held: HeldSpelling(raw).respelled(as: value)
      case .form: RequestFieldEncoding.form.template(value)
      }
    }

    public var component: String? {
      enabled ? text : nil
    }

    var text: String? {
      guard original != nil || !key.isEmpty || !value.isEmpty else { return nil }
      let pair = Self.parts(original ?? "")
      let name = encoded(key, preserving: pair.0)
      if let original, !original.contains("="), value.isEmpty {
        return name
      }
      return name + "=" + encoded(value, preserving: pair.1)
    }
  }

  private let spelling: Spelling
  private var path = ""
  private var fragment = ""
  private var emptyQuery = false
  private var nextID = 0
  public var rows: [Row] = []

  public init(_ address: String, spelling: Spelling = .template) {
    self.spelling = spelling
    replace(with: address)
  }

  public var address: String {
    let components = rows.compactMap(\.component)
    let query = components.isEmpty && !emptyQuery ? "" : "?" + components.joined(separator: "&")
    return path + query + fragment
  }

  public mutating func append() {
    rows.append(Row(id: nextID, spelling: spelling))
    nextID += 1
  }

  public var unchecked: [UncheckedRows.Pair] {
    rows.unchecked
  }

  public mutating func putBack(_ pairs: [UncheckedRows.Pair]) {
    rows.putBack(pairs, spelling: spelling, nextID: &nextID)
  }

  public mutating func paste(_ fields: [PastedField], into id: Row.ID) {
    rows.paste(fields, into: id, spelling: spelling, nextID: &nextID) { $0 == "#" || $0.isWhitespace }
  }

  public mutating func replace(with address: String) {
    guard !address.hasSameBytes(as: self.address) else { return }
    let hash = address.firstIndex(of: "#") ?? address.endIndex
    let base = address[..<hash]
    fragment = String(address[hash...])
    let q = base.firstIndex(of: "?") ?? hash
    path = String(base[..<q])
    let query = base[q...].dropFirst()
    emptyQuery = q != hash && query.isEmpty
    rows.replacePairs(with: query, spelling: spelling, nextID: &nextID)
  }
}

nonisolated extension [RequestQuery.Row] {
  mutating func replacePairs(
    with pairs: some StringProtocol,
    spelling: RequestQuery.Spelling,
    nextID: inout Int,
  ) {
    let parts = pairs.isEmpty ? [] : pairs.split(separator: "&", omittingEmptySubsequences: false).map { String($0) }
    var index = 0
    self = compactMap { old in
      guard let component = old.component else { return old }
      guard index < parts.count else { return nil }
      defer { index += 1 }
      return component.hasSameBytes(as: parts[index])
        ? old
        : RequestQuery.Row(id: old.id, raw: parts[index], spelling: spelling)
    }
    for part in parts.dropFirst(index) {
      append(RequestQuery.Row(id: nextID, raw: part, spelling: spelling))
      nextID += 1
    }
  }

  mutating func paste(
    _ fields: [PastedField],
    into id: RequestQuery.Row.ID,
    spelling: RequestQuery.Spelling,
    nextID: inout Int,
    isForeign: (Character) -> Bool,
  ) {
    paste(fields, into: id) { id, field in
      let isSpelled = field.component?.contains(where: isForeign) == false
      var row = RequestQuery.Row(id: id ?? nextID, raw: isSpelled ? field.component : nil, spelling: spelling)
      if id == nil {
        nextID += 1
      }
      if !isSpelled {
        row.key = field.name
        row.value = field.value
      }
      return row
    }
  }
}

private nonisolated struct HeldSpelling {
  private let characters: [(scalar: Unicode.Scalar, spelling: String)]
  private let hasLiteralPlus: Bool

  init(_ raw: String) {
    hasLiteralPlus = raw.contains("+")
    let scalars = Array(raw.unicodeScalars)
    guard raw.removingPercentEncoding != nil else {
      characters = scalars.map { ($0, String($0)) }
      return
    }
    var characters = [(Unicode.Scalar, String)]()
    var index = 0
    while index < scalars.count {
      guard scalars[index] == "%" else {
        characters.append((scalars[index], String(scalars[index])))
        index += 1
        continue
      }
      var escapes = String.UnicodeScalarView()
      var decoded: Unicode.Scalar?
      while decoded == nil, index + 3 <= scalars.count {
        escapes.append(contentsOf: scalars[index ..< index + 3])
        index += 3
        decoded = String(escapes).removingPercentEncoding?.unicodeScalars.first
      }
      guard let decoded else { break }
      characters.append((decoded, String(escapes)))
    }
    self.characters = characters
  }

  func respelled(as text: String) -> String {
    let typed = Array(text.unicodeScalars)
    let prefix = zip(characters, typed).prefix { $0.scalar == $1 }.count
    let suffix = zip(characters.dropFirst(prefix).reversed(), typed.dropFirst(prefix).reversed())
      .prefix { $0.scalar == $1 }.count
    let middle = String(String.UnicodeScalarView(typed[prefix ..< typed.count - suffix]))
    let encoded = RequestFieldEncoding.query.encode(middle)
    return characters.prefix(prefix).map(\.spelling).joined()
      + (hasLiteralPlus ? encoded.replacingOccurrences(of: "%2B", with: "+") : encoded)
      + characters.suffix(suffix).map(\.spelling).joined()
  }
}

nonisolated extension String {
  public func hasSameBytes(as other: String) -> Bool {
    let inMemory = utf8.withContiguousStorageIfAvailable { bytes in
      other.utf8.withContiguousStorageIfAvailable { others in
        guard bytes.count == others.count else { return false }
        guard let first = bytes.baseAddress, let second = others.baseAddress else { return true }
        return memcmp(first, second, bytes.count) == 0
      }
    }
    return inMemory.flatMap(\.self) ?? utf8.elementsEqual(other.utf8)
  }
}
