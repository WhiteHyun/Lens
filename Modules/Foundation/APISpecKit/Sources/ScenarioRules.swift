import CryptoKit
import Foundation
import ProxyEngine

public enum ScenarioRules {
  public enum Lineage: Hashable, Sendable {
    case legacy
    case folder(UUID)
  }

  public static func specFolderID(spaceID: UUID, specTitle: String) -> UUID {
    id(["spec", spaceID.uuidString, specTitle])
  }

  public static func specFolderID(spaceID: UUID, specTitle: String, lineage: Lineage) -> UUID {
    switch lineage {
    case .legacy: specFolderID(spaceID: spaceID, specTitle: specTitle)
    case let .folder(id): id
    }
  }

  public static func operationFolderID(
    spaceID: UUID,
    specTitle: String,
    operation: APISpec.Operation,
    lineage: Lineage = .legacy,
  ) -> UUID {
    id(["operation", spaceID.uuidString, specTitle, operation.method, operation.path] + salt(lineage))
  }

  public static func ruleID(
    spaceID: UUID,
    specTitle: String,
    operation: APISpec.Operation,
    scenario: APISpec.Scenario,
    lineage: Lineage = .legacy,
  ) -> UUID {
    id([
      "scenario",
      spaceID.uuidString,
      specTitle,
      operation.method,
      operation.path,
      scenario.status,
      scenario.exampleKey.map { "example:\($0)" } ?? "status",
    ] + salt(lineage))
  }

  public static func lineage(
    for spec: APISpec,
    spaceID: UUID,
    existingRuleIDs: Set<UUID>,
    folderIDs: some Sequence<UUID>,
    newFolderID: UUID,
  ) -> Lineage {
    let legacyFolder = specFolderID(spaceID: spaceID, specTitle: spec.title)
    let candidates = [Lineage.legacy] + folderIDs.filter { $0 != legacyFolder }.map(Lineage.folder)
    var best: (lineage: Lineage, count: Int)?
    for candidate in candidates {
      let count = spec.operations.reduce(0) { total, operation in
        total + operation.scenarios.count { scenario in
          existingRuleIDs.contains(ruleID(
            spaceID: spaceID,
            specTitle: spec.title,
            operation: operation,
            scenario: scenario,
            lineage: candidate,
          ))
        }
      }
      if count > (best?.count ?? 0) {
        best = (candidate, count)
      }
    }
    return best?.lineage ?? .folder(newFolderID)
  }

  public static func replacementID(for base: UUID, seed: UUID) -> UUID {
    id(["replacement", base.uuidString, seed.uuidString])
  }

  private static func salt(_ lineage: Lineage) -> [String] {
    switch lineage {
    case .legacy: []
    case let .folder(id): ["lineage", id.uuidString]
    }
  }

  private static func id(_ parts: [String]) -> UUID {
    let digest = SHA256.hash(data: Data(("lens.api-spec\u{1F}" + parts.joined(separator: "\u{1F}")).utf8))
    var bytes = Array(digest.prefix(16))
    bytes[6] = (bytes[6] & 0x0F) | 0x50
    bytes[8] = (bytes[8] & 0x3F) | 0x80
    return UUID(uuid: (
      bytes[0],
      bytes[1],
      bytes[2],
      bytes[3],
      bytes[4],
      bytes[5],
      bytes[6],
      bytes[7],
      bytes[8],
      bytes[9],
      bytes[10],
      bytes[11],
      bytes[12],
      bytes[13],
      bytes[14],
      bytes[15],
    ))
  }

  public static func rule(
    spaceID: UUID,
    specTitle: String,
    operation: APISpec.Operation,
    scenario: APISpec.Scenario,
    pattern: String,
    lineage: Lineage = .legacy,
    id: UUID? = nil,
  ) -> MapLocalRule {
    MapLocalRule(
      id: id ?? ruleID(spaceID: spaceID, specTitle: specTitle, operation: operation, scenario: scenario, lineage: lineage),
      isEnabled: false,
      name: "\(operation.title) → \(scenario.label)",
      matchPattern: pattern,
      matchMethod: operation.method,
      matchMode: .regex,
      responseSource: .inlineBody,
      responseBody: scenario.body ?? "",
      responseContentType: scenario.contentType,
      statusCode: scenario.statusCode,
    )
  }

  public static func pattern(for operation: APISpec.Operation, in spec: APISpec, servers: [APISpec.Server]) -> String {
    let siblings = spec.operations
      .filter { $0.method == operation.method && isPath(operation.path, shadowedBy: $0.path) }
      .map(\.path)
    return pattern(path: operation.path, servers: servers, excluding: siblings)
  }

  public static func pattern(path: String, servers: [APISpec.Server], excluding: [String] = []) -> String {
    var prefixes = [String]()
    for server in servers {
      let prefix = (server.host.map(escaped) ?? anyHost) + escaped(server.basePath)
      if !prefixes.contains(prefix) {
        prefixes.append(prefix)
      }
    }
    let prefix =
      switch prefixes.count {
      case 0: anyHost
      case 1: prefixes[0]
      default: "(?:" + prefixes.joined(separator: "|") + ")"
      }

    let excluded = excluding.map(route).filter { !$0.isEmpty }
    let refusal = excluded.isEmpty ? "" : "(?!(?:" + excluded.joined(separator: "|") + ")/?(?:\\?|$))"
    let route = route(path)
    return "^" + prefix + (route.isEmpty && refusal.isEmpty ? "" : "/" + refusal + route) + "/?(?:\\?.*)?$"
  }

  private static func route(_ path: String) -> String {
    var route = ""
    var literal = ""
    var isParameter = false
    for character in path {
      switch character {
      case "{" where !isParameter:
        route += escaped(encoded(literal))
        literal = ""
        isParameter = true

      case "}" where isParameter:
        route += "[^/?#]+"
        isParameter = false

      default:
        if !isParameter {
          literal.append(character)
        }
      }
    }
    route += escaped(encoded(literal))
    while route.hasSuffix("/") {
      route.removeLast()
    }
    while route.hasPrefix("/") {
      route.removeFirst()
    }
    return route
  }

  static func isPath(_ path: String, shadowedBy other: String) -> Bool {
    let ours = path.split(separator: "/")
    let theirs = other.split(separator: "/")
    guard ours.count == theirs.count, path != other else { return false }
    var isMoreSpecific = false
    for (mine, their) in zip(ours, theirs) {
      switch (mine.contains("{"), their.contains("{")) {
      case (false, false):
        guard mine == their else { return false }

      case (false, true):
        return false

      case (true, false):
        isMoreSpecific = true

      case (true, true):
        break
      }
    }
    return isMoreSpecific
  }

  private static let anyHost = "[^/]+"

  private static func encoded(_ text: String) -> String {
    guard !text.utf8.allSatisfy({ $0 < 0x80 }) else { return text }
    return text.addingPercentEncoding(withAllowedCharacters: ascii) ?? text
  }

  private static let ascii: CharacterSet = .init(charactersIn: Unicode.Scalar(0) ... Unicode.Scalar(127))

  private static func escaped(_ text: String) -> String {
    var output = ""
    for character in text {
      if "\\^$.|?*+()[]{}".contains(character) {
        output.append("\\")
      }
      output.append(character)
    }
    return output
  }

  public static func fingerprint(_ rule: MapLocalRule) -> String {
    let parts = [
      rule.name,
      rule.matchPattern ?? "",
      rule.matchMethod ?? "",
      rule.matchMode.rawValue,
      rule.responseSource.rawValue,
      rule.responseBody ?? "\u{0}",
      rule.responseContentType ?? "",
      String(rule.statusCode),
    ] + rule.responseHeaders.flatMap { [$0.0, $0.1] }
    let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8))
    return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
  }
}
