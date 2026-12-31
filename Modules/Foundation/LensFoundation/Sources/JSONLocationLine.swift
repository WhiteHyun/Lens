import Foundation

nonisolated extension JSONLocation {
  public init?(ofLine number: Int, inPrettyJSON lines: [String]) {
    guard lines.indices.contains(number), let start = Self.layout(of: lines[number]), !start.isClosing else { return nil }
    var line = number
    var indent = start.indent
    var way = [Component]()
    while indent > 0 {
      var container: (line: Int, indent: Int)?
      var index = 0
      var above = line - 1
      while above >= 0 {
        if let other = Self.layout(of: lines[above]) {
          if other.indent < indent {
            container = (above, other.indent)
            break
          }
          if other.indent == indent, !other.isClosing {
            index += 1
          }
        }
        above -= 1
      }
      guard let container else { return nil }
      switch lines[container.line].utf8.last {
      case UInt8(ascii: "["):
        way.append(.index(index))

      case UInt8(ascii: "{"):
        guard let member = Self.member(of: lines[line].dropFirst(indent)) else { return nil }
        way.append(.key(member.key))

      default:
        return nil
      }
      (line, indent) = container
    }
    guard !way.isEmpty else { return nil }
    self.init(way.reversed())
  }

  public func nearestLine(
    inPrettyJSON lines: [String],
    isCancelled: () -> Bool = { false },
  ) -> (line: Int, depth: Int)? {
    var line = 0
    for (depth, component) in components.enumerated() {
      guard lines.indices.contains(line) else { return (line, depth) }
      switch Self.line(of: component, inContainerAt: line, of: lines, isCancelled: isCancelled) {
      case let .found(next): line = next
      case .absent: return (line, depth)
      case .cancelled: return nil
      }
    }
    return (line, components.count)
  }

  private enum Search {
    case found(Int)
    case absent
    case cancelled
  }

  private static func line(
    of component: Component,
    inContainerAt container: Int,
    of lines: [String],
    isCancelled: () -> Bool,
  ) -> Search {
    guard let outer = layout(of: lines[container]) else { return .absent }
    let isArray: Bool
    switch lines[container].utf8.last {
    case UInt8(ascii: "["): isArray = true
    case UInt8(ascii: "{"): isArray = false
    default: return .absent
    }
    var index = 0
    var number = container + 1
    while number < lines.count {
      if number.isMultiple(of: 4096), isCancelled() {
        return .cancelled
      }
      defer { number += 1 }
      guard let inner = layout(of: lines[number]) else { continue }
      if inner.indent <= outer.indent {
        return .absent
      }
      guard inner.indent == outer.indent + 2, !inner.isClosing else { continue }
      switch component {
      case let .index(wanted):
        guard isArray else { return .absent }
        if index == wanted {
          return .found(number)
        }
        index += 1

      case let .key(wanted):
        guard !isArray else { return .absent }
        if member(of: lines[number].dropFirst(inner.indent))?.key == wanted {
          return .found(number)
        }
      }
    }
    return .absent
  }

  public static func layout(of line: String) -> (indent: Int, isClosing: Bool)? {
    var indent = 0
    for unit in line.utf8 {
      if unit == UInt8(ascii: " ") {
        indent += 1
        continue
      }
      return (indent, unit == UInt8(ascii: "}") || unit == UInt8(ascii: "]"))
    }
    return nil
  }
}

nonisolated extension JSONLocation {
  public init?(atOffset offset: Int, inJSON text: String) {
    var text = text
    let way = text.withUTF8 { Self.way(toOffset: offset, in: $0) }
    guard !way.isEmpty else { return nil }
    self.init(way)
  }

  private enum Member {
    case element(Int)
    case named(Range<Int>)
    case unnamed
  }

  private static func way(toOffset offset: Int, in bytes: UnsafeBufferPointer<UInt8>) -> [Component] {
    var open = [Member]()
    var index = 0
    var unit = 0
    while index < bytes.count, unit <= offset {
      let isPassed = unit < offset
      var end = index + 1
      switch bytes[index] {
      case UInt8(ascii: "{") where isPassed:
        open.append(.unnamed)

      case UInt8(ascii: "[") where isPassed:
        open.append(.element(0))

      case UInt8(ascii: "}"), UInt8(ascii: "]"):
        _ = open.popLast()

      case UInt8(ascii: ",") where isPassed:
        if let member = open.popLast() {
          open.append(Self.member(after: member))
        }

      case UInt8(ascii: "\""):
        end = Self.end(ofStringAt: index, in: bytes)
        if case .unnamed? = open.last {
          open[open.count - 1] = .named(index ..< end)
        }

      default:
        break
      }
      while index < end {
        if bytes[index] & 0xC0 != 0x80 {
          unit += bytes[index] >= 0xF0 ? 2 : 1
        }
        index += 1
      }
    }
    return Self.components(of: open, in: bytes)
  }

  private static func member(after member: Member) -> Member {
    guard case let .element(index) = member else { return .unnamed }
    return .element(index + 1)
  }

  private static func end(ofStringAt start: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Int {
    var index = start + 1
    while index < bytes.count {
      switch bytes[index] {
      case UInt8(ascii: "\\"): index += 2
      case UInt8(ascii: "\""): return index + 1
      default: index += 1
      }
    }
    return bytes.count
  }

  private static func components(of open: [Member], in bytes: UnsafeBufferPointer<UInt8>) -> [Component] {
    var way = [Component]()
    for member in open {
      switch member {
      case let .element(index):
        way.append(.index(index))

      case let .named(name):
        let literal = Data(bytes[name])
        guard
          let key = try? JSONSerialization.jsonObject(with: literal, options: .fragmentsAllowed) as? String
        else { return way }
        way.append(.key(key))

      case .unnamed:
        return way
      }
    }
    return way
  }
}
