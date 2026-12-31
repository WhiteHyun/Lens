import Foundation
import Synchronization

public final class InspectedHosts: Sendable {
  private let index: Mutex<HostIndex>

  public init(_ patterns: [String]) {
    index = Mutex(HostIndex(patterns))
  }

  public var current: [String] {
    index.withLock { $0.entries }
  }

  public func update(_ patterns: [String]) {
    let index = HostIndex(patterns)
    self.index.withLock { $0 = index }
  }

  public func contains(_ host: String) -> Bool {
    index.withLock { $0.contains(host) }
  }

  public static func matches(_ host: String, patterns: [String]) -> Bool {
    HostIndex(patterns).contains(host)
  }

  public static func normalized(_ entry: String) -> String? {
    var name = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if
      let scheme = name.range(of: "://"),
      name[..<scheme.lowerBound].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" }) {
      name = String(name[scheme.upperBound...])
    }
    name = String(name.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
    if let credentials = name.lastIndex(of: "@") {
      name = String(name[name.index(after: credentials)...])
    }
    if
      let colon = name.firstIndex(of: ":"), colon == name.lastIndex(of: ":"),
      name[name.index(after: colon)...].allSatisfy({ $0.isNumber || $0 == "*" }) {
      name = String(name[..<colon])
    }
    return name.isEmpty ? nil : asciiName(name) ?? name
  }

  static func asciiName(_ name: String) -> String? {
    guard !name.utf8.allSatisfy({ $0 < 0x80 }) else { return name }
    let coversSubdomains = name.hasPrefix("*.")
    var components = URLComponents()
    components.scheme = "https"
    components.host = coversSubdomains ? String(name.dropFirst(2)) : name
    guard
      let ascii = components.encodedHost, !ascii.isEmpty,
      ascii.utf8.allSatisfy({ $0 < 0x80 && $0 != UInt8(ascii: "%") })
    else { return nil }
    return coversSubdomains ? "*." + ascii : ascii
  }

  public static func unicodeName(of entry: String) -> String? {
    let coversSubdomains = entry.hasPrefix("*.")
    let name = coversSubdomains ? String(entry.dropFirst(2)) : entry
    guard
      name.contains("xn--"),
      name.utf8.allSatisfy({ $0 < 0x80 }),
      name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." })
    else { return nil }
    var components = URLComponents()
    components.scheme = "https"
    components.encodedHost = name
    guard let unicode = components.host, unicode != name else { return nil }
    return coversSubdomains ? "*." + unicode : unicode
  }

  public static func isHostPattern(_ host: String) -> Bool {
    let name = host.hasPrefix("*.") ? String(host.dropFirst(2)) : host
    guard let ascii = asciiName(name) else { return false }
    return ascii.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
      label.contains { $0.isLetter || $0.isNumber }
        && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }
  }

  public static func normalized(_ entries: [String]) -> [String] {
    HostIndex(entries).entries
  }

  public static func host(namedBy pattern: String, mode: MatchMode) -> String? {
    let pattern = pattern.trimmingCharacters(in: .whitespaces)
    let host: String
    switch mode {
    case .glob:
      host = normalized(pattern) ?? ""

    case .regex:
      guard pattern.hasPrefix("^") else { return nil }
      var rest = Substring(pattern.dropFirst())
      for scheme in ["https?:\\/\\/", "https?://", "https:\\/\\/", "https://", "http:\\/\\/", "http://"]
        where rest.hasPrefix(scheme) {
        rest = rest.dropFirst(scheme.count)
        break
      }
      var name = ""
      var isTerminated = false
      while let character = rest.first, !isTerminated {
        rest = rest.dropFirst()
        switch character {
        case "\\":
          guard let escaped = rest.first else { return nil }
          rest = rest.dropFirst()
          if escaped == "." || escaped == "-" {
            name.append(escaped)
          } else if escaped == "/" || escaped == ":" {
            isTerminated = true
          } else {
            return nil
          }

        case "/", ":", "$":
          isTerminated = true

        default:
          guard character.isLetter || character.isNumber || character == "-" else { return nil }
          name.append(character)
        }
      }
      host = name
    }
    let labels = host.hasPrefix("*.") && mode == .glob ? String(host.dropFirst(2)) : host
    guard
      !labels.isEmpty,
      labels.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." })
    else { return nil }
    let lowered = host.lowercased()
    return asciiName(lowered) ?? lowered
  }
}

struct HostIndex: Sendable {
  private(set) var entries: [String] = []
  private var names: Set<String> = []
  private var domains: Set<String> = []

  init(_ entries: [String] = []) {
    self.entries.reserveCapacity(entries.count)
    for entry in entries {
      if let host = InspectedHosts.normalized(entry) {
        add(host)
      }
    }
  }

  mutating func insertUnlessCovered(_ entry: String) -> String? {
    guard let host = InspectedHosts.normalized(entry), !covers(host), add(host) else { return nil }
    return host
  }

  func contains(_ host: String) -> Bool {
    let lowered = host.lowercased()
    return covers(InspectedHosts.asciiName(lowered) ?? lowered)
  }

  @discardableResult
  private mutating func add(_ host: String) -> Bool {
    let isNew = host.hasPrefix("*.") ? domains.insert(String(host.dropFirst(2))).inserted : names.insert(host).inserted
    if isNew {
      entries.append(host)
    }
    return isNew
  }

  private func covers(_ name: String) -> Bool {
    if name == FirstCaptureProbe.host || names.contains(name) {
      return true
    }
    guard !domains.isEmpty, name.utf8.count <= Self.longestName else { return false }
    var rest = Substring(name)
    while true {
      if domains.contains(String(rest)) {
        return true
      }
      guard let dot = rest.firstIndex(of: ".") else { return false }
      rest = rest[rest.index(after: dot)...]
    }
  }

  private static let longestName = 255
}
