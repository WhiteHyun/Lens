import Foundation

nonisolated extension JSONLocation {
  public var jqPath: String {
    let path = components.map { component in
      switch component {
      case let .index(index): "[\(index)]"
      case let .key(key): Self.isPlain(key) ? ".\(key)" : "[\(Self.quoted(key))]"
      }
    }
    .joined()
    return path.hasPrefix(".") ? path : ".\(path)"
  }

  public var name: String {
    let isKey = { (component: Component) in
      if case .key = component {
        true
      } else {
        false
      }
    }
    return components[(components.lastIndex(where: isKey) ?? 0)...].map { component in
      switch component {
      case let .index(index): "[\(index)]"
      case let .key(key): key
      }
    }
    .joined()
  }

  private static func isPlain(_ key: String) -> Bool {
    guard let first = key.utf8.first, !isDigit(first) else { return false }
    return key.utf8.allSatisfy { byte in
      isDigit(byte) || byte == UInt8(ascii: "_")
        || (UInt8(ascii: "a") ... UInt8(ascii: "z")).contains(byte | 0x20)
    }
  }

  private static func isDigit(_ byte: UInt8) -> Bool {
    (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte)
  }

  private static func quoted(_ key: String) -> String {
    let json = try? JSONSerialization.data(withJSONObject: key, options: [.fragmentsAllowed, .withoutEscapingSlashes])
    return json.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\(key)\""
  }
}
