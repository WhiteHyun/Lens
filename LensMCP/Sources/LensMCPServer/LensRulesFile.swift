import Foundation
import ProxyEngine

public struct LensRulesFile: Sendable, Equatable {
  public static let formatVersion = 1
  public static let fileExtension = "lensrules"

  public indirect enum Item: Sendable, Equatable {
    case folder(Folder)
    case rule(AnyRule)
  }

  public struct Folder: Sendable, Equatable {
    public var name: String
    public var isEnabled: Bool
    public var limitsToDevices: Bool
    public var items: [Item]

    public init(name: String, isEnabled: Bool, limitsToDevices: Bool = false, items: [Item]) {
      self.name = name
      self.isEnabled = isEnabled
      self.limitsToDevices = limitsToDevices
      self.items = items
    }
  }

  public enum ReadError: Error, Equatable, CustomStringConvertible {
    case notARulesFile
    case newerVersion(Int)

    public var description: String {
      switch self {
      case .notARulesFile:
        "This isn't a Lens rules file (.lensrules)."
      case let .newerVersion(version):
        "This rules file is from a newer Lens (format \(version)). Update Lens to import it."
      }
    }
  }

  public var items: [Item]
  public var limitedRuleIDs: Set<UUID>

  public init(items: [Item], limitedRuleIDs: Set<UUID> = []) {
    self.items = items
    self.limitedRuleIDs = limitedRuleIDs
  }

  public var rules: [AnyRule] {
    Self.rules(in: items)
  }

  public var ruleCount: Int {
    rules.count
  }

  public var folderCount: Int {
    Self.folderCount(in: items)
  }

  public func withNewRuleIDs() -> LensRulesFile {
    var ids = [UUID: Set<UUID>]()
    let items = Self.renewingIDs(items, into: &ids)
    return LensRulesFile(items: items, limitedRuleIDs: limitedRuleIDs.reduce(into: []) { $0.formUnion(ids[$1] ?? []) })
  }

  public func encoded() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let entries = items.map { Entry($0, limitedRuleIDs: limitedRuleIDs) }
    return try encoder.encode(Document(formatVersion: Self.formatVersion, items: entries))
  }

  public static func decode(_ data: Data) throws(ReadError) -> LensRulesFile {
    guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw .notARulesFile }
    guard header.formatVersion <= formatVersion else { throw .newerVersion(header.formatVersion) }
    guard let document = try? JSONDecoder().decode(Document.self, from: data) else { throw .notARulesFile }
    return LensRulesFile(
      items: document.items.map(\.item),
      limitedRuleIDs: document.items.reduce(into: []) { $0.formUnion($1.limitedRuleIDs) },
    )
  }

  private static func rules(in items: [Item]) -> [AnyRule] {
    items.flatMap { item -> [AnyRule] in
      switch item {
      case let .folder(folder): rules(in: folder.items)
      case let .rule(rule): [rule]
      }
    }
  }

  private static func folderCount(in items: [Item]) -> Int {
    items.reduce(0) { count, item in
      guard case let .folder(folder) = item else { return count }
      return count + 1 + folderCount(in: folder.items)
    }
  }

  private static func renewingIDs(_ items: [Item], into ids: inout [UUID: Set<UUID>]) -> [Item] {
    items.map { item in
      switch item {
      case var .folder(folder):
        folder.items = renewingIDs(folder.items, into: &ids)
        return .folder(folder)

      case let .rule(rule):
        let id = UUID()
        ids[rule.id, default: []].insert(id)
        return .rule(rule.withID(id))
      }
    }
  }
}

extension LensRulesFile {
  private struct Header: Decodable {
    var formatVersion: Int
  }

  private struct Document: Codable {
    var formatVersion: Int
    var items: [Entry]
  }

  private struct Entry: Codable {
    var item: Item
    var limitedRuleIDs: Set<UUID>

    init(_ item: Item, limitedRuleIDs: Set<UUID>) {
      self.item = item
      self.limitedRuleIDs = limitedRuleIDs
    }

    private enum Keys: String, CodingKey {
      case type
      case name
      case enabled
      case items
      case limitsToDevices
      case rule
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: Keys.self)
      let isLimited = try container.decodeIfPresent(Bool.self, forKey: .limitsToDevices) ?? false
      limitedRuleIDs = []
      switch try container.decode(String.self, forKey: .type) {
      case "folder":
        let entries = try container.decode([Entry].self, forKey: .items)
        item = try .folder(Folder(
          name: container.decode(String.self, forKey: .name),
          isEnabled: container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
          limitsToDevices: isLimited,
          items: entries.map(\.item),
        ))
        limitedRuleIDs = entries.reduce(into: []) { $0.formUnion($1.limitedRuleIDs) }

      case "map_local":
        item = try .rule(.mapLocal(container.decode(MapLocalRule.self, forKey: .rule)))

      case "rewrite":
        item = try .rule(.rewrite(container.decode(RewriteRule.self, forKey: .rule)))

      case "breakpoint":
        item = try .rule(.breakpoint(container.decode(BreakpointRule.self, forKey: .rule)))

      case let type:
        throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown item \(type)")
      }
      if isLimited, case let .rule(rule) = item {
        limitedRuleIDs = [rule.id]
      }
    }

    func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: Keys.self)
      switch item {
      case let .folder(folder):
        try container.encode("folder", forKey: .type)
        try container.encode(folder.name, forKey: .name)
        try container.encode(folder.isEnabled, forKey: .enabled)
        if folder.limitsToDevices {
          try container.encode(true, forKey: .limitsToDevices)
        }
        try container.encode(folder.items.map { Entry($0, limitedRuleIDs: limitedRuleIDs) }, forKey: .items)

      case let .rule(.mapLocal(rule)):
        try container.encode("map_local", forKey: .type)
        try container.encode(rule, forKey: .rule)

      case let .rule(.rewrite(rule)):
        try container.encode("rewrite", forKey: .type)
        try container.encode(rule, forKey: .rule)

      case let .rule(.breakpoint(rule)):
        try container.encode("breakpoint", forKey: .type)
        try container.encode(rule, forKey: .rule)
      }
      if case let .rule(rule) = item, limitedRuleIDs.contains(rule.id) {
        try container.encode(true, forKey: .limitsToDevices)
      }
    }
  }
}

extension AnyRule {
  public func withID(_ id: UUID) -> AnyRule {
    switch self {
    case let .breakpoint(rule):
      .breakpoint(BreakpointRule(
        id: id,
        isEnabled: rule.isEnabled,
        name: rule.name,
        matchPattern: rule.matchPattern,
        matchMethod: rule.matchMethod,
        matchMode: rule.matchMode,
        interceptRequest: rule.interceptRequest,
        interceptResponse: rule.interceptResponse,
      ))

    case let .mapLocal(rule):
      .mapLocal(MapLocalRule(
        id: id,
        isEnabled: rule.isEnabled,
        name: rule.name,
        matchPattern: rule.matchPattern,
        matchMethod: rule.matchMethod,
        matchMode: rule.matchMode,
        responseSource: rule.responseSource,
        localPath: rule.localPath,
        responseBody: rule.responseBody,
        responseContentType: rule.responseContentType,
        statusCode: rule.statusCode,
        responseHeaders: rule.responseHeaders,
        matchLimit: rule.matchLimit,
      ))

    case let .rewrite(rule):
      .rewrite(RewriteRule(
        id: id,
        isEnabled: rule.isEnabled,
        name: rule.name,
        matchPattern: rule.matchPattern,
        matchMethod: rule.matchMethod,
        matchMode: rule.matchMode,
        actions: rule.actions,
      ))
    }
  }
}
