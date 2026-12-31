import Foundation
import ModelCodeKit

public enum APISpecReader {
  public static func read(_ data: Data, fileName: String = "") throws(APISpecReadError) -> APISpec {
    try read(document: SpecDocument.read(data), fileName: fileName)
  }

  public static func read(document: SpecValue, fileName: String = "") throws(APISpecReadError) -> APISpec {
    try validate(document)
    var references = References(root: document)
    var operations = [APISpec.Operation]()
    for path in document["paths"]?.members ?? [] where path.key.hasPrefix("/") {
      guard let item = references.resolve(path.value) else { continue }
      for member in item.members {
        guard methods.contains(member.key.lowercased()), member.value.isObject else { continue }
        let scenarios = scenarios(of: member.value, references: &references)
        guard !scenarios.isEmpty else { continue }
        operations.append(APISpec.Operation(
          method: member.key.uppercased(),
          path: path.key,
          summary: trimmed(member.value["summary"]?.string) ?? trimmed(member.value["operationId"]?.string),
          scenarios: scenarios,
        ))
      }
    }
    guard !operations.isEmpty else { throw .noOperations }

    return APISpec(
      title: trimmed(document["info"]?["title"]?.text) ?? trimmed(fileName) ?? "API",
      version: trimmed(document["info"]?["version"]?.text),
      servers: servers(document["servers"]),
      operations: operations,
      unresolvedReferences: references.unresolved,
    )
  }

  static func validate(_ document: SpecValue) throws(APISpecReadError) {
    guard document.isObject else { throw .notASpec }
    guard let version = document["openapi"]?.text else {
      if document["swagger"] != nil {
        throw .swagger2
      }
      throw .notASpec
    }
    guard version.hasPrefix("3.0") || version.hasPrefix("3.1") else { throw .unsupportedVersion(version) }
  }

  static let methods: Set<String> = ["get", "put", "post", "delete", "options", "head", "patch", "trace"]

  static func servers(_ value: SpecValue?) -> [APISpec.Server] {
    var servers = [APISpec.Server]()
    for entry in value?.items ?? [] {
      guard var url = trimmed(entry["url"]?.string) else { continue }
      for variable in entry["variables"]?.members ?? [] {
        guard let value = variable.value["default"]?.text else { continue }
        url = url.replacingOccurrences(of: "{\(variable.key)}", with: value)
      }
      guard !url.contains("{"), !servers.contains(where: { $0.url == url }) else { continue }
      servers.append(APISpec.Server(url: url, note: trimmed(entry["description"]?.string)))
    }
    return servers
  }

  private static func scenarios(of operation: SpecValue, references: inout References) -> [APISpec.Scenario] {
    var scenarios = [APISpec.Scenario]()
    for member in operation["responses"]?.members ?? [] {
      guard
        let status = Status(member.key),
        let response = references.resolve(member.value)
      else { continue }
      let note = firstLine(response["description"]?.string)

      guard let (contentType, media) = preferredMedia(response["content"], references: &references) else {
        scenarios.append(status.scenario(summary: note))
        continue
      }

      let model = contentType == nil || isJSON(contentType)
        ? media["schema"].flatMap { SchemaModel.make($0, references: &references) }
        : nil
      let examples = media["examples"]?.members ?? []
      if !examples.isEmpty {
        for example in examples {
          let resolved = references.resolve(example.value)
          let value = resolved?["value"] ?? media["schema"].map { SchemaExample.make($0, references: &references) }
          scenarios.append(status.scenario(
            exampleKey: example.key,
            summary: trimmed(resolved?["summary"]?.string) ?? firstLine(resolved?["description"]?.string) ?? note,
            contentType: contentType,
            body: value.map { body($0, contentType: contentType) },
            source: .namedExample,
            schema: model,
          ))
        }
      } else if let example = media["example"] {
        scenarios.append(status.scenario(
          summary: note,
          contentType: contentType,
          body: body(example, contentType: contentType),
          source: .example,
          schema: model,
        ))
      } else if let schema = media["schema"] {
        scenarios.append(status.scenario(
          summary: note,
          contentType: contentType,
          body: body(SchemaExample.make(schema, references: &references), contentType: contentType),
          source: .schema,
          schema: model,
        ))
      } else {
        scenarios.append(status.scenario(summary: note, contentType: contentType))
      }
    }
    return scenarios
  }

  static func preferredMedia(_ content: SpecValue?, references: inout References) -> (String?, SpecValue)? {
    let types = content?.members ?? []
    guard let chosen = types.first(where: { isJSON($0.key) }) ?? types.first else { return nil }
    return (chosen.key.contains("*") ? nil : chosen.key, references.resolve(chosen.value) ?? .object([]))
  }

  static func isJSON(_ contentType: String?) -> Bool {
    guard let contentType else { return false }
    let type = contentType.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
    return type == "application/json" || type.hasSuffix("+json") || type == "text/json"
  }

  static func body(_ value: SpecValue, contentType: String?) -> String {
    guard case let .string(text) = value else {
      return isJSON(contentType) || value.isObject || !value.items.isEmpty ? value.jsonText : value.text ?? value.jsonText
    }
    guard isJSON(contentType) else { return text }
    if let data = text.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil {
      return text
    }
    return value.jsonText
  }

  static func trimmed(_ text: String?) -> String? {
    guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
    return text
  }

  private static func firstLine(_ text: String?) -> String? {
    trimmed(trimmed(text)?.split(whereSeparator: \.isNewline).first.map(String.init))
  }
}

private struct Status {
  var key: String
  var code: Int
  var isAssumed: Bool

  init?(_ key: String) {
    let key = key.trimmingCharacters(in: .whitespaces)
    if let code = Int(key) {
      guard (100 ... 599).contains(code) else { return nil }
      self.init(key: key, code: code, isAssumed: false)
    } else if key.lowercased() == "default" {
      self.init(key: "default", code: 500, isAssumed: true)
    } else if key.count == 3, key.uppercased().hasSuffix("XX"), let hundreds = Int(key.prefix(1)), (1 ... 5).contains(hundreds) {
      self.init(key: key.uppercased(), code: hundreds * 100, isAssumed: true)
    } else {
      return nil
    }
  }

  private init(key: String, code: Int, isAssumed: Bool) {
    self.key = key
    self.code = code
    self.isAssumed = isAssumed
  }

  func scenario(
    exampleKey: String? = nil,
    summary: String?,
    contentType: String? = nil,
    body: String? = nil,
    source: APISpec.Scenario.Source = .none,
    schema: ModelSchema? = nil,
  ) -> APISpec.Scenario {
    APISpec.Scenario(
      status: key,
      statusCode: code,
      isStatusAssumed: isAssumed,
      exampleKey: exampleKey,
      summary: summary,
      contentType: contentType,
      body: body,
      source: source,
      schema: schema,
    )
  }
}

struct References {
  let root: SpecValue
  private(set) var unresolved: [String] = []

  mutating func target(_ reference: String) -> SpecValue? {
    if reference.hasPrefix("#"), let value = root.value(atPointer: String(reference.dropFirst())) {
      return value
    }
    if !unresolved.contains(reference) {
      unresolved.append(reference)
    }
    return nil
  }

  mutating func resolve(_ value: SpecValue) -> SpecValue? {
    var value = value
    var seen = Set<String>()
    while let reference = value["$ref"]?.string {
      guard seen.insert(reference).inserted, let next = target(reference) else { return nil }
      value = next
    }
    return value
  }
}
