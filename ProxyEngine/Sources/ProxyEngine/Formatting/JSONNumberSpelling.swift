import Foundation

public struct JSONNumberSpelling: Sendable {
  private let mark: [UInt8] = .init("\(UInt64.random(in: .min ... .max)):".utf8)

  public init() {
  }

  public func protecting(_ json: Data) -> Data {
    json.withUnsafeBytes { text in
      guard !text.prefix(4).contains(0) else { return json }
      var result = Data()
      var copied = 0
      var index = 0
      while index < text.count {
        switch text[index] {
        case UInt8(ascii: "\""):
          index = Self.end(ofStringAt: index, in: text)

        case UInt8(ascii: "-"), UInt8(ascii: "0") ... UInt8(ascii: "9"):
          let end = Self.end(ofNumberAt: index, in: text)
          if Self.isRespelled(text[index ..< end]), !Self.isName(before: end, in: text) {
            result.append(contentsOf: text[copied ..< index])
            result.append(UInt8(ascii: "\""))
            result.append(contentsOf: mark)
            result.append(contentsOf: text[index ..< end])
            result.append(UInt8(ascii: "\""))
            copied = end
          }
          index = end

        default:
          index += 1
        }
      }
      guard copied > 0 else { return json }
      result.append(contentsOf: text[copied...])
      return result
    }
  }

  public func restoring(_ json: Data) -> Data {
    let opening = [UInt8(ascii: "\"")] + mark
    return json.withUnsafeBytes { text in
      guard let start = text.baseAddress else { return json }
      var result = Data()
      var copied = 0
      while let found = memmem(start + copied, text.count - copied, opening, opening.count) {
        let number = start.distance(to: UnsafeRawPointer(found)) + opening.count
        guard let end = text[number...].firstIndex(of: UInt8(ascii: "\"")) else { break }
        result.append(contentsOf: text[copied ..< number - opening.count])
        result.append(contentsOf: text[number ..< end])
        copied = end + 1
      }
      guard copied > 0 else { return json }
      result.append(contentsOf: text[copied...])
      return result
    }
  }

  public func number(_ string: String) -> String? {
    string.utf8.starts(with: mark) ? String(string.dropFirst(mark.count)) : nil
  }

  private static func end(ofStringAt start: Int, in text: UnsafeRawBufferPointer) -> Int {
    var index = start + 1
    while index < text.count {
      switch text[index] {
      case UInt8(ascii: "\\"): index += 2
      case UInt8(ascii: "\""): return index + 1
      default: index += 1
      }
    }
    return text.count
  }

  private static func end(ofNumberAt start: Int, in text: UnsafeRawBufferPointer) -> Int {
    var index = start + 1
    while index < text.count {
      switch text[index] {
      case UInt8(ascii: "0") ... UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "e"), UInt8(ascii: "E"),
           UInt8(ascii: "+"), UInt8(ascii: "-"):
        index += 1
      default: return index
      }
    }
    return text.count
  }

  private static func isName(before end: Int, in text: UnsafeRawBufferPointer) -> Bool {
    let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
    return text[end...].first { !whitespace.contains($0) } == UInt8(ascii: ":")
  }

  private static func isRespelled(_ number: Slice<UnsafeRawBufferPointer>) -> Bool {
    var rest = number
    func take(_ bytes: UInt8...) -> Bool {
      guard let first = rest.first, bytes.contains(first) else { return false }
      rest.removeFirst()
      return true
    }
    func digits() -> Int {
      let count = rest.prefix { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }.count
      rest.removeFirst(count)
      return count
    }
    let isNegative = take(UInt8(ascii: "-"))
    let startsWithZero = rest.first == UInt8(ascii: "0")
    let whole = digits()
    guard whole == 1 || (whole > 1 && !startsWithZero) else { return false }
    var isRespelled = whole > 18 || (isNegative && startsWithZero)
    if take(UInt8(ascii: ".")) {
      guard digits() > 0 else { return false }
      isRespelled = true
    }
    if take(UInt8(ascii: "e"), UInt8(ascii: "E")) {
      _ = take(UInt8(ascii: "+"), UInt8(ascii: "-"))
      guard digits() > 0 else { return false }
      isRespelled = true
    }
    return isRespelled && rest.isEmpty
  }
}
