import Foundation

nonisolated struct TeamJSONEdits: Equatable {
  private struct Edit: Hashable {
    let slot: Int
    let bytes: Data
  }

  private let base: Data
  private let slots: [Range<Int>]
  private var edits: Set<Edit> = []

  init?(base: String) {
    self.base = Data(base.utf8)
    guard let ranges = Self.values(in: self.base) else { return nil }
    slots = ranges
  }

  func applying(_ text: String) -> Self? {
    let next = Data(text.utf8)
    guard let ranges = Self.values(in: next), ranges.count == slots.count else { return nil }
    var result = self
    var previous = 0
    var current = 0
    for (slot, pair) in zip(slots, ranges).enumerated() {
      let (before, after) = pair
      guard base[previous ..< before.lowerBound] == next[current ..< after.lowerBound] else { return nil }
      if base[before] != next[after] {
        result.edits.insert(Edit(slot: slot, bytes: Data(next[after])))
      }
      previous = before.upperBound
      current = after.upperBound
    }
    guard base[previous...] == next[current...] else { return nil }
    return result
  }

  func joined(with other: Self) -> Self? {
    guard base == other.base else { return nil }
    var result = self
    result.edits.formUnion(other.edits)
    return result
  }

  var resolved: String? {
    var values = [Int: Data]()
    for edit in edits {
      guard values.updateValue(edit.bytes, forKey: edit.slot) == nil else { return nil }
    }
    var bytes = Data()
    var offset = 0
    for (index, range) in slots.enumerated() {
      guard let value = values[index] else { continue }
      bytes.append(base[offset ..< range.lowerBound])
      bytes.append(value)
      offset = range.upperBound
    }
    bytes.append(base[offset...])
    return String(data: bytes, encoding: .utf8)
  }

  private static func values(in data: Data) -> [Range<Int>]? {
    guard data.count <= 262_144, (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil
    else { return nil }
    var result = [Range<Int>]()
    var index = 0
    while index < data.count {
      let start = index
      let byte = data[index]
      index += 1
      switch byte {
      case 0x22:
        while index < data.count {
          let character = data[index]
          index += 1
          if character == 0x22 {
            break
          }
          if character == 0x5C {
            index += 1
          }
        }
        guard index <= data.count else { return nil }
        var lookahead = index
        while lookahead < data.count, data[lookahead] <= 0x20 {
          lookahead += 1
        }
        if lookahead < data.count, data[lookahead] == 0x3A {
          continue
        }

      case 0x2D, 0x30 ... 0x39, 0x74, 0x66, 0x6E:
        while index < data.count, data[index] > 0x20, data[index] != 0x2C, data[index] != 0x5D, data[index] != 0x7D {
          index += 1
        }

      default:
        continue
      }
      result.append(start ..< index)
    }
    return result
  }
}
