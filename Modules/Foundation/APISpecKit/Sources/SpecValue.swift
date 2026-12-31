import Foundation

public indirect enum SpecValue: Sendable, Equatable {
  case null
  case bool(Bool)
  case int(Int)
  case double(Double)
  case string(String)
  case array([SpecValue])
  case object([Member])

  public struct Member: Sendable, Equatable {
    public var key: String
    public var value: SpecValue

    public init(_ key: String, _ value: SpecValue) {
      self.key = key
      self.value = value
    }
  }

  public subscript(key: String) -> SpecValue? {
    guard case let .object(members) = self else { return nil }
    return members.first { $0.key == key }?.value
  }

  public var members: [Member] {
    guard case let .object(members) = self else { return [] }
    return members
  }

  public var items: [SpecValue] {
    guard case let .array(items) = self else { return [] }
    return items
  }

  public var string: String? {
    guard case let .string(string) = self else { return nil }
    return string
  }

  public var text: String? {
    switch self {
    case let .string(string): string
    case let .int(int): String(int)
    case let .double(double): Self.number(double)
    case let .bool(bool): bool ? "true" : "false"
    case .null,
         .array,
         .object: nil
    }
  }

  public var isObject: Bool {
    if case .object = self {
      return true
    }
    return false
  }

  public func value(atPointer pointer: String) -> SpecValue? {
    guard !pointer.isEmpty else { return self }
    guard pointer.hasPrefix("/") else { return nil }
    var current = self
    for raw in pointer.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
      let token = (raw.removingPercentEncoding ?? String(raw))
        .replacingOccurrences(of: "~1", with: "/")
        .replacingOccurrences(of: "~0", with: "~")
      switch current {
      case .object:
        guard let next = current[token] else { return nil }
        current = next

      case let .array(items):
        guard let index = Int(token), items.indices.contains(index) else { return nil }
        current = items[index]

      default:
        return nil
      }
    }
    return current
  }
}

extension SpecValue {
  public var jsonText: String {
    var output = ""
    write(to: &output, indent: 0)
    return output
  }

  private func write(to output: inout String, indent: Int) {
    switch self {
    case .null:
      output += "null"

    case let .bool(bool):
      output += bool ? "true" : "false"

    case let .int(int):
      output += String(int)

    case let .double(double):
      output += Self.number(double)

    case let .string(string):
      output += Self.quoted(string)

    case let .array(items):
      guard !items.isEmpty else {
        output += "[]"
        return
      }
      let inner = String(repeating: "  ", count: indent + 1)
      output += "[\n"
      for (index, item) in items.enumerated() {
        output += inner
        item.write(to: &output, indent: indent + 1)
        output += index == items.count - 1 ? "\n" : ",\n"
      }
      output += String(repeating: "  ", count: indent) + "]"

    case let .object(members):
      guard !members.isEmpty else {
        output += "{}"
        return
      }
      let inner = String(repeating: "  ", count: indent + 1)
      output += "{\n"
      for (index, member) in members.enumerated() {
        output += inner + Self.quoted(member.key) + ": "
        member.value.write(to: &output, indent: indent + 1)
        output += index == members.count - 1 ? "\n" : ",\n"
      }
      output += String(repeating: "  ", count: indent) + "}"
    }
  }

  private static func number(_ double: Double) -> String {
    guard double.isFinite else { return "null" }
    if double == double.rounded(), abs(double) < 1e15 {
      return String(Int(double))
    }
    return String(double)
  }

  private static func quoted(_ string: String) -> String {
    var output = "\""
    for scalar in string.unicodeScalars {
      switch scalar {
      case "\"": output += "\\\""
      case "\\": output += "\\\\"
      case "\n": output += "\\n"
      case "\r": output += "\\r"
      case "\t": output += "\\t"
      case "\u{08}": output += "\\b"
      case "\u{0C}": output += "\\f"
      default:
        if scalar.value < 0x20 {
          output += String(format: "\\u%04x", scalar.value)
        } else {
          output.unicodeScalars.append(scalar)
        }
      }
    }
    return output + "\""
  }
}
